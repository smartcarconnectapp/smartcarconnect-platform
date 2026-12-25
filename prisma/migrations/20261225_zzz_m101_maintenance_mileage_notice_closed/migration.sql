BEGIN;
-- Maintenance reminders are a new, closed, write-isolated notification channel.
CREATE TABLE scc.maintenance_mileage_gate_v1(singleton boolean PRIMARY KEY CHECK(singleton),enabled boolean NOT NULL DEFAULT false);
INSERT INTO scc.maintenance_mileage_gate_v1 VALUES(true,false);
CREATE TABLE scc.maintenance_mileage_scan_v1(
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE CASCADE,
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 checked_at timestamptz NOT NULL,PRIMARY KEY(vehicle_id,period_id)
);
CREATE TABLE scc.maintenance_mileage_notice_v1(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE CASCADE,
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 work_key text NOT NULL CHECK(length(work_key)<=120),
 cycle_key text NOT NULL CHECK(length(cycle_key)<=120),
 work_name text NOT NULL CHECK(length(work_name)<=240),
 due_km bigint NOT NULL CHECK(due_km>=0),current_km bigint NOT NULL CHECK(current_km>=0),
 approximate boolean NOT NULL,observed_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 resolved_at timestamptz,
 UNIQUE(vehicle_id,period_id,work_key,cycle_key)
);
CREATE INDEX maintenance_mileage_notice_active_idx ON scc.maintenance_mileage_notice_v1(vehicle_id,period_id) WHERE resolved_at IS NULL;
CREATE INDEX maintenance_mileage_notice_history_idx ON scc.maintenance_mileage_notice_v1(vehicle_id,period_id,observed_at DESC);
CREATE TABLE scc.maintenance_mileage_ack_v1(
 notice_id uuid NOT NULL REFERENCES scc.maintenance_mileage_notice_v1(id) ON DELETE CASCADE,
 user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 acknowledged_at timestamptz NOT NULL DEFAULT statement_timestamp(),PRIMARY KEY(notice_id,user_id)
);
CREATE TABLE scc.maintenance_mileage_push_sub_v1(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 endpoint text NOT NULL UNIQUE CHECK(length(endpoint)<=2048),vapid_key text NOT NULL CHECK(length(vapid_key)=87),
 revoked_at timestamptz,registered_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX maintenance_mileage_sub_active_user_idx ON scc.maintenance_mileage_push_sub_v1(user_id) WHERE revoked_at IS NULL;
CREATE INDEX maintenance_mileage_notice_recent_idx ON scc.maintenance_mileage_notice_v1(observed_at) WHERE resolved_at IS NULL;
CREATE TABLE scc.maintenance_mileage_push_delivery_v1(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 notice_id uuid NOT NULL REFERENCES scc.maintenance_mileage_notice_v1(id) ON DELETE CASCADE,
 subscription_id uuid NOT NULL REFERENCES scc.maintenance_mileage_push_sub_v1(id) ON DELETE CASCADE,
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','claimed','accepted','retry','expired','rejected')),
 attempts smallint NOT NULL DEFAULT 0,claimed_at timestamptz,claim_until timestamptz,UNIQUE(notice_id,subscription_id)
);
DO $acl$
DECLARE n text;
BEGIN
 FOREACH n IN ARRAY ARRAY['maintenance_mileage_gate_v1','maintenance_mileage_scan_v1','maintenance_mileage_notice_v1','maintenance_mileage_ack_v1','maintenance_mileage_push_sub_v1','maintenance_mileage_push_delivery_v1'] LOOP
  EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',n);
  EXECUTE format('ALTER TABLE scc.%I ENABLE ROW LEVEL SECURITY',n);
  EXECUTE format('ALTER TABLE scc.%I FORCE ROW LEVEL SECURITY',n);
  EXECUTE format('CREATE POLICY maintenance_mileage_private ON scc.%I FOR ALL TO scc_migration_login USING(true) WITH CHECK(true)',n);
  EXECUTE format('REVOKE ALL ON scc.%I FROM PUBLIC,anon,authenticated,service_role,scc_app_login',n);
 END LOOP;
END $acl$;

CREATE FUNCTION scc.maintenance_mileage_enabled_v1() RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT coalesce((SELECT enabled FROM scc.maintenance_mileage_gate_v1 WHERE singleton),false)
$f$;

-- Same current owner boundary as M92. No delegated/provider/driver rights to owner alerts.
CREATE FUNCTION scc.maintenance_mileage_owner_v1(p_user uuid,p_vehicle uuid,p_period uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT EXISTS(
 SELECT FROM scc."AppUser" u JOIN scc."Vehicle" v ON v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=v."garageId"
 JOIN scc."Garage" g ON g.id=v."garageId"
 WHERE u.id=p_user AND u.status='ACTIVE' AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
 AND ((g.kind='PERSONAL' AND EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
 OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetMembership" m JOIN scc."FleetOrganization" f ON f."garageId"=m."garageId" AND f.status='ACTIVE' WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))))
$f$;

-- Re-evaluate canonical user/service facts rather than trust cached schedule dueKm.
-- M92 precedence: event interval > personal interval/target > uniquely verified manufacturer rule.
-- This function uses the existing assessment and current-odometer anchor/distance; no new GPS store.
CREATE FUNCTION scc.maintenance_mileage_due_v1(p_vehicle uuid,p_period uuid)
 RETURNS TABLE(work_key text,cycle_key text,work_name text,due_km bigint,current_km bigint,approximate boolean)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH active AS MATERIALIZED (
  SELECT v.id,v."variantId" FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=v."garageId"
  WHERE v.id=p_vehicle AND v.status='ACTIVE' AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
 ), latest AS MATERIALIZED (
  SELECT a.*,d.meters AS gps_m, a.km::bigint+round(coalesce(d.meters,0)::numeric/1000)::bigint AS estimated
  FROM active CROSS JOIN LATERAL scc.gps_current_anchor_v2(p_vehicle,p_period,NULL) a
  LEFT JOIN LATERAL scc.gps_current_distance_v2(p_vehicle,p_period,a.at) d ON true
 ), valid_variant AS (
  SELECT vv.id FROM active v JOIN scc."VehicleVariant" vv ON vv.id=v."variantId" AND vv.status='ACTIVE'
  JOIN scc."EvidenceSource" ev ON ev.id=vv."evidenceId" AND ev."reviewStatus"='VERIFIED' AND length(btrim(ev.reference))>0 AND ev."observedAt"<=statement_timestamp()
 ), tasks AS MATERIALIZED (
  SELECT t.id task_id,t.code::text code,t.name::text name,s.id service_id,s."performedAt" performed_at,s."odometerRecordId" odo_id,
   c."nextIntervalKm" event_interval,p."personalKmInterval" plan_km,p."personalMonthInterval" plan_month,p."personalNextKm" plan_target,p."personalNextDate" plan_date,p."personalPlanSetAt" plan_set,p."personalPlanRevision" plan_revision,
   r."kmInterval" rule_km,r."triggerType" rule_trigger,r."monthInterval" rule_month
  FROM active CROSS JOIN scc."MaintenanceTask" t
  LEFT JOIN scc."VehicleMaintenanceSchedule" p ON p."vehicleId"=p_vehicle AND p."periodId"=p_period AND p."taskId"=t.id
  LEFT JOIN LATERAL (SELECT sr.* FROM scc."ServiceRecord" sr JOIN scc."ServiceTaskCompletion" sc ON sc."serviceRecordId"=sr.id AND sc."taskId"=t.id
   WHERE sr."vehicleId"=p_vehicle AND sr."periodId"=p_period AND sr.status='ACTIVE' AND sr."performedAt"<=statement_timestamp()
   ORDER BY sr."performedAt" DESC,sr.id DESC LIMIT 1) s ON true
  LEFT JOIN scc."ServiceTaskCompletion" c ON c."serviceRecordId"=s.id AND c."taskId"=t.id
  LEFT JOIN LATERAL (
   SELECT z."kmInterval",z."triggerType",z."monthInterval" FROM (
   SELECT rr.*,count(*) OVER() n FROM scc."MaintenanceRule" rr JOIN scc."MaintenanceRuleApplicability" ap ON ap."ruleId"=rr.id
   JOIN valid_variant vv ON vv.id=ap."variantId" JOIN scc."EvidenceSource" e ON e.id=rr."evidenceId" AND e."reviewStatus"='VERIFIED' AND length(btrim(e.reference))>0 AND e."observedAt"<=statement_timestamp()
   WHERE rr."taskId"=t.id AND rr.status='ACTIVE'
   AND (rr."effectiveFrom" IS NULL OR rr."effectiveFrom"<=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)
   AND (rr."effectiveTo" IS NULL OR rr."effectiveTo">=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)) z WHERE z.n=1
  ) r ON true
  WHERE t.status='ACTIVE'
 ), intervals AS MATERIALIZED (
  SELECT code work_key,'service:'||service_id::text cycle_key,name work_name,performed_at,odo_id,
   CASE WHEN event_interval IS NOT NULL THEN event_interval WHEN plan_km IS NOT NULL OR plan_month IS NOT NULL THEN plan_km
        WHEN plan_target IS NOT NULL OR plan_date IS NOT NULL THEN NULL
        WHEN rule_trigger IN ('DISTANCE','EITHER') THEN rule_km END km_interval
  FROM tasks WHERE service_id IS NOT NULL
  UNION ALL
  SELECT 'CUSTOM:'||md5(x.normalized),'service:'||x.id::text,x."workType",x."performedAt",x."odometerRecordId",x."customIntervalKm"
  FROM (SELECT DISTINCT ON (lower(regexp_replace(btrim(s."workType"),'[[:space:]]+',' ','g'))) s.*,lower(regexp_replace(btrim(s."workType"),'[[:space:]]+',' ','g')) normalized
        FROM scc."ServiceRecord" s WHERE s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s.status='ACTIVE' AND s."customIntervalKm" IS NOT NULL AND s."performedAt"<=statement_timestamp()
        ORDER BY lower(regexp_replace(btrim(s."workType"),'[[:space:]]+',' ','g')),s."performedAt" DESC,s."createdAt" DESC,s.id DESC) x
 ), interval_targets AS (
  SELECT i.work_key,i.cycle_key,i.work_name,(a.assessment->>'dueKm')::bigint due_km,
   greatest(l.estimated,anchor."valueKm"::bigint) current_km,
   l.estimated>greatest(l.km,anchor."valueKm")::bigint approximate
  FROM intervals i CROSS JOIN latest l
  JOIN scc."OdometerRecord" anchor ON anchor.id=i.odo_id AND anchor."vehicleId"=p_vehicle AND anchor."periodId"=p_period AND anchor.source<>'CALCULATED' AND anchor."verificationStatus"<>'REJECTED' AND anchor."occurredAt"=i.performed_at
  CROSS JOIN LATERAL (SELECT scc.maintenance_assess('DISTANCE',(i.performed_at AT TIME ZONE 'Asia/Bangkok')::date,anchor."valueKm",greatest(l.km,anchor."valueKm"),i.km_interval,NULL,(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date) assessment) a
  WHERE i.km_interval>0 AND a.assessment->>'dueKm' IS NOT NULL
   AND NOT EXISTS(SELECT FROM scc."OdometerRecord" c WHERE c."correctionOfId"=anchor.id AND c."verificationStatus"<>'REJECTED')
   AND NOT EXISTS(SELECT FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt">anchor."occurredAt" AND o."occurredAt"<=statement_timestamp() AND o."resetReason" IS NOT NULL AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED'))
 ), targets AS (
  SELECT t.code,'plan:'||t.plan_target::text,t.name,t.plan_target::bigint,l.estimated,l.estimated>l.km
  FROM tasks t CROSS JOIN latest l
  WHERE t.event_interval IS NULL AND t.plan_km IS NULL AND t.plan_month IS NULL AND t.plan_target IS NOT NULL AND t.plan_set IS NOT NULL
  AND NOT EXISTS(SELECT FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt"<=statement_timestamp() AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED') AND o."occurredAt">=t.plan_set AND (o."resetReason" IS NOT NULL OR o."correctionOfId" IS NOT NULL))
 )
 SELECT * FROM interval_targets UNION ALL SELECT * FROM targets
$f$;

-- Bounded fair scan: only vehicles with a record or user plan, no per-point trigger/poll on phones.
-- Advisory transaction lock prevents two API instances scanning the same queue.
CREATE FUNCTION scc.maintenance_mileage_scan_batch_v1(p_limit integer DEFAULT 16) RETURNS integer
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE v record; x record; n integer:=0; active_keys text[];
BEGIN
 IF NOT scc.maintenance_mileage_enabled_v1() OR NOT pg_try_advisory_xact_lock(hashtextextended('scc-maintenance-mileage-scan-v1',0)) THEN RETURN 0; END IF;
 FOR v IN SELECT ve.id vehicle_id,o.id period_id
 FROM scc."Vehicle" ve JOIN scc."VehicleOwnershipPeriod" o ON o."vehicleId"=ve.id AND o."garageId"=ve."garageId" AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
 LEFT JOIN scc.maintenance_mileage_scan_v1 c ON c.vehicle_id=ve.id AND c.period_id=o.id
 WHERE ve.status='ACTIVE' AND (c.checked_at IS NULL OR c.checked_at<statement_timestamp()-interval '5 minutes')
 AND (EXISTS(SELECT FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=ve.id AND sr."periodId"=o.id AND sr.status='ACTIVE'
   AND (sr."customIntervalKm" IS NOT NULL OR EXISTS(SELECT FROM scc."ServiceTaskCompletion" sc WHERE sc."serviceRecordId"=sr.id AND (sc."nextIntervalKm" IS NOT NULL OR ve."variantId" IS NOT NULL))))
   OR EXISTS(SELECT FROM scc."VehicleMaintenanceSchedule" p WHERE p."vehicleId"=ve.id AND p."periodId"=o.id AND (p."personalNextKm" IS NOT NULL OR p."personalKmInterval" IS NOT NULL))
   OR EXISTS(SELECT FROM scc.maintenance_mileage_notice_v1 z WHERE z.vehicle_id=ve.id AND z.period_id=o.id AND z.resolved_at IS NULL))
 ORDER BY c.checked_at NULLS FIRST,ve.id LIMIT least(greatest(coalesce(p_limit,16),1),16)
 LOOP
  active_keys:=ARRAY[]::text[];
  FOR x IN SELECT * FROM scc.maintenance_mileage_due_v1(v.vehicle_id,v.period_id) d WHERE d.due_km-d.current_km<=1000 AND d.due_km>=0 AND d.current_km>=0
  LOOP
   active_keys:=array_append(active_keys,x.work_key||'|'||x.cycle_key||'|'||x.due_km::text);
   INSERT INTO scc.maintenance_mileage_notice_v1(vehicle_id,period_id,work_key,cycle_key,work_name,due_km,current_km,approximate)
    VALUES(v.vehicle_id,v.period_id,x.work_key,x.cycle_key,left(x.work_name,240),x.due_km,x.current_km,x.approximate)
    ON CONFLICT(vehicle_id,period_id,work_key,cycle_key) DO UPDATE SET resolved_at=NULL WHERE scc.maintenance_mileage_notice_v1.resolved_at IS NOT NULL AND scc.maintenance_mileage_notice_v1.due_km=excluded.due_km;
  END LOOP;
  UPDATE scc.maintenance_mileage_notice_v1 z SET resolved_at=statement_timestamp()
   WHERE z.vehicle_id=v.vehicle_id AND z.period_id=v.period_id AND z.resolved_at IS NULL AND NOT ((z.work_key||'|'||z.cycle_key||'|'||z.due_km::text)=ANY(active_keys));
  INSERT INTO scc.maintenance_mileage_scan_v1 VALUES(v.vehicle_id,v.period_id,statement_timestamp())
   ON CONFLICT(vehicle_id,period_id) DO UPDATE SET checked_at=excluded.checked_at;
  n:=n+1;
 END LOOP;
 RETURN n;
END $f$;

CREATE FUNCTION scc.maintenance_mileage_push_owner_v1(p_subject uuid,p_session uuid,p_action text,p_endpoint text,p_key text,p_notice uuid DEFAULT NULL) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE u uuid;sub scc.maintenance_mileage_push_sub_v1%ROWTYPE;events jsonb;ack_at timestamptz;
BEGIN
 IF NOT scc.maintenance_mileage_enabled_v1() THEN RETURN '{"status":"unavailable"}';END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','register','revoke','inbox','ack') OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$'
  OR (p_action IN ('register','revoke') AND p_endpoint IS NULL) OR (p_endpoint IS NOT NULL AND (length(p_endpoint)>2048 OR p_endpoint !~ '^https://(fcm[.]googleapis[.]com/fcm/send/|updates[.]push[.]services[.]mozilla[.]com/wpush/v2/|web[.]push[.]apple[.]com/)[A-Za-z0-9_:/.-]+$'))
  OR (p_action='ack' AND p_notice IS NULL) OR (p_action<>'ack' AND p_notice IS NOT NULL) THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_action='inbox' THEN
  WITH allowed_garages AS MATERIALIZED (
   SELECT m."garageId" gid FROM scc."GarageMembership" m JOIN scc."Garage" g ON g.id=m."garageId" AND g.kind='PERSONAL'
    WHERE m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   UNION
   SELECT m."garageId" FROM scc."FleetMembership" m JOIN scc."FleetOrganization" f ON f."garageId"=m."garageId" AND f.status='ACTIVE'
    WHERE m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  )
  SELECT coalesce(jsonb_agg(rowobj ORDER BY observed_at DESC),'[]'::jsonb) INTO events FROM (
   SELECT n.observed_at,jsonb_build_object('id',n.id,'vehicleName',coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',coalesce(v."enteredMake",mk.name),coalesce(v."enteredModel",mo.name))),''),'Vehicle'),'workName',n.work_name,'dueKm',n.due_km,'currentKm',n.current_km,'approximate',n.approximate,'observedAt',n.observed_at,'acknowledgedAt',a.acknowledged_at,'resolvedAt',n.resolved_at) rowobj
   FROM allowed_garages ag JOIN scc."Vehicle" v ON v."garageId"=ag.gid AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=ag.gid AND op."endedAt" IS NULL JOIN scc.maintenance_mileage_notice_v1 n ON n.vehicle_id=v.id AND n.period_id=op.id
   LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" mo ON mo.id=v."modelId"
   LEFT JOIN scc.maintenance_mileage_ack_v1 a ON a.notice_id=n.id AND a.user_id=u
   WHERE scc.maintenance_mileage_owner_v1(u,n.vehicle_id,n.period_id)
   ORDER BY n.observed_at DESC,n.id DESC LIMIT 30) q;
  RETURN jsonb_build_object('status','ready','events',events);
 ELSIF p_action='ack' THEN
  IF NOT EXISTS(SELECT FROM scc.maintenance_mileage_notice_v1 n WHERE n.id=p_notice AND scc.maintenance_mileage_owner_v1(u,n.vehicle_id,n.period_id)) THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.maintenance_mileage_ack_v1(notice_id,user_id) VALUES(p_notice,u) ON CONFLICT DO NOTHING;
  SELECT acknowledged_at INTO ack_at FROM scc.maintenance_mileage_ack_v1 WHERE notice_id=p_notice AND user_id=u;
  RETURN jsonb_build_object('status','ready','id',p_notice,'acknowledgedAt',ack_at);
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-maintenance-sub:'||u::text,0));
 IF p_endpoint IS NOT NULL THEN SELECT * INTO sub FROM scc.maintenance_mileage_push_sub_v1 WHERE endpoint=p_endpoint FOR UPDATE;END IF;
 IF p_action='register' THEN
  IF sub.id IS NOT NULL AND sub.user_id<>u AND sub.revoked_at IS NULL THEN RETURN '{"status":"conflict"}';END IF;
  IF (sub.id IS NULL OR sub.user_id<>u OR sub.revoked_at IS NOT NULL) AND (SELECT count(*) FROM scc.maintenance_mileage_push_sub_v1 WHERE user_id=u AND revoked_at IS NULL)>=3 THEN RETURN '{"status":"conflict"}';END IF;
  IF sub.id IS NOT NULL AND sub.user_id<>u THEN DELETE FROM scc.maintenance_mileage_push_sub_v1 WHERE id=sub.id;END IF;
  INSERT INTO scc.maintenance_mileage_push_sub_v1(user_id,endpoint,vapid_key) VALUES(u,p_endpoint,p_key)
   ON CONFLICT(endpoint) DO UPDATE SET vapid_key=excluded.vapid_key,revoked_at=NULL,
    registered_at=CASE WHEN scc.maintenance_mileage_push_sub_v1.revoked_at IS NOT NULL OR scc.maintenance_mileage_push_sub_v1.vapid_key<>excluded.vapid_key THEN clock_timestamp() ELSE scc.maintenance_mileage_push_sub_v1.registered_at END
   WHERE scc.maintenance_mileage_push_sub_v1.user_id=u;
 ELSIF p_action='revoke' THEN
  UPDATE scc.maintenance_mileage_push_sub_v1 SET revoked_at=clock_timestamp() WHERE endpoint=p_endpoint AND user_id=u AND revoked_at IS NULL;
 END IF;
 RETURN jsonb_build_object('status','ready','registered',EXISTS(SELECT FROM scc.maintenance_mileage_push_sub_v1 WHERE user_id=u AND endpoint=p_endpoint AND vapid_key=p_key AND revoked_at IS NULL));
END $f$;

-- Current cycle & threshold are rechecked at dispatch; no previous-owner or stale-work alert.
CREATE FUNCTION scc.maintenance_mileage_notice_live_v1(p_notice uuid,p_user uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT coalesce(scc.maintenance_mileage_enabled_v1() AND EXISTS(
 SELECT FROM scc.maintenance_mileage_notice_v1 n
 WHERE n.id=p_notice AND n.resolved_at IS NULL
  AND scc.maintenance_mileage_owner_v1(p_user,n.vehicle_id,n.period_id)
  AND NOT EXISTS(SELECT FROM scc.maintenance_mileage_ack_v1 a WHERE a.notice_id=n.id AND a.user_id=p_user)
  AND EXISTS(SELECT FROM scc.maintenance_mileage_due_v1(n.vehicle_id,n.period_id) d WHERE d.work_key=n.work_key AND d.cycle_key=n.cycle_key AND d.due_km=n.due_km AND d.due_km-d.current_km<=1000)),false)
$f$;

CREATE FUNCTION scc.maintenance_mileage_push_claim_v1(p_key text) RETURNS TABLE(ticket uuid)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF NOT scc.maintenance_mileage_enabled_v1() OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$' OR NOT pg_try_advisory_xact_lock(hashtextextended('scc-maintenance-push-claim-v1',0)) THEN RETURN; END IF;
 -- Opt-in may receive a still-current unacknowledged cycle once, never resolved history. Limit queue materialization.
 INSERT INTO scc.maintenance_mileage_push_delivery_v1(notice_id,subscription_id)
 SELECT n.id,s.id FROM scc.maintenance_mileage_notice_v1 n
 JOIN scc."Vehicle" v ON v.id=n.vehicle_id
 JOIN scc."Garage" g ON g.id=v."garageId"
 JOIN LATERAL (
  SELECT m."userId" AS uid FROM scc."GarageMembership" m WHERE g.kind='PERSONAL' AND m."garageId"=g.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  UNION
  SELECT m."userId" FROM scc."FleetMembership" m JOIN scc."FleetOrganization" o ON o."garageId"=g.id AND o.status='ACTIVE' WHERE g.kind='ORGANIZATION' AND m."garageId"=g.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 ) owner ON true
 JOIN scc.maintenance_mileage_push_sub_v1 s ON s.user_id=owner.uid AND s.revoked_at IS NULL AND s.vapid_key=p_key
 WHERE n.resolved_at IS NULL
 AND scc.maintenance_mileage_owner_v1(s.user_id,n.vehicle_id,n.period_id)
 AND NOT EXISTS(SELECT FROM scc.maintenance_mileage_ack_v1 a WHERE a.notice_id=n.id AND a.user_id=s.user_id)
 AND NOT EXISTS(SELECT FROM scc.maintenance_mileage_push_delivery_v1 d WHERE d.notice_id=n.id AND d.subscription_id=s.id)
 ORDER BY n.observed_at,n.id,s.id LIMIT 32 ON CONFLICT DO NOTHING;
 RETURN QUERY WITH chosen AS (
  SELECT d.id FROM scc.maintenance_mileage_push_delivery_v1 d JOIN scc.maintenance_mileage_notice_v1 n ON n.id=d.notice_id
  JOIN scc.maintenance_mileage_push_sub_v1 s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
  WHERE n.resolved_at IS NULL  AND d.attempts<2
  AND (d.status IN ('pending','retry') OR (d.status='claimed' AND d.claim_until<statement_timestamp()))
  AND scc.maintenance_mileage_owner_v1(s.user_id,n.vehicle_id,n.period_id)
  ORDER BY n.observed_at,d.id LIMIT 6 FOR UPDATE OF d SKIP LOCKED
 ) UPDATE scc.maintenance_mileage_push_delivery_v1 d SET status='claimed',attempts=d.attempts+1,claimed_at=statement_timestamp(),claim_until=statement_timestamp()+interval '60 seconds'
 FROM chosen c WHERE d.id=c.id RETURNING d.id;
END $f$;
CREATE FUNCTION scc.maintenance_mileage_push_recheck_v1(p_ticket uuid,p_key text) RETURNS text
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT s.endpoint FROM scc.maintenance_mileage_push_delivery_v1 d JOIN scc.maintenance_mileage_notice_v1 n ON n.id=d.notice_id
 JOIN scc.maintenance_mileage_push_sub_v1 s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
 WHERE d.id=p_ticket AND d.status='claimed' AND d.claim_until>=statement_timestamp() AND s.registered_at<=d.claimed_at
 AND scc.maintenance_mileage_notice_live_v1(n.id,s.user_id)
$f$;
CREATE FUNCTION scc.maintenance_mileage_push_finish_v1(p_ticket uuid,p_outcome text) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE sid uuid;
BEGIN
 IF p_outcome IS NULL OR p_outcome NOT IN ('accepted','retry','expired','rejected') THEN RETURN;END IF;
 UPDATE scc.maintenance_mileage_push_delivery_v1 SET status=p_outcome,claim_until=NULL WHERE id=p_ticket AND status='claimed' RETURNING subscription_id INTO sid;
 IF p_outcome='expired' AND sid IS NOT NULL THEN UPDATE scc.maintenance_mileage_push_sub_v1 s SET revoked_at=clock_timestamp() WHERE s.id=sid AND EXISTS(SELECT FROM scc.maintenance_mileage_push_delivery_v1 d JOIN scc.maintenance_mileage_notice_v1 n ON n.id=d.notice_id WHERE d.id=p_ticket AND s.registered_at<=d.claimed_at);END IF;
END $f$;
DO $acl$ DECLARE fn regprocedure; BEGIN
 FOREACH fn IN ARRAY ARRAY['scc.maintenance_mileage_enabled_v1()'::regprocedure,'scc.maintenance_mileage_owner_v1(uuid,uuid,uuid)'::regprocedure,
 'scc.maintenance_mileage_due_v1(uuid,uuid)'::regprocedure,'scc.maintenance_mileage_scan_batch_v1(integer)'::regprocedure,
 'scc.maintenance_mileage_push_owner_v1(uuid,uuid,text,text,text,uuid)'::regprocedure,'scc.maintenance_mileage_notice_live_v1(uuid,uuid)'::regprocedure,
 'scc.maintenance_mileage_push_claim_v1(text)'::regprocedure,'scc.maintenance_mileage_push_recheck_v1(uuid,text)'::regprocedure,'scc.maintenance_mileage_push_finish_v1(uuid,text)'::regprocedure] LOOP
 EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',fn);
 EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role,scc_app_login',fn);
 END LOOP;
END $acl$;
COMMIT;
