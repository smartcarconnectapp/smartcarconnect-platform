
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000531'),('00000000-0000-4000-8000-000000000532'),('00000000-0000-4000-8000-000000000533');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000531','00000000-0000-4000-8000-000000000531'),('10000000-0000-4000-8000-000000000532','00000000-0000-4000-8000-000000000532'),('10000000-0000-4000-8000-000000000533','00000000-0000-4000-8000-000000000533');
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) AS r
 CROSS JOIN unnest(ARRAY['scc.company_staff_capability','scc.company_vehicle_driver_grant']) AS tbl
 WHERE has_table_privilege(r,tbl,'SELECT,INSERT,UPDATE,DELETE') OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid=tbl::regclass)) THEN
  RAISE EXCEPTION 'private tables exposed';
 END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) AS r WHERE has_function_privilege(r,'scc.company_access_action(uuid,uuid,jsonb)','EXECUTE')) THEN
  RAISE EXCEPTION 'public RPC exposed';
 END IF;
END $$;
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE
 a uuid:='00000000-0000-4000-8000-000000000531'; b uuid:='00000000-0000-4000-8000-000000000532'; c uuid:='00000000-0000-4000-8000-000000000533';
 sa uuid:='10000000-0000-4000-8000-000000000531'; sb uuid:='10000000-0000-4000-8000-000000000532'; sc uuid:='10000000-0000-4000-8000-000000000533';
 o uuid:='20000000-0000-4000-8000-000000000531'; z uuid:='20000000-0000-4000-8000-000000000532';
 v uuid:='30000000-0000-4000-8000-000000000531'; w uuid:='30000000-0000-4000-8000-000000000532'; other uuid:='30000000-0000-4000-8000-000000000533';
 vi uuid; wi uuid; pi uuid; oi uuid; bcode uuid; mid uuid; q jsonb; invite jsonb; checkq jsonb; staffq jsonb; grantq jsonb; ref uuid:=gen_random_uuid(); ref2 uuid:=gen_random_uuid(); r jsonb; membership_invite uuid:=gen_random_uuid();
