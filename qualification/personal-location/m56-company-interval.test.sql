BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000551'),('00000000-0000-4000-8000-000000000552'),('00000000-0000-4000-8000-000000000553');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000551','00000000-0000-4000-8000-000000000551'),('10000000-0000-4000-8000-000000000552','00000000-0000-4000-8000-000000000552'),('10000000-0000-4000-8000-000000000553','00000000-0000-4000-8000-000000000553');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000551'; d uuid:='00000000-0000-4000-8000-000000000552'; f uuid:='00000000-0000-4000-8000-000000000553';
 sa uuid:='10000000-0000-4000-8000-000000000551'; sd uuid:='10000000-0000-4000-8000-000000000552'; sf uuid:='10000000-0000-4000-8000-000000000553';
 org uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); w uuid:=gen_random_uuid(); period uuid; other_period uuid;
 drv uuid; fin uuid; staff uuid; inv uuid:=gen_random_uuid(); ini uuid:=gen_random_uuid(); job uuid:=gen_random_uuid(); bill uuid:=gen_random_uuid(); bill2 uuid:=gen_random_uuid();
 r jsonb; scope jsonb; config jsonb; details jsonb; sample bytea:=decode('ffd8'||repeat('00',20)||'ffd9','hex');
BEGIN
 PERFORM scc.identity_admit(a,sa);drv:=(scc.identity_admit(d,sd)->>'accountId')::uuid;fin:=(scc.identity_admit(f,sf)->>'accountId')::uuid;
 PERFORM scc.a17_fleet(a,sa,jsonb_build_object('action','register','organizationId',org,'name','Company evidence fixture'));
 PERFORM scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',v,'make','Fixture company car'));
 PERFORM scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',w,'make','Fixture other car'));
 r:=scc.a17_fleet(a,sa,jsonb_build_object('action','vehicles','organizationId',org));
 SELECT (x->>'periodId')::uuid INTO period FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=v::text;
 SELECT (x->>'periodId')::uuid INTO other_period FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=w::text;
 IF period IS NULL OR other_period IS NULL THEN RAISE EXCEPTION 'vehicle fixture';END IF;
 scope:=jsonb_build_object('organizationId',org,'invitationId',inv);
 IF (scc.company_access_action(a,sa,scope||jsonb_build_object('action','company-driver-issue','vehicleId',v,'periodId',period,'recipientCode',drv))->>'state') IS DISTINCT FROM 'PENDING'
 OR (scc.company_access_action(d,sd,scope||'{"action":"company-driver-accept"}')->>'state') IS DISTINCT FROM 'ACTIVE'
 THEN RAISE EXCEPTION 'driving fixture';END IF;
 IF (scc.company_handoff_owner_action(d,sd,v,period,'policy-set',NULL,NULL,'ACCOUNTING')->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_handoff_owner_action(a,sa,v,period,'policy-set',NULL,NULL,'ACCOUNTING')->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_handoff_photo_action(d,sd,v,period,job,'upload','EXPENSE',bill,'BILL',sample)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_handoff_owner_action(a,sa,v,period,'member-set',inv,ARRAY['CAPTURE_SUBMIT','EXPENSE_APPEND'],NULL)->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_handoff_photo_action(d,sd,w,other_period,job,'upload','EXPENSE',bill,'BILL',sample)->>'status') IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'owner and default driver permissions';END IF;
 r:=scc.a17_fleet(a,sa,jsonb_build_object('organizationId',org,'invitationId',ini,'action','invite','recipientCode',fin,'role','FINANCE'));
 staff:=(r->>'id')::uuid;
 IF staff IS NULL OR (scc.a17_fleet(f,sf,jsonb_build_object('action','accept','organizationId',org,'invitationId',ini))->>'status') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'staff fixture';END IF;
 config:=jsonb_build_object('action','company-staff-set','organizationId',org,'membershipId',staff);
 IF (scc.company_access_action(a,sa,config||'{"capabilities":["CAPTURE_REVIEW","EXPENSE_APPEND"]}')->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_handoff_photo_action(d,sd,v,period,job,'upload','EXPENSE',bill,'BILL',sample)->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_handoff_photo_action(d,sd,v,period,job,'upload','EXPENSE',bill2,'BILL',decode('ffd8'||repeat('01',20)||'ffd9','hex'))->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_handoff_photo_action(d,sd,v,period,gen_random_uuid(),'upload','EXPENSE',gen_random_uuid(),'BILL',sample)->>'status') IS DISTINCT FROM 'conflict'
 OR (scc.company_handoff_queue(f,sf,NULL)->'vehicles'->0->'jobs'->0->>'billPhotos') IS DISTINCT FROM '2'
 OR (scc.vehicle_handoff_queue(f,sf,NULL)->'vehicles') IS DISTINCT FROM '[]'::jsonb
 THEN RAISE EXCEPTION 'queue segregation or photo locking';END IF;
 details:=jsonb_build_object('occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'photos',jsonb_build_array(bill,bill2),'amount','89.50','category','OTHER');
 IF (scc.company_handoff_confirm(d,sd,v,period,job,details)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_handoff_confirm(f,sf,v,period,job,details)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_handoff_photo_action(f,sf,v,period,job,'list',NULL,NULL,NULL,NULL)->>'canConfirm') IS DISTINCT FROM 'false'
 OR (scc.company_handoff_photo_action(f,sf,w,other_period,job,'view',NULL,bill,NULL,NULL)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(a,sa,config||'{"capabilities":["ACCOUNTING_CONFIRM","CAPTURE_REVIEW","EXPENSE_APPEND","ODOMETER_APPEND","ENERGY_APPEND"]}')->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_handoff_photo_action(f,sf,v,period,job,'list',NULL,NULL,NULL,NULL)->>'canConfirm') IS DISTINCT FROM 'true'
 OR (scc.company_handoff_confirm(f,sf,v,period,job,details||jsonb_build_object('photos',jsonb_build_array(bill)))->>'status') IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'accounting confirmation gates';END IF;
 IF (scc.company_handoff_confirm(f,sf,v,period,job,details)->>'recordId') IS DISTINCT FROM job::text
 OR (scc.company_handoff_confirm(f,sf,v,period,job,details)->>'replayed') IS DISTINCT FROM 'true'
 OR (scc.company_handoff_photo_action(f,sf,v,period,job,'view',NULL,bill,NULL,NULL)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_handoff_queue(f,sf,NULL)->'vehicles'->0->'jobs') IS DISTINCT FROM '[]'::jsonb
 OR (scc.company_access_action(a,sa,scope||'{"action":"company-driver-close"}')->>'state') IS DISTINCT FROM 'CLOSED'
 OR (scc.company_handoff_photo_action(d,sd,v,period,gen_random_uuid(),'upload','EXPENSE',gen_random_uuid(),'BILL',sample)->>'status') IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'atomic cleanup/replay/revocation';END IF;
 DECLARE own_inv uuid:=gen_random_uuid(); direct_job uuid:=gen_random_uuid(); driver_scope jsonb;
 BEGIN
  driver_scope:=jsonb_build_object('organizationId',org,'invitationId',own_inv);
  IF (scc.company_access_action(a,sa,driver_scope||jsonb_build_object('action','company-driver-issue','vehicleId',w,'periodId',other_period,'recipientCode',drv))->>'state') IS DISTINCT FROM 'PENDING'
  OR (scc.company_access_action(d,sd,driver_scope||'{"action":"company-driver-accept"}')->>'state') IS DISTINCT FROM 'ACTIVE'
  OR (scc.company_handoff_owner_action(a,sa,w,other_period,'policy-set',NULL,NULL,'SELF')->>'status') IS DISTINCT FROM 'ready'
  OR (scc.company_handoff_owner_action(a,sa,w,other_period,'member-set',own_inv,ARRAY['ODOMETER_APPEND','SERVICE_APPEND'],NULL)->>'status') IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'direct grant fixture';END IF;
  details:=jsonb_build_object('occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'photos','[]'::jsonb,'directEvent','ODOMETER','odometerKm','12345');
  IF (scc.company_handoff_confirm(d,sd,w,other_period,direct_job,details)->>'status') IS DISTINCT FROM 'denied'
   OR (scc.company_access_action(a,sa,config||'{"capabilities":[]}')->>'status') IS DISTINCT FROM 'ready'
   OR (scc.company_handoff_queue(d,sd,NULL)->'vehicles'->0->'directTypes'->>0) IS DISTINCT FROM 'ODOMETER'
   OR (scc.company_handoff_confirm(d,sd,w,other_period,direct_job,details)->>'recordId') IS DISTINCT FROM direct_job::text
   OR (scc.company_handoff_confirm(d,sd,w,other_period,direct_job,details)->>'replayed') IS DISTINCT FROM 'true'
   THEN RAISE EXCEPTION 'direct only for authorized sole driver with self policy and no accounting assignment';END IF;
  IF (scc.company_handoff_confirm(d,sd,w,other_period,md5('m56-company-service')::uuid,details||
   '{"directEvent":"OIL_CHANGE","odometerKm":"12345","nextIntervalKm":"7000"}')->>'status') IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'company interval confirmation';END IF;

  IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='scc' AND table_name='ServiceTaskCompletion' AND column_name='nextIntervalKm') THEN
   -- The application login may not read the underlying table; the companion assertion uses the trusted test session.
   NULL;
  END IF;

 END;
END $test$;
RESET ROLE;
DO $check$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM scc."ServiceTaskCompletion" c JOIN scc."MaintenanceTask" t ON t.id=c."taskId"
 JOIN scc."ServiceRecord" s ON s.id=c."serviceRecordId" JOIN scc."OdometerRecord" o ON o.id=s."odometerRecordId"
 WHERE s.id=md5('m56-company-service')::uuid AND t.code='ENGINE_OIL' AND c."nextIntervalKm"=7000 AND o."valueKm"=12345)
 THEN RAISE EXCEPTION 'company interval did not link to canonical maintenance task'; END IF;
 IF (SELECT count(*) FROM scc.vehicle_evidence_handoff w JOIN scc."Expense" e ON e.id=w.expense_id
 WHERE w.company_organization_id IS NOT NULL AND w.state='CLEARED' AND e.amount=89.50 AND e."vehicleId"=w.vehicle_id AND e."periodId"=w.period_id)<>1
 OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_handoff w ON w.id=p.job_id WHERE w.company_organization_id IS NOT NULL)
 OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob)
 THEN RAISE EXCEPTION 'M55 canonical preservation or live bytes';END IF;
END $check$;
ROLLBACK;
SELECT 'M56_COMPANY_INTERVAL_AND_EXISTING_CLEARANCE_PASS';
