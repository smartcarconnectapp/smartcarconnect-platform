-- Execute only inside the disposable full-schema M51 rehearsal (M45 omitted).
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO auth.users(id) VALUES (md5('m51-native-owner')::uuid),(md5('m51-native-driver')::uuid),(md5('m51-native-accountant')::uuid);
INSERT INTO auth.sessions(id,user_id) SELECT md5(k||'-session')::uuid,md5(k)::uuid FROM unnest(ARRAY['m51-native-owner','m51-native-driver','m51-native-accountant']) k;
SET LOCAL ROLE scc_app_login;
DO $setup$ DECLARE o uuid:=md5('m51-native-owner')::uuid; os uuid:=md5('m51-native-owner-session')::uuid; BEGIN
 IF scc.identity_admit(o,os)->>'status' IS DISTINCT FROM 'active'
 OR scc.personal_garage(o,os,'create',md5('m51-native-car')::uuid,'{"nickname":"M51 locally isolated"}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'fixture vehicle setup'; END IF;
END $setup$;
DO $test$
DECLARE
 o uuid:=md5('m51-native-owner')::uuid; os uuid:=md5('m51-native-owner-session')::uuid;
 d uuid:=md5('m51-native-driver')::uuid; ds uuid:=md5('m51-native-driver-session')::uuid;
 a uuid:=md5('m51-native-accountant')::uuid; ars uuid:=md5('m51-native-accountant-session')::uuid;
 v uuid:=md5('m51-native-car')::uuid; p uuid; tok uuid; req uuid; j uuid; photo uuid:=gen_random_uuid(); h uuid:=gen_random_uuid();
 r jsonb; day date:=(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 t text; dat jsonb;
BEGIN
 IF scc.identity_admit(o,os)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(d,ds)->>'status' IS DISTINCT FROM 'active'
 OR scc.identity_admit(a,ars)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'identity setup'; END IF;
 r:=scc.personal_garage(o,os,'list',NULL,NULL);
 p:=(r#>>'{vehicles,0,periodId}')::uuid;
 IF p IS NULL THEN RAISE EXCEPTION 'garage setup %',r; END IF;
 t:=to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
 -- Allow timestamp rounding before the first canonical write.
 PERFORM pg_sleep(0.02);
 t:=to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
 tok:=(scc.driver_invitation_link_action(o,os,'create',v,p,NULL,NULL,NULL,false)->>'token')::uuid;
 IF tok IS NULL THEN RAISE EXCEPTION 'standing link'; END IF;
 r:=scc.driver_invitation_link_action(d,ds,'request',NULL,NULL,tok,NULL,NULL,false);
 req:=(scc.driver_invitation_link_action(o,os,'list',v,p,NULL,NULL,NULL,false)#>>'{requests,0,requestId}')::uuid;
 IF req IS NULL OR scc.driver_invitation_link_action(o,os,'approve',v,p,NULL,req,NULL,false)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'standing approval %',r; END IF;
 IF scc.vehicle_handoff_owner_action(o,os,v,p,'policy-set',NULL,NULL,'SELF')->>'status' IS DISTINCT FROM 'ready'
 OR scc.vehicle_handoff_owner_action(o,os,v,p,'member-set',req,ARRAY['CAPTURE_SUBMIT','ODOMETER_APPEND','ENERGY_APPEND','SERVICE_APPEND','DOCUMENT_APPEND'],NULL)->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'owner policy/individual driver grants'; END IF;
 FOR j,dat IN SELECT gen_random_uuid(),x FROM (VALUES
  ('{"directEvent":"FUEL","amount":"600","quantity":"15","odometerKm":"123456"}'::jsonb),
  ('{"directEvent":"CHARGING","amount":"80","quantity":"8"}'::jsonb),
  ('{"directEvent":"TIRES","odometerKm":"123456"}'::jsonb),
  (jsonb_build_object('directEvent','TAX','documentType','ROAD_TAX','effectiveFrom',day,'expiresOn',day+365,'renewCurrent','yes')),
  (jsonb_build_object('directEvent','TAX','documentType','ROAD_TAX','effectiveFrom',day+365,'expiresOn',day+730,'renewCurrent','yes')),
  (jsonb_build_object('directEvent','TAX','documentType','INSPECTION','effectiveFrom',day,'expiresOn',day+365,'renewCurrent','yes')),
  (jsonb_build_object('directEvent','INSURANCE','documentType','COMPULSORY_INSURANCE','effectiveFrom',day,'expiresOn',day+365,'renewCurrent','yes')),
  (jsonb_build_object('directEvent','INSURANCE','documentType','VOLUNTARY_INSURANCE','effectiveFrom',day,'expiresOn',day+365,'renewCurrent','yes'))
 ) AS q(x) LOOP
  dat:=dat||jsonb_build_object('occurredAt',t,'photos','[]'::jsonb);
  r:=scc.vehicle_handoff_confirm(d,ds,v,p,j,dat);
  IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical write % returned %',dat->>'directEvent',r; END IF;
  IF scc.vehicle_handoff_confirm(d,ds,v,p,j,dat)->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'idempotent confirmation'; END IF;
 END LOOP;
 tok:=(scc.vehicle_accountant_invite(o,os,'issue',v,p,NULL,NULL)->>'token')::uuid;
 IF tok IS NULL THEN RAISE EXCEPTION 'accountant link'; END IF;
 r:=scc.vehicle_accountant_invite(a,ars,'request',NULL,NULL,tok,NULL);
 req:=(scc.vehicle_accountant_invite(o,os,'list',v,p,NULL,NULL)#>>'{requests,0,requestId}')::uuid;
 IF req IS NULL OR scc.vehicle_accountant_invite(o,os,'approve',v,p,req,NULL)->>'status' IS DISTINCT FROM 'ready' THEN
  RAISE EXCEPTION 'accountant approval %',r;
 END IF;
 IF scc.vehicle_accountant_invite(o,os,'access-set',v,p,req,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','ENERGY_APPEND'])->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'accountant rights'; END IF;
 IF scc.vehicle_handoff_confirm(d,ds,v,p,gen_random_uuid(),jsonb_build_object('directEvent','FUEL','occurredAt',t,'amount','12','photos','[]'::jsonb))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'direct allowed after accounting assigned'; END IF;
 r:=scc.vehicle_handoff_photo_action(d,ds,v,p,h,'upload','FUEL',photo,'BILL',decode('ffd8'||repeat('00',14)||'ffd9','hex'));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'temporary photo %',r; END IF;
 dat:=jsonb_build_object('occurredAt',t,'photos',ARRAY[photo],'amount','400','quantity','10');
 IF scc.vehicle_handoff_confirm(d,ds,v,p,h,dat)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver cleared accountant evidence'; END IF;
 IF scc.vehicle_handoff_photo_action(a,ars,v,p,h,'view',NULL,photo,NULL,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'scoped photo review'; END IF;
 IF scc.vehicle_handoff_confirm(a,ars,v,p,h,dat)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'accountant confirmation'; END IF;
 IF scc.vehicle_handoff_photo_action(a,ars,v,p,h,'view',NULL,photo,NULL,NULL)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'photo retained for API'; END IF;
END $test$;
RESET ROLE;
SET CONSTRAINTS ALL IMMEDIATE;
DO $$BEGIN
 IF (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "supersedesId" IS NOT NULL)<>1
 OR (SELECT count(*) FROM scc."VehicleTaxRecord")<>2
 OR (SELECT count(*) FROM scc."VehicleInspectionRecord")<>1
 OR (SELECT count(*) FROM scc."VehicleInsurancePolicy")<>2
 OR (SELECT count(*) FROM scc."FuelRecord")<>2
 OR (SELECT count(*) FROM scc."ChargingRecord")<>1
 OR EXISTS (SELECT 1 FROM scc.vehicle_evidence_blob UNION ALL SELECT 1 FROM scc.vehicle_evidence_photo)
 THEN RAISE EXCEPTION 'canonical record preservation or temporary photo removal'; END IF;
END$$;
ROLLBACK;
SELECT 'M51_FULL_SCHEMA_WRITES_AND_CLEANUP_PASS';
