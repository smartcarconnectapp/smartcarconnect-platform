BEGIN;
DO $$
DECLARE u uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); v2 uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid(); x uuid:=gen_random_uuid(); x2 uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); o2 uuid:=gen_random_uuid(); sp uuid:=gen_random_uuid(); sl uuid:=gen_random_uuid(); so uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
BEGIN
 INSERT INTO scc."AppUser" (id,"authSubject","updatedAt") VALUES (u,u,now());
 INSERT INTO scc."Garage" (id,kind,name,"createdById","updatedAt") VALUES (g,'PERSONAL','analytics fixture',u,now());
 INSERT INTO scc."Vehicle" (id,"garageId","updatedAt") VALUES (v,g,now()),(v2,g,now());
 INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","updatedAt") VALUES (p,v,g,now(),now()),(p2,v2,g,now(),now());
 INSERT INTO scc."VehicleDocumentExpiry" (id,"vehicleId","periodId",type,"expiresOn","updatedAt") VALUES (x,v,p,'ROAD_TAX',current_date,now()),(x2,v2,p2,'ROAD_TAX',current_date,now());
 INSERT INTO scc."CareOpportunity" (id,"vehicleId","periodId","expiryId","cycleKey","triggerState",eligibility,"triggerVersion","dueOn","detectedAt","actualDueAt","updatedAt") VALUES (o,v,p,x,'tax-1','DUE','ELIGIBLE','v1',current_date,now(),now(),now()),(o2,v2,p2,x2,'tax-1','DUE','ELIGIBLE','v1',current_date,now(),now(),now());
 BEGIN
 INSERT INTO scc."CareOpportunity" (id,"vehicleId","periodId","expiryId","cycleKey","triggerState","triggerVersion","dueOn","detectedAt","updatedAt") VALUES (gen_random_uuid(),v,p,x2,'bad','UPCOMING','v1',current_date,now(),now());
 RAISE EXCEPTION 'cross-vehicle due cycle admitted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS care source scope'; END;
 BEGIN
 INSERT INTO scc."CareOpportunity" (id,"vehicleId","periodId","expiryId","cycleKey","triggerState","triggerVersion","dueOn","detectedAt","updatedAt") VALUES (gen_random_uuid(),v,p,x,'tax-1','UPCOMING','v1',current_date,now(),now());
 RAISE EXCEPTION 'duplicate due cycle admitted';
 EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS due cycle dedupe'; END;
 INSERT INTO scc."ServiceProvider" (id,name,"updatedAt") VALUES (sp,'analytics fixture',now());
 INSERT INTO scc."ServiceLocation" (id,"providerId",name,"updatedAt") VALUES (sl,sp,'analytics fixture',now());
 INSERT INTO scc."ServiceOffering" (id,"locationId",name,"updatedAt") VALUES (so,sl,'analytics fixture',now());
 INSERT INTO scc."RecommendationExposure" (id,"opportunityId","vehicleId","periodId","serviceOfferingId","eventKey","presentedAt","rankingVersion",position,channel,"presentationVersion","updatedAt") VALUES (e,o,v,p,so,'analytics-exposure-1',now(),'r1',1,'fixture','p1',now());
 INSERT INTO scc."RecommendationEngagementEvent" (id,"exposureId","opportunityId","eventKey",kind,"occurredAt","updatedAt") VALUES (gen_random_uuid(),e,o,'analytics-click-1','CLICK',now(),now());
 BEGIN
 INSERT INTO scc."RecommendationEngagementEvent" (id,"exposureId","opportunityId","eventKey",kind,"occurredAt","updatedAt") VALUES (gen_random_uuid(),e,o2,'analytics-click-bad','CLICK',now(),now());
 RAISE EXCEPTION 'cross-cycle engagement admitted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS engagement scope'; END;
 BEGIN
 INSERT INTO scc."CareOutcome" (id,"opportunityId","vehicleId","periodId","exposureId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","occurredAt","observedAt","updatedAt") VALUES (gen_random_uuid(),o,v,p,e,'USER_REPORT','PURCHASE','CONFIRMED','PLATFORM_TRACKED','analytics-false','fixture','a1',now(),now(),now());
 RAISE EXCEPTION 'unverified conversion admitted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS unverified conversion rejected'; END;
 INSERT INTO scc."CareOutcome" (id,"opportunityId","vehicleId","periodId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","occurredAt","observedAt","updatedAt") VALUES (gen_random_uuid(),o,v,p,'USER_REPORT','CARE_COMPLETION','REPORTED','OUTSIDE_PLATFORM','analytics-report','fixture','a1',now(),now(),now());
 IF (SELECT count(*) FROM scc."CareOutcome" WHERE state='CONFIRMED') <> 0 THEN RAISE EXCEPTION 'click/report counted as confirmed'; END IF;
 RAISE NOTICE 'PASS reported outside care kept separate';
