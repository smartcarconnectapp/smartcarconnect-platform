BEGIN;
-- A12: read-only derived projection; no new table, writer, grant to raw facts or data seed.
CREATE FUNCTION scc.personal_analytics(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; period_text text; scope_text text; first_at timestamptz; end_at timestamptz; result jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT ga.id INTO g FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" p ON p."vehicleId"=ve.id AND p."garageId"=ga.id AND p."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,ve,p;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RETURN jsonb_build_object('status','invalid');END IF;
 period_text:=p_payload->>'period';scope_text:=p_payload->>'scope';
 IF p_payload->>'action' IS DISTINCT FROM 'list' OR period_text IS NULL OR period_text !~ '^(19[0-9]{2}|20[0-9]{2}|21[0-9]{2})(-(0[1-9]|1[0-2]))?$'
 OR scope_text IS NULL OR scope_text NOT IN ('vehicle','all') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','period','scope'))
 THEN RETURN jsonb_build_object('status','invalid');END IF;
 first_at:=make_date(left(period_text,4)::int,CASE WHEN length(period_text)=7 THEN right(period_text,2)::int ELSE 1 END,1)::timestamp AT TIME ZONE 'Asia/Bangkok';
 end_at:=((first_at AT TIME ZONE 'Asia/Bangkok')+CASE WHEN length(period_text)=7 THEN interval '1 month' ELSE interval '1 year' END) AT TIME ZONE 'Asia/Bangkok';
 WITH RECURSIVE owned AS MATERIALIZED (
 SELECT p.id pid,p."vehicleId" vid,CASE WHEN v."garageId"=g THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'รถยนต์') ELSE 'รถในประวัติการครอบครอง' END label
 FROM scc."VehicleOwnershipPeriod" p JOIN scc."Vehicle" v ON v.id=p."vehicleId"
 WHERE p."garageId"=g AND (scope_text='all' OR p."vehicleId"=p_vehicle)
 ), cash AS MATERIALIZED (
 SELECT e.id,e."vehicleId" vid,e."periodId" pid,e."occurredAt" at,e.amount,e.currency,e.kind,c.code,c.name,o.label
 FROM scc."Expense" e JOIN owned o ON (o.pid,o.vid)=(e."periodId",e."vehicleId") JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
 WHERE e.status='ACTIVE' AND e."occurredAt">=first_at AND e."occurredAt"<end_at
 ), totals AS (SELECT currency,sum(amount)::text amount,count(*) n FROM cash GROUP BY currency),
 cats AS (SELECT code,name,currency,sum(amount)::text amount,count(*) n FROM cash GROUP BY code,name,currency),
 months AS (SELECT to_char(at AT TIME ZONE 'Asia/Bangkok','YYYY-MM') AS "month",currency,sum(amount)::text amount,count(*) n FROM cash GROUP BY 1,2),
 cars AS (SELECT vid,label,currency,sum(amount)::text amount,count(*) n FROM cash GROUP BY vid,label,currency),
 chain AS (
 SELECT o.id root,o.id,o."periodId" pid,o."vehicleId" vid,o."occurredAt" at,o."valueKm" km,o.source,o."verificationStatus" verified,o."resetReason" reset_reason
 FROM scc."OdometerRecord" o JOIN owned p ON (p.pid,p.vid)=(o."periodId",o."vehicleId") WHERE o."correctionOfId" IS NULL
 UNION ALL
 SELECT c.root,o.id,c.pid,c.vid,o."occurredAt",o."valueKm",o.source,o."verificationStatus",o."resetReason"
 FROM chain c JOIN scc."OdometerRecord" o ON o."correctionOfId"=c.id AND (o."periodId",o."vehicleId")=(c.pid,c.vid)
 ), effective AS MATERIALIZED (
 SELECT * FROM chain c WHERE source<>'CALCULATED' AND verified<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" x WHERE x."correctionOfId"=c.id)
 ), readings AS (
 SELECT *,lag(km) OVER(PARTITION BY pid ORDER BY at,id) prev FROM effective WHERE at>=first_at AND at<end_at
 ), bounds AS (
 SELECT pid,min(at) lo,max(at) hi,min(km) lo_km,max(km) hi_km FROM readings GROUP BY pid
 HAVING min(at)<max(at) AND min(km)<max(km)
 AND NOT bool_or(coalesce(km<prev,false))
 AND NOT bool_or(reset_reason IS NOT NULL AND prev IS NOT NULL)
 ), spans AS (
 SELECT b.* FROM bounds b WHERE NOT EXISTS(SELECT 1 FROM readings r WHERE r.pid=b.pid GROUP BY r.at HAVING count(DISTINCT r.km)>1)
 ), distance AS (
 SELECT b.pid,o.vid,o.label,b.lo,b.hi,b.hi_km-b.lo_km km,
 CASE WHEN EXISTS(SELECT 1 FROM cash c WHERE c.pid=b.pid AND c.at>b.lo AND c.at<=b.hi AND c.currency<>'THB') THEN NULL
 ELSE round(coalesce((SELECT sum(c.amount) FROM cash c WHERE c.pid=b.pid AND c.at>b.lo AND c.at<=b.hi AND c.currency='THB'),0)/(b.hi_km-b.lo_km),2)::text END cost_per_km
 FROM spans b JOIN owned o ON o.pid=b.pid
 ), fuel AS (
 SELECT c.*,f.litres,f."fuelType" fuel_type,f."fullTank" full_tank,f."quantitySource" quantity_source,ef.km,ef.at odo_at
 FROM cash c JOIN scc."FuelRecord" f ON f."expenseId"=c.id AND (f."periodId",f."vehicleId")=(c.pid,c.vid)
 LEFT JOIN effective ef ON ef.root=f."odometerRecordId" AND ef.pid=c.pid
 ), fulls AS (
 SELECT *,row_number() OVER(PARTITION BY pid ORDER BY at DESC,id DESC) rn FROM fuel WHERE full_tank IS TRUE
 ), fuel_span AS (
 SELECT a.pid,a.vid,a.label,a.at lo,b.at hi,a.km lo_km,b.km hi_km,a.fuel_type
 FROM fulls a JOIN fulls b ON b.pid=a.pid AND b.rn=1
 WHERE a.rn=2 AND a.at<b.at AND b.km>a.km AND a.odo_at=a.at AND b.odo_at=b.at AND a.currency='THB' AND b.currency='THB'
 AND a.fuel_type=b.fuel_type AND a.fuel_type IN ('DIESEL','GASOLINE','GASOHOL','LPG')
 AND (SELECT count(*) FROM fuel f WHERE f.pid=a.pid AND f.at=a.at)=1
 AND (SELECT count(*) FROM fuel f WHERE f.pid=a.pid AND f.at=b.at)=1
 AND NOT EXISTS(SELECT 1 FROM readings r WHERE r.pid=a.pid AND r.at>a.at AND r.at<=b.at AND (r.reset_reason IS NOT NULL OR r.km<r.prev))
 AND NOT EXISTS(SELECT 1 FROM readings r WHERE r.pid=a.pid AND r.at BETWEEN a.at AND b.at GROUP BY r.at HAVING count(DISTINCT r.km)>1)
 AND NOT EXISTS(SELECT 1 FROM cash c WHERE c.pid=a.pid AND c.at>a.at AND c.at<=b.at AND (c.kind='CHARGING' OR (c.kind='FUEL' AND c.currency<>'THB')))
 ), fuel_metric AS (
 SELECT s.pid,s.vid,s.label,s.lo,s.hi,s.hi_km-s.lo_km km,s.fuel_type,sum(f.litres)::text litres,
 round((s.hi_km-s.lo_km)::numeric/sum(f.litres),2)::text km_per_l,
 round(sum(f.amount)/(s.hi_km-s.lo_km),2)::text cost_per_km,
 bool_or(f.quantity_source='CALCULATED') derived
 FROM fuel_span s JOIN fuel f ON f.pid=s.pid AND f.at>s.lo AND f.at<=s.hi
 GROUP BY s.pid,s.vid,s.label,s.lo,s.hi,s.lo_km,s.hi_km,s.fuel_type
 HAVING bool_and(f.litres IS NOT NULL AND f.litres>0 AND f.fuel_type IS NOT DISTINCT FROM s.fuel_type AND coalesce(f.quantity_source IN ('MANUAL','CALCULATED'),false))
 ), energy AS (
 SELECT f.vid,f.label,'L' unit,coalesce(f.fuel_type,'UNKNOWN') energy_type,count(*) n,count(f.litres) known,sum(f.litres)::text quantity,
 count(*) FILTER(WHERE f.quantity_source='CALCULATED') derived_count FROM fuel f GROUP BY f.vid,f.label,f.fuel_type
 UNION ALL
 SELECT c.vid,c.label,'kWh','EV',count(*),count(ch."kWh"),sum(ch."kWh")::text,count(*) FILTER(WHERE ch."quantitySource"='CALCULATED')
 FROM cash c JOIN scc."ChargingRecord" ch ON ch."expenseId"=c.id AND (ch."periodId",ch."vehicleId")=(c.pid,c.vid) GROUP BY c.vid,c.label
 ), service_count AS (
 SELECT o.vid,o.label,count(*) n FROM scc."ServiceRecord" sr JOIN owned o ON (o.pid,o.vid)=(sr."periodId",sr."vehicleId")
 WHERE sr.status='ACTIVE' AND sr."performedAt">=first_at AND sr."performedAt"<end_at GROUP BY o.vid,o.label
 ), service_cash AS (
 SELECT c.vid,c.label,c.currency,sum(c.amount)::text amount,count(*) n FROM cash c
 WHERE EXISTS(SELECT 1 FROM scc."ServiceExpenseLink" l JOIN scc."ServiceRecord" sr ON sr.id=l."serviceRecordId" AND sr.status='ACTIVE'
 WHERE l."expenseId"=c.id AND (l."periodId",l."vehicleId")=(c.pid,c.vid) AND (sr."periodId",sr."vehicleId")=(c.pid,c.vid))
 GROUP BY c.vid,c.label,c.currency
 ), vehicles AS (SELECT DISTINCT vid,label FROM owned WHERE EXISTS(SELECT 1 FROM cash c WHERE c.vid=owned.vid) OR EXISTS(SELECT 1 FROM distance d WHERE d.vid=owned.vid) OR EXISTS(SELECT 1 FROM service_count s WHERE s.vid=owned.vid) OR EXISTS(SELECT 1 FROM scc."Vehicle" v WHERE v.id=owned.vid AND v."garageId"=g AND v.status='ACTIVE'))
 SELECT jsonb_build_object('status','ready','vehicleId',p_vehicle,'period',period_text,'scope',scope_text,'from',first_at,'toExclusive',end_at,
 'totals',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY currency),'[]'::jsonb) FROM totals t),
 'categories',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY currency,code),'[]'::jsonb) FROM cats t),
 'months',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY "month",currency),'[]'::jsonb) FROM months t),
 'cars',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid,currency),'[]'::jsonb) FROM cars t),
 'vehicles',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid),'[]'::jsonb) FROM vehicles t),
 'distance',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid,lo,pid),'[]'::jsonb) FROM distance t),
 'fuel',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid,lo,pid),'[]'::jsonb) FROM fuel_metric t),
 'energy',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid,unit,energy_type),'[]'::jsonb) FROM energy t),
 'services',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid),'[]'::jsonb) FROM service_count t),
 'serviceCash',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY vid,currency),'[]'::jsonb) FROM service_cash t),
 'economicTco',NULL,'evEfficiency',NULL) INTO result;
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_analytics(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_analytics(uuid,uuid,uuid,jsonb) FROM %I',r);END IF;
END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_analytics(uuid,uuid,uuid,jsonb) TO scc_app_login;
-- A12 aggregate only. No event writer, no grant of consent or release.
-- Fixed previous Bangkok calendar month of detection, no filter/dimension drilldown.
CREATE FUNCTION scc.a12_care_analytics(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; cutoff timestamptz:=statement_timestamp(); lo timestamptz; hi timestamptz; answer jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 PERFORM 1 FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=cutoff FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS DISTINCT FROM '{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 -- Reuse existing owner-controlled DEV release lookup without modifying A11.
 -- Release requires separately authorized privacy review; actual consent must also be present.
 IF NOT scc.a11_release_current('A12_CARE_ANALYTICS') THEN
  RETURN jsonb_build_object('status','ready','availability','DISABLED','metrics',NULL,'uptake',NULL);
 END IF;
 hi:=date_trunc('month',cutoff AT TIME ZONE 'Asia/Bangkok') AT TIME ZONE 'Asia/Bangkok';
 lo:=((hi AT TIME ZONE 'Asia/Bangkok')-interval '1 month') AT TIME ZONE 'Asia/Bangkok';
 WITH cohort AS MATERIALIZED (
 SELECT o.*,g."createdById" owner_id,
  (o."triggerState"='DUE' AND o."actualDueAt" IS NOT NULL AND o."actualDueAt"<=cutoff AND o."observationWindowEndsAt" IS NOT NULL AND o."observationWindowEndsAt"<=cutoff) mature
 FROM scc."CareOpportunity" o JOIN scc."VehicleOwnershipPeriod" p ON (p.id,p."vehicleId")=(o."periodId",o."vehicleId")
 JOIN scc."Garage" g ON g.id=p."garageId" AND g.kind='PERSONAL'
 JOIN scc."Vehicle" v ON v.id=p."vehicleId" AND v."garageId"=g.id AND v.status='ACTIVE'
 JOIN scc."AppUser" a ON a.id=g."createdById" AND a.status='ACTIVE'
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=a.id AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE p."endedAt" IS NULL AND o.eligibility='ELIGIBLE' AND o."detectedAt">=lo AND o."detectedAt"<hi AND o."detectedAt">=p."startedAt"
 AND EXISTS(SELECT 1 FROM scc."Consent" c WHERE c."userId"=a.id AND c.purpose='A12_CARE_ANALYTICS' AND c."policyVersion"='A12_CARE_ANALYTICS_V1' AND c."grantedAt"<=o."detectedAt" AND c."revokedAt" IS NULL
  AND NOT EXISTS(SELECT 1 FROM scc."Consent" newer WHERE newer."userId"=c."userId" AND newer.purpose=c.purpose AND newer."grantedAt">=c."grantedAt" AND newer.id<>c.id))
 ), exposures AS MATERIALIZED (
 SELECT e.id,e."opportunityId",e."presentedAt" FROM scc."RecommendationExposure" e JOIN cohort c ON c.id=e."opportunityId"
 WHERE e."presentedAt">=c."detectedAt" AND e."presentedAt"<=coalesce(c."observationWindowEndsAt",hi) AND e."presentedAt"<cutoff AND e."recordedAt"<=cutoff
 ), leaf AS MATERIALIZED (
 SELECT r.* FROM scc."CareOutcome" r JOIN cohort c ON c.id=r."opportunityId" AND c.mature
 WHERE r."observedAt"<=cutoff AND NOT EXISTS(SELECT 1 FROM scc."CareOutcome" n WHERE n."supersedesOutcomeId"=r.id AND n."observedAt"<=cutoff)
 ), valid AS (
 SELECT l.*,c.owner_id,
 CASE WHEN l.source='USER_REPORT' AND l.state='REPORTED' AND l.attribution IN ('USER_REPORTED','OUTSIDE_PLATFORM') THEN 'REPORTED'
 WHEN l.source='SERVICE_RECORD' AND l.state='CONFIRMED' AND l."evidenceKey" IS NOT NULL AND l.kind IN ('SERVICE_COMPLETION','CARE_COMPLETION')
  AND EXISTS(SELECT 1 FROM scc."ServiceRecord" s WHERE s.id=l."serviceRecordId" AND s.status='ACTIVE' AND s."performedAt"=l."occurredAt")
  AND NOT EXISTS(SELECT 1 FROM scc."CareOutcome" other WHERE other."serviceRecordId"=l."serviceRecordId" AND other."opportunityId"<>l."opportunityId") THEN 'RECORDED'
 ELSE 'UNKNOWN' END classification
 FROM leaf l JOIN cohort c ON c.id=l."opportunityId"
 WHERE l.kind IN ('SERVICE_COMPLETION','CARE_COMPLETION')
 AND l."occurredAt">=c."actualDueAt" AND l."occurredAt"<=c."observationWindowEndsAt"
 -- Conflicting or parallel terminal records cannot be counted as an established outcome.
 AND (SELECT count(*) FROM leaf q WHERE q."opportunityId"=l."opportunityId")=1
 AND NOT EXISTS(SELECT 1 FROM scc."CareOutcome" other WHERE other.source=l.source AND other."sourceCorrelationKey"=l."sourceCorrelationKey" AND other."opportunityId"<>l."opportunityId")
 ), flags AS (
 SELECT c.id,c.owner_id,c.mature,
 EXISTS(SELECT 1 FROM exposures e WHERE e."opportunityId"=c.id) exposed,
 EXISTS(SELECT 1 FROM exposures e JOIN scc."RecommendationEngagementEvent" j ON j."exposureId"=e.id AND j."opportunityId"=c.id
 WHERE e."opportunityId"=c.id AND j.kind='CLICK' AND j."occurredAt">=e."presentedAt" AND j."occurredAt"<=coalesce(c."observationWindowEndsAt",hi) AND j."recordedAt"<=cutoff) clicked,
 coalesce((SELECT classification FROM valid l WHERE l."opportunityId"=c.id),'UNKNOWN') classification
 FROM cohort c
 ), agg AS (
 SELECT count(*) n,count(DISTINCT owner_id) people,count(*) FILTER(WHERE mature) matured,count(*) FILTER(WHERE exposed) exposure,
 count(*) FILTER(WHERE clicked) clicks,count(*) FILTER(WHERE mature AND classification='RECORDED') recorded,
 count(*) FILTER(WHERE mature AND classification='REPORTED') reported,count(*) FILTER(WHERE mature AND classification='UNKNOWN') unknown,
 count(DISTINCT owner_id) FILTER(WHERE mature) mature_people,count(DISTINCT owner_id) FILTER(WHERE NOT mature) immature_people,
 count(DISTINCT owner_id) FILTER(WHERE exposed) exposed_people,count(DISTINCT owner_id) FILTER(WHERE NOT exposed) unexposed_people,
 count(DISTINCT owner_id) FILTER(WHERE clicked) clicked_people,count(DISTINCT owner_id) FILTER(WHERE exposed AND NOT clicked) not_clicked_people,
 count(DISTINCT owner_id) FILTER(WHERE mature AND classification='RECORDED') recorded_people,
 count(DISTINCT owner_id) FILTER(WHERE mature AND classification='REPORTED') reported_people,
 count(DISTINCT owner_id) FILTER(WHERE mature AND classification='UNKNOWN') unknown_people
 FROM flags
 )
 SELECT CASE WHEN people<5 OR EXISTS(SELECT 1 FROM unnest(ARRAY[mature_people,immature_people,exposed_people,unexposed_people,clicked_people,not_clicked_people,recorded_people,reported_people,unknown_people]) v WHERE v BETWEEN 1 AND 4)
 THEN jsonb_build_object('status','ready','availability','INSUFFICIENT','period',to_char(lo AT TIME ZONE 'Asia/Bangkok','YYYY-MM'),'metrics',NULL,'uptake',NULL)
 ELSE jsonb_build_object('status','ready','availability','AVAILABLE','period',to_char(lo AT TIME ZONE 'Asia/Bangkok','YYYY-MM'),
 'metrics',jsonb_build_object('eligible',n,'mature',matured,'exposed',exposure,'clicked',clicks,'recordedCare',recorded,'reportedCare',reported,'unknownCare',unknown,
 'coveragePercent',round(100.0*exposure/nullif(n,0),2)::text,
 'completionPercent',round(100.0*(recorded+reported)/nullif(matured,0),2)::text),
 'uptake',NULL) END INTO answer FROM agg;
 RETURN answer;
END $fn$;
REVOKE ALL ON FUNCTION scc.a12_care_analytics(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.a12_care_analytics(uuid,uuid,jsonb) FROM %I',r);END IF;
END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.a12_care_analytics(uuid,uuid,jsonb) TO scc_app_login;
ALTER FUNCTION scc.personal_analytics(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a12_care_analytics(uuid,uuid,jsonb) OWNER TO scc_migration_login;
COMMIT;