BEGIN
 PERFORM scc.identity_admit(a,sa); bcode:=(scc.identity_admit(b,sb)->>'accountId')::uuid; PERFORM scc.identity_admit(c,sc);
 IF bcode IS NULL THEN RAISE EXCEPTION 'identity fixture failed';END IF;
 PERFORM scc.a17_fleet(a,sa,jsonb_build_object('action','register','organizationId',o,'name','M53 company'));
 PERFORM scc.a17_fleet(c,sc,jsonb_build_object('action','register','organizationId',z,'name','M53 other company'));
 PERFORM scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',o,'vehicleId',v,'make','M53 car A'));
 PERFORM scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',o,'vehicleId',w,'make','M53 car B'));
 PERFORM scc.a17_fleet(c,sc,jsonb_build_object('action','addVehicle','organizationId',z,'vehicleId',other,'make','M53 other car'));
 r:=scc.a17_fleet(a,sa,jsonb_build_object('action','vehicles','organizationId',o));
 SELECT (x->>'periodId')::uuid INTO vi FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=v::text;
 SELECT (x->>'periodId')::uuid INTO wi FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=w::text;
 oi:=(scc.a17_fleet(c,sc,jsonb_build_object('action','vehicles','organizationId',z))->'vehicles'->0->>'periodId')::uuid;
 r:=scc.personal_garage(b,sb,'create','30000000-0000-4000-8000-000000000534','{"nickname":"M53 private"}');
 SELECT (x->>'periodId')::uuid INTO pi FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'='30000000-0000-4000-8000-000000000534';
 IF vi IS NULL OR wi IS NULL OR pi IS NULL OR oi IS NULL THEN RAISE EXCEPTION 'vehicle fixture missing';END IF;
 q:=jsonb_build_object('organizationId',o,'invitationId',membership_invite);
 r:=scc.a17_fleet(a,sa,q||jsonb_build_object('action','invite','recipientCode',bcode,'role','FINANCE'));
 mid:=(r->>'id')::uuid;
 IF mid IS NULL OR (scc.a17_fleet(b,sb,q||'{"action":"accept"}')->>'status') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'staff fixture failed';END IF;
 grantq:=jsonb_build_object('action','company-staff-set','organizationId',o,'membershipId',mid,'capabilities',ARRAY['EXPENSE_READ']);
 staffq:=jsonb_build_object('action','company-staff-check','organizationId',o,'vehicleId',v,'periodId',vi,'capability','EXPENSE_READ');
 checkq:=jsonb_build_object('action','company-driver-check','organizationId',o,'vehicleId',v,'periodId',vi);
 IF (scc.company_access_action(b,sb,staffq)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sb,grantq)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(c,sc,grantq||jsonb_build_object('organizationId',z))->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(a,sa,grantq||'{"capabilities":["GPS"]}')->>'status') IS DISTINCT FROM 'invalid'
 OR (scc.company_access_action(a,sa,grantq||'{"capabilities":["EXPENSE_READ","EXPENSE_READ"]}')->>'status') IS DISTINCT FROM 'invalid'
 OR (scc.company_access_action(a,sa,grantq||'{"capabilities":{}}')->>'status') IS DISTINCT FROM 'invalid'
 OR (scc.company_access_action(a,sa,grantq)->>'status') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'staff owner/default/scoping boundary';END IF;
 IF (scc.company_access_action(b,sb,staffq)->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,staffq||jsonb_build_object('vehicleId',w,'periodId',wi))->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,staffq||'{"capability":"EXPENSE_APPEND"}')->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sb,staffq||jsonb_build_object('vehicleId',other,'periodId',oi))->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sb,staffq||jsonb_build_object('vehicleId','30000000-0000-4000-8000-000000000534','periodId',pi))->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sc,staffq)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sb,checkq)->>'status') IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'staff capability isolation';END IF;
 DECLARE expense jsonb; writeq jsonb; eid uuid:=gen_random_uuid(); month_now text:=to_char(clock_timestamp() AT TIME ZONE 'Asia/Bangkok','YYYY-MM');
 BEGIN
  expense:=jsonb_build_object('action','list','scope','vehicle','period',month_now);
  writeq:=expense||jsonb_build_object('action','record','requestId',eid,'category','OTHER','amount','123.45','occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
  IF (scc.company_scoped_expenses(b,sb,v,expense)->>'canRead') IS DISTINCT FROM 'true'
  OR (scc.company_scoped_expenses(b,sb,v,writeq)->>'status') IS DISTINCT FROM 'denied'
  OR (scc.company_scoped_expenses(b,sb,v,expense||'{"scope":"all"}')->>'status') IS DISTINCT FROM 'denied'
  OR (scc.company_scoped_expenses(b,sb,other,expense)->>'status') IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'M54 read-only isolation';END IF;
  IF (scc.company_access_action(a,sa,grantq||'{"capabilities":["EXPENSE_APPEND"]}')->>'status') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M54 set append';END IF;
  IF (scc.company_scoped_expenses(b,sb,v,writeq||'{"odometerKm":"3000"}')->>'status') IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'M54 odometer escape';END IF;
  r:=scc.company_scoped_expenses(b,sb,v,writeq);
  IF r->>'status' IS DISTINCT FROM 'ready' OR r->'entries' IS DISTINCT FROM '[]'::jsonb OR r->>'canRead' IS DISTINCT FROM 'false' OR r->>'canAppend' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'M54 append-only result %',r;END IF;
  IF (scc.company_scoped_expenses(b,sb,v,writeq)->>'replayed') IS DISTINCT FROM 'true'
   OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(scc.personal_expenses(a,sa,v,expense)->'entries') x WHERE x->>'id'=eid::text)
   THEN RAISE EXCEPTION 'M54 expense not both canonical and idempotent';END IF;
  IF (scc.company_access_action(a,sa,grantq||'{"capabilities":[]}')->>'status') IS DISTINCT FROM 'ready'
   OR (scc.company_scoped_expenses(b,sb,v,writeq)->>'status') IS DISTINCT FROM 'denied'
   OR (scc.company_scoped_expenses(b,sb,v,expense)->>'status') IS DISTINCT FROM 'denied'
   OR (scc.company_access_action(a,sa,grantq)->>'status') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M54 immediate permission revoke';END IF;
 END;
 invite:=checkq||jsonb_build_object('action','company-driver-issue','recipientCode',bcode,'invitationId',ref);
 q:=jsonb_build_object('action','company-driver-accept','organizationId',o,'invitationId',ref);
 IF (scc.company_access_action(b,sb,invite)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(a,sa,invite||jsonb_build_object('periodId',wi))->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(a,sa,invite||'{"endsAt":"2000-01-01T00:00:00Z"}')->>'status') IS DISTINCT FROM 'invalid'
 OR (scc.company_access_action(a,sa,invite)->>'state') IS DISTINCT FROM 'PENDING'
 OR (scc.company_access_action(a,sa,invite)->>'state') IS DISTINCT FROM 'PENDING'
 OR (scc.company_access_action(a,sa,invite||jsonb_build_object('invitationId',gen_random_uuid()))->>'status') IS DISTINCT FROM 'conflict'
 OR (scc.company_access_action(b,sb,checkq)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(c,sc,q)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(c,sc,'{"action":"company-driver-mine"}')->'items') IS DISTINCT FROM '[]'::jsonb
 OR (scc.company_access_action(b,sb,'{"action":"company-driver-mine"}')->'items'->0->>'vehicleId') IS DISTINCT FROM v::text THEN RAISE EXCEPTION 'driver invitation boundary';END IF;
 IF (scc.company_access_action(b,sb,q)->>'state') IS DISTINCT FROM 'ACTIVE'
 OR (scc.company_access_action(b,sb,q)->>'state') IS DISTINCT FROM 'ACTIVE'
 OR (scc.company_access_action(b,sb,checkq)->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,checkq||jsonb_build_object('vehicleId',w,'periodId',wi))->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(a,sa,invite||jsonb_build_object('vehicleId',w,'periodId',wi,'invitationId',ref2))->>'state') IS DISTINCT FROM 'PENDING'
 OR (scc.company_access_action(b,sb,q||jsonb_build_object('invitationId',ref2))->>'state') IS DISTINCT FROM 'ACTIVE'
 THEN RAISE EXCEPTION 'driver acceptance not isolated';END IF;
 r:=scc.company_access_action(a,sa,checkq||'{"action":"company-driver-list"}');
 IF (r->'items'->0->>'invitationId') IS DISTINCT FROM ref::text OR jsonb_array_length(r->'items')<>1
 OR (scc.company_access_action(b,sb,checkq||'{"action":"company-driver-list"}')->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(c,sc,checkq||'{"action":"company-driver-list"}')->>'status') IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'owner projection exposed a different vehicle or staff/third-party access';END IF;
 IF (scc.company_access_action(c,sc,q||'{"action":"company-driver-close"}')->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(a,sa,q||'{"action":"company-driver-close"}')->>'state') IS DISTINCT FROM 'CLOSED'
 OR (scc.company_access_action(b,sb,checkq)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sb,q)->>'status') IS DISTINCT FROM 'conflict'
 OR (scc.company_access_action(b,sb,checkq||jsonb_build_object('vehicleId',w,'periodId',wi))->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,staffq)->>'status') IS DISTINCT FROM 'ready'
 OR (scc.a17_fleet(b,sb,jsonb_build_object('action','vehicles','organizationId',o))->>'role') IS DISTINCT FROM 'FINANCE'
 THEN RAISE EXCEPTION 'revocation crossed permissions';END IF;
 IF (scc.a17_fleet(a,sa,jsonb_build_object('action','revoke','organizationId',o,'membershipId',mid))->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,staffq)->>'status') IS DISTINCT FROM 'denied'
 OR (scc.company_access_action(b,sb,checkq||jsonb_build_object('vehicleId',w,'periodId',wi))->>'status') IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'staff membership revocation changed independent driver access';END IF;
 q:=jsonb_build_object('organizationId',o,'invitationId',gen_random_uuid());
 IF (scc.a17_fleet(a,sa,q||jsonb_build_object('action','invite','recipientCode',bcode,'role','FINANCE'))->>'status') IS DISTINCT FROM 'ready'
 OR (scc.a17_fleet(b,sb,q||'{"action":"accept"}')->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,staffq)->>'status') IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'old staff permissions revived';END IF;
 IF (scc.company_access_action(a,sa,grantq)->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(a,sa,grantq||'{"capabilities":[]}')->>'status') IS DISTINCT FROM 'ready'
 OR (scc.company_access_action(b,sb,staffq)->>'status') IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'explicit staff capability removal failed';END IF;
END
$test$;
ROLLBACK;
SELECT 'M53_COMPANY_STAFF_AND_DRIVER_GRANTS_PASS';