END $$;
ROLLBACK;

-- A15 actual native transaction and identity boundaries (isolated rollback only).
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000251'),('00000000-0000-4000-8000-000000000252'),('00000000-0000-4000-8000-000000000253');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000251','00000000-0000-4000-8000-000000000251'),('10000000-0000-4000-8000-000000000252','00000000-0000-4000-8000-000000000252'),('10000000-0000-4000-8000-000000000253','00000000-0000-4000-8000-000000000253');
SET LOCAL ROLE scc_app_login;
DO $a15$
DECLARE a uuid:='00000000-0000-4000-8000-000000000251'; b uuid:='00000000-0000-4000-8000-000000000252'; c uuid:='00000000-0000-4000-8000-000000000253'; sa uuid:='10000000-0000-4000-8000-000000000251'; sb uuid:='10000000-0000-4000-8000-000000000252'; sc uuid:='10000000-0000-4000-8000-000000000253'; v uuid:='20000000-0000-4000-8000-000000000251'; w uuid:='20000000-0000-4000-8000-000000000252'; o uuid:='30000000-0000-4000-8000-000000000251'; e uuid:='30000000-0000-4000-8000-000000000252'; t uuid:='40000000-0000-4000-8000-000000000251'; invite uuid:='40000000-0000-4000-8000-000000000252'; oldp uuid; newp uuid; target uuid; third uuid; r jsonb; p jsonb; offer jsonb; accept jsonb; d text;
BEGIN
 IF scc.identity_admit(a,sa)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'admit owner'; END IF;
 r:=scc.identity_admit(b,sb);target:=(r->>'accountId')::uuid;
 r:=scc.identity_admit(c,sc);third:=(r->>'accountId')::uuid;
 IF target IS NULL OR third IS NULL THEN RAISE EXCEPTION 'admit target'; END IF;
 r:=scc.personal_garage(a,sa,'create',v,'{"make":"Fixture","model":"A15 car"}');
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'garage'; END IF;
 SELECT (x->>'periodId')::uuid INTO oldp FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=v::text;
 IF oldp IS NULL THEN RAISE EXCEPTION 'old period'; END IF;
 IF scc.personal_garage(a,sa,'create',w,'{"nickname":"Pending fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'garage 2'; END IF;
 IF scc.personal_usage(a,sa,v,jsonb_build_object('action','odometer','requestId',o,'occurredAt','2025-01-01T00:00:00Z','odometerKm','1234'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'odo'; END IF;
 IF scc.personal_expenses(a,sa,v,jsonb_build_object('action','record','period','2025-04','scope','vehicle','requestId',e,'occurredAt','2025-04-01T00:00:00Z','amount','150.25','category','CAR_WASH'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'expense'; END IF;
 IF scc.a15_personal_history(b,sb,oldp,true)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign export'; END IF;
 r:=scc.a15_personal_history(a,sa,oldp,false);
 IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'kind'<>'odometer' THEN RAISE EXCEPTION 'default expense isolation %',r; END IF;
 r:=scc.a15_personal_history(a,sa,oldp,true);
 IF jsonb_array_length(r->'rows')<>2 THEN RAISE EXCEPTION 'opt-in history %',r; END IF;
 IF scc.a13_family(a,sa,jsonb_build_object('action','invite','vehicleId',v,'recipientCode',third,'role','EDITOR','inviteId',invite))->>'status' IS DISTINCT FROM 'ready' OR scc.a13_family(c,sc,jsonb_build_object('action','accept','inviteId',invite))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'family fixture'; END IF;
 p:=jsonb_build_object('action','preview','vehicleId',v,'recipientCode',target,'selection',jsonb_build_array(jsonb_build_object('kind','odometer','id',o)));
 IF scc.a15_transfer(c,sc,p)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'shared actor transfer'; END IF;
 -- An unfinished image must not be stranded in a former-owner period.
 r:=scc.a14_pending_capture(a,sa,w,jsonb_build_object('action','reserve','attachmentId','50000000-0000-4000-8000-000000000251','sizeBytes','1024','checksum',repeat('a',64)));
 IF r->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'pending evidence fixture %',r; END IF;
 r:=scc.a15_transfer(a,sa,jsonb_build_object('action','preview','vehicleId',w,'recipientCode',target,'selection','[]'::jsonb));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'pending preview'; END IF;
 r:=scc.a15_transfer(a,sa,jsonb_build_object('action','offer','vehicleId',w,'recipientCode',target,'selection','[]'::jsonb,'transferId','40000000-0000-4000-8000-000000000253','digest',r->>'digest'));
 IF r->>'reason' IS DISTINCT FROM 'pending_evidence' THEN RAISE EXCEPTION 'pending evidence transfer allowed %',r; END IF;
 IF scc.a15_transfer(a,sa,p||jsonb_build_object('selection',jsonb_build_array(jsonb_build_object('kind','expense','id',e))))->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'expense disclosure'; END IF;
 r:=scc.a15_transfer(a,sa,p);d:=r->>'digest';
 IF r->>'status' IS DISTINCT FROM 'ready' OR d IS NULL THEN RAISE EXCEPTION 'preview %',r; END IF;
 offer:=p||jsonb_build_object('action','offer','transferId',t,'digest',d);
 IF scc.a15_transfer(a,sa,offer||jsonb_build_object('digest',repeat('0',64)))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'tampered digest'; END IF;
 IF scc.a15_transfer(a,sa,offer)->>'state' IS DISTINCT FROM 'PENDING' OR scc.a15_transfer(a,sa,offer)->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'offer/replay'; END IF;
 accept:=jsonb_build_object('action','accept','transferId',t,'digest',d);
 IF scc.a15_transfer(c,sc,accept)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign acceptance'; END IF;
 IF jsonb_array_length(scc.a15_transfer(c,sc,'{"action":"list"}')->'transfers')<>0 THEN RAISE EXCEPTION 'foreign disclosure'; END IF;
 PERFORM pg_sleep(0.02);
 IF scc.a15_transfer(b,sb,accept)->>'state' IS DISTINCT FROM 'COMPLETED' OR scc.a15_transfer(b,sb,accept)->>'state' IS DISTINCT FROM 'COMPLETED' THEN RAISE EXCEPTION 'accept/replay'; END IF;
 IF scc.personal_usage(a,sa,v,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' OR scc.personal_usage(c,sc,v,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'old access'; END IF;
 r:=scc.personal_usage(b,sb,v,'{"action":"list"}');newp:=(r->>'periodId')::uuid;
 IF r->>'status' IS DISTINCT FROM 'ready' OR newp IS NULL OR newp=oldp OR jsonb_array_length(r->'odometer')<>0 THEN RAISE EXCEPTION 'new period %',r; END IF;
 IF scc.a15_personal_history(b,sb,oldp,true)->>'status' IS DISTINCT FROM 'denied' OR jsonb_array_length(scc.a15_personal_history(a,sa,oldp,true)->'rows')<>2 THEN RAISE EXCEPTION 'historical privacy'; END IF;
 IF scc.a15_transfer(a,sa,jsonb_build_object('action','received','vehicleId',v))->>'status' IS DISTINCT FROM 'denied' OR scc.a15_transfer(c,sc,jsonb_build_object('action','received','vehicleId',v))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'received history foreign access'; END IF;
 r:=scc.a15_transfer(b,sb,jsonb_build_object('action','received','vehicleId',v));
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'received')<>1 OR r->'received'->0->'snapshot'->'facts'->0->>'km' IS DISTINCT FROM '1234' THEN RAISE EXCEPTION 'in-car received history %',r; END IF;
 r:=scc.a15_transfer(b,sb,'{"action":"list"}');
 IF jsonb_array_length(r->'transfers')<>1 OR r->'transfers'->0->'snapshot'->'facts'->0->>'km'<>'1234' THEN RAISE EXCEPTION 'retained disclosure'; END IF;
END $a15$;
RESET ROLE;
DO $a15$
BEGIN
 IF (SELECT count(*) FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"='20000000-0000-4000-8000-000000000251')<>2 OR (SELECT count(*) FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"='20000000-0000-4000-8000-000000000251' AND "endedAt" IS NULL)<>1 THEN RAISE EXCEPTION 'period continuity'; END IF;
 IF (SELECT count(*) FROM scc."Expense" WHERE "vehicleId"='20000000-0000-4000-8000-000000000251')<>1 OR (SELECT count(*) FROM scc."OdometerRecord" WHERE "vehicleId"='20000000-0000-4000-8000-000000000251')<>1 THEN RAISE EXCEPTION 'canonical duplication'; END IF;
 IF (SELECT count(*) FROM scc."TransferOdometerDisclosure" WHERE "transferId"='40000000-0000-4000-8000-000000000251')<>1 THEN RAISE EXCEPTION 'typed disclosure'; END IF;
 IF has_function_privilege('authenticated','scc.a15_transfer(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.a15_transfer_snapshot(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'transfer ACL'; END IF;
END $a15$;
ROLLBACK;
