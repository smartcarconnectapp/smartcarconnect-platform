\set ON_ERROR_STOP on
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE ROLE scc_app_login;
CREATE SCHEMA scc;
CREATE SCHEMA scc_auth_private;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid UNIQUE,status text);
CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,"garageId" uuid,status text);
CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid PRIMARY KEY,"vehicleId" uuid,"garageId" uuid,"startedAt" timestamptz,"endedAt" timestamptz,UNIQUE(id,"vehicleId","garageId"));
CREATE TABLE scc."OdometerRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"recordedById" uuid,"correctionOfId" uuid,"resetReason" text,UNIQUE(id,"vehicleId","periodId"));
CREATE TABLE scc."Expense"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"recordedById" uuid,status text,kind text,UNIQUE(id,"vehicleId","periodId"));
CREATE TABLE scc."ServiceRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"recordedById" uuid,status text,UNIQUE(id,"vehicleId","periodId"));
CREATE TABLE scc."VehicleDocumentExpiry"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"recordedById" uuid,status text,type text,UNIQUE(id,"vehicleId","periodId"));
CREATE TABLE scc.b09_personal_drive_invitation(invitee_id uuid,vehicle_id uuid,period_id uuid,garage_id uuid,accepted_at timestamptz,revoked_at timestamptz,starts_at timestamptz,ends_at timestamptz,owner_id uuid,id uuid PRIMARY KEY DEFAULT gen_random_uuid());
CREATE TABLE scc.driver_invitation_link(id uuid PRIMARY KEY, owner_id uuid, vehicle_id uuid, period_id uuid, garage_id uuid);
CREATE TABLE scc.driver_invitation_link_request(id uuid PRIMARY KEY, link_id uuid, requester_id uuid, invitation_id uuid);
CREATE TABLE scc."FleetDriverAssignment"("userId" uuid,"vehicleId" uuid,"periodId" uuid,"garageId" uuid,"membershipId" uuid,"fleetUseId" uuid,"startedAt" timestamptz,"startsAt" timestamptz,"endsAt" timestamptz,"revokedAt" timestamptz);
CREATE TABLE scc."FleetMembership"(id uuid,"garageId" uuid,"userId" uuid,role text,status text,"revokedAt" timestamptz);
CREATE TABLE scc."FleetOrganization"("garageId" uuid,status text);
CREATE FUNCTION scc.a17_use_current(uuid,uuid,uuid,uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT $2=md5('session')::uuid $$;
CREATE FUNCTION scc.driver_invitation_link_owner(uuid,uuid,uuid,uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT $1=md5('owner')::uuid AND EXISTS (SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p ON p."vehicleId"=v.id AND p."garageId"=v."garageId"
 WHERE v.id=$2 AND p.id=$3 AND p."garageId"=$4 AND p."endedAt" IS NULL AND v.status='ACTIVE')
$$;
CREATE TABLE scc_auth_private.test_storage(object_key text PRIMARY KEY);
CREATE FUNCTION scc_auth_private.vehicle_handoff_object_state(text) RETURNS text LANGUAGE sql AS $$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM scc_auth_private.test_storage s WHERE s.object_key=$1) THEN 'PRESENT' ELSE 'ABSENT' END
$$;
\ir ../../prisma/migrations/20261220_m51_vehicle_evidence_handoff_foundation/migration.sql
INSERT INTO scc."AppUser" SELECT md5(x)::uuid,md5(x)::uuid,'ACTIVE' FROM unnest(ARRAY['owner','driver','accounting','outsider']) x;
INSERT INTO scc."Vehicle" SELECT md5(x)::uuid,md5('garage')::uuid,'ACTIVE' FROM unnest(ARRAY['car-a','car-b']) x;
INSERT INTO scc."VehicleOwnershipPeriod" SELECT md5('p-'||x)::uuid,md5(x)::uuid,md5('garage')::uuid,now()-interval '1 day',NULL FROM unnest(ARRAY['car-a','car-b']) x;
INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,ends_at,capabilities) VALUES
 (md5('car-a')::uuid,md5('p-car-a')::uuid,md5('garage')::uuid,md5('driver')::uuid,md5('owner')::uuid,now()-interval '1 hour',NULL,ARRAY['DRIVE','CAPTURE_SUBMIT','ODOMETER_APPEND','SERVICE_APPEND']),
 (md5('car-a')::uuid,md5('p-car-a')::uuid,md5('garage')::uuid,md5('accounting')::uuid,md5('owner')::uuid,now()-interval '1 hour',NULL,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_APPEND','ENERGY_APPEND','SERVICE_APPEND']),
 (md5('car-b')::uuid,md5('p-car-b')::uuid,md5('garage')::uuid,md5('accounting')::uuid,md5('owner')::uuid,now()-interval '1 hour',now()-interval '1 minute',ARRAY['CAPTURE_REVIEW']);
DO $$
DECLARE a uuid:=md5('car-a')::uuid; ap uuid:=md5('p-car-a')::uuid;b uuid:=md5('car-b')::uuid;bp uuid:=md5('p-car-b')::uuid;
 g uuid:=md5('garage')::uuid;d uuid:=md5('driver')::uuid;k uuid:=md5('accounting')::uuid;o uuid:=md5('outsider')::uuid;
 own uuid:=md5('owner')::uuid;s uuid:=md5('session')::uuid;
 tires uuid:=md5('tires-job')::uuid;fuel uuid:=md5('fuel-job')::uuid;tires2 uuid:=md5('tires-job-new')::uuid; direct uuid:=md5('direct-job')::uuid;
 m uuid:=md5('meter')::uuid;bill1 uuid:=md5('bill1')::uuid;bill2 uuid:=md5('bill2')::uuid;
 record_owner uuid:=md5('driver-service')::uuid;record_account uuid:=md5('accounting-service')::uuid;
 mismatched uuid:=md5('accounting-other-car')::uuid;odo uuid:=md5('odo-direct')::uuid;
BEGIN
 IF has_table_privilege('authenticated','scc.vehicle_evidence_photo','SELECT') OR
 has_function_privilege('scc_app_login','scc.vehicle_handoff_storage_ack(uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'ACL'; END IF;
 IF scc.vehicle_handoff_set_policy(d,s,a,ap,'ACCOUNTING')<>'denied' OR scc.vehicle_handoff_set_policy(own,s,a,ap,'ACCOUNTING')<>'ready' THEN RAISE EXCEPTION 'policy owner'; END IF;
 IF scc.vehicle_handoff_open(d,s,a,ap,direct,'ODOMETER',false)<>'denied'
 OR scc.vehicle_handoff_open(o,s,a,ap,tires,'TIRES',true)<>'denied'
 OR scc.vehicle_handoff_open(d,s,b,bp,tires,'TIRES',true)<>'denied' THEN RAISE EXCEPTION 'scope'; END IF;
 IF scc.vehicle_handoff_open(d,s,a,ap,tires,'TIRES',true)<>'ready'
 OR scc.vehicle_handoff_open(d,s,a,ap,tires2,'TIRES',true)<>'conflict'
 OR scc.vehicle_handoff_open(d,s,a,ap,fuel,'FUEL',true)<>'ready'
 OR scc.vehicle_handoff_open(d,s,a,ap,md5('oil-job')::uuid,'OIL_CHANGE',true)<>'ready'
 OR scc.vehicle_handoff_open(d,s,a,ap,md5('brakes-job')::uuid,'BRAKES',true)<>'ready'
 THEN RAISE EXCEPTION 'typed workload lock: tires must not block fuel, oil or brakes'; END IF;
 IF scc.vehicle_handoff_reserve_photo(d,s,a,ap,tires,m,'ODOMETER',100,repeat('a',64))<>'ready'
 OR scc.vehicle_handoff_reserve_photo(d,s,a,ap,tires,md5('meter2')::uuid,'ODOMETER',100,repeat('b',64))<>'conflict'
 OR scc.vehicle_handoff_reserve_photo(d,s,a,ap,tires,bill1,'BILL',100,repeat('b',64))<>'ready'
 OR scc.vehicle_handoff_reserve_photo(d,s,a,ap,tires,bill2,'BILL',100,repeat('c',64))<>'ready'
 OR scc.vehicle_handoff_reserve_photo(d,s,a,ap,tires,md5('duplicate')::uuid,'BILL',100,repeat('c',64))<>'conflict'
 THEN RAISE EXCEPTION 'photo slots'; END IF;
 INSERT INTO scc."ServiceRecord" VALUES(record_owner,a,ap,d,'ACTIVE'),(record_account,a,ap,k,'ACTIVE'),(mismatched,b,bp,k,'ACTIVE');
 IF scc.vehicle_handoff_finish(d,s,a,ap,tires,record_owner)<>'denied'
 OR scc.vehicle_handoff_finish(k,s,a,ap,tires,record_account)<>'conflict'
 OR scc.vehicle_handoff_storage_ack(tires,m,'deleted')<>'conflict' THEN RAISE EXCEPTION 'early confirmation or deletion'; END IF;
 INSERT INTO scc_auth_private.test_storage SELECT object_key FROM scc.vehicle_evidence_photo WHERE job_id=tires;
 IF scc.vehicle_handoff_storage_ack(tires,m,'received')<>'ready'
  OR scc.vehicle_handoff_storage_ack(tires,bill1,'received')<>'ready'
  OR scc.vehicle_handoff_storage_ack(tires,bill2,'received')<>'ready' THEN RAISE EXCEPTION 'upload acknowledgement'; END IF;
 IF scc.vehicle_handoff_set_policy(own,s,a,ap,'SELF')<>'ready'
 OR scc.vehicle_handoff_finish(d,s,a,ap,tires,record_owner)<>'denied'
 OR scc.vehicle_handoff_finish(k,s,a,ap,tires,mismatched)<>'conflict'
 OR scc.vehicle_handoff_finish(k,s,a,ap,tires,record_account)<>'ready'
 OR scc.vehicle_handoff_finish(k,s,a,ap,tires,record_account)<>'ready' THEN RAISE EXCEPTION 'accounting required and audit'; END IF;
 IF scc.vehicle_handoff_storage_ack(tires,bill1,'deleted')<>'conflict'
 OR scc.vehicle_handoff_open(d,s,a,ap,tires2,'TIRES',true)<>'conflict' THEN RAISE EXCEPTION 'keep lock while bytes present'; END IF;
 DELETE FROM scc_auth_private.test_storage WHERE object_key=(SELECT object_key FROM scc.vehicle_evidence_photo WHERE id=m);
 IF scc.vehicle_handoff_storage_ack(tires,m,'deleted')<>'ready'
 OR scc.vehicle_handoff_open(d,s,a,ap,tires2,'TIRES',true)<>'conflict' THEN RAISE EXCEPTION 'keep lock on partial cleanup'; END IF;
 DELETE FROM scc_auth_private.test_storage;
 IF scc.vehicle_handoff_storage_ack(tires,bill1,'deleted')<>'ready'
 OR scc.vehicle_handoff_storage_ack(tires,bill2,'deleted')<>'ready'
 OR scc.vehicle_handoff_open(d,s,a,ap,tires2,'TIRES',true)<>'ready' THEN RAISE EXCEPTION 'unlock after full cleanup'; END IF;
 IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=tires) OR scc.vehicle_handoff_storage_ack(tires,bill2,'deleted')<>'ready' THEN RAISE EXCEPTION 'photo metadata cleared and retry idempotent'; END IF;
 IF (SELECT count(*) FROM scc."ServiceRecord" WHERE "vehicleId"=a AND "periodId"=ap)<>2
 OR EXISTS(SELECT 1 FROM scc."Expense" WHERE "vehicleId"=a AND "periodId"=ap)
 THEN RAISE EXCEPTION 'cleanup replay must not create canonical records'; END IF;
 IF NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff WHERE id=tires AND service_id=record_account AND recorded_by=k AND state='CLEARED')
 OR NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff WHERE id=fuel AND state='PENDING') THEN RAISE EXCEPTION 'canonical record/audit or unrelated job lost'; END IF;
 IF scc.vehicle_handoff_open(d,s,a,ap,direct,'ODOMETER',false)<>'denied' THEN RAISE EXCEPTION 'linked accountant forbids direct'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=a AND member_id=k;
 IF scc.vehicle_handoff_open(d,s,a,ap,direct,'ODOMETER',false)<>'ready' THEN RAISE EXCEPTION 'sole driver without a photo'; END IF;
 INSERT INTO scc."OdometerRecord" VALUES(odo,a,ap,d,NULL,NULL);
 IF scc.vehicle_handoff_finish(d,s,a,ap,direct,odo)<>'ready' THEN RAISE EXCEPTION 'direct entry not accepted'; END IF;
 IF NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff WHERE id=direct AND state='CLEARED' AND odometer_id=odo) THEN RAISE EXCEPTION 'direct entry retained lock'; END IF;
 INSERT INTO scc.b09_personal_drive_invitation VALUES(o,a,ap,g,now(),NULL,now()-interval '1 hour','infinity'::timestamptz,own,DEFAULT);
 IF scc.vehicle_handoff_open(d,s,a,ap,md5('two drivers')::uuid,'ODOMETER',false)<>'denied' THEN RAISE EXCEPTION 'multiple drivers direct entry';
 END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=a AND member_id=d;
 IF scc.vehicle_handoff_open(d,s,a,ap,md5('revoked')::uuid,'BRAKES',true)<>'denied' THEN RAISE EXCEPTION 'revoke'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=NULL WHERE vehicle_id=a AND member_id=k;
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=clock_timestamp() WHERE id=ap;
 IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,s,a,ap,'CAPTURE_REVIEW')) THEN RAISE EXCEPTION 'ownership transfer'; END IF;
END $$;
SELECT 'M51_TYPED_EVENT_HANDOFF_PASS';

DO $manage$
DECLARE a uuid:=md5('car-b')::uuid; ap uuid:=md5('p-car-b')::uuid; old uuid:=md5('p-car-a')::uuid;
 g uuid:=md5('garage')::uuid;d uuid:=md5('driver')::uuid; own uuid:=md5('owner')::uuid;s uuid:=md5('session')::uuid;
 request uuid:=md5('manage-request')::uuid; link uuid:=md5('manage-link')::uuid; driving uuid:=md5('manage-drive')::uuid;
BEGIN
 INSERT INTO scc.driver_invitation_link VALUES(link,own,a,ap,g);
 INSERT INTO scc.b09_personal_drive_invitation VALUES(d,a,ap,g,now(),NULL,now()-interval '1 hour','infinity'::timestamptz,own,driving);
 INSERT INTO scc.driver_invitation_link_request VALUES(request,link,d,driving);
 IF NOT has_function_privilege('scc_app_login','scc.vehicle_handoff_owner_action(uuid,uuid,uuid,uuid,text,uuid,text[],text)','EXECUTE')
 OR has_function_privilege('authenticated','scc.vehicle_handoff_owner_action(uuid,uuid,uuid,uuid,text,uuid,text[],text)','EXECUTE') THEN RAISE EXCEPTION 'management ACL'; END IF;
 IF scc.vehicle_handoff_owner_action(d,s,a,ap,'member-set',request,ARRAY['CAPTURE_SUBMIT'],NULL)->>'status'<>'denied'
 OR scc.vehicle_handoff_owner_action(own,request,a,ap,'member-set',request,ARRAY['CAPTURE_SUBMIT'],NULL)->>'status'<>'denied'
 OR scc.vehicle_handoff_owner_action(own,s,a,old,'member-set',request,ARRAY['CAPTURE_SUBMIT'],NULL)->>'status'<>'denied'
 OR scc.vehicle_handoff_owner_action(own,s,a,ap,'member-set',request,ARRAY['DRIVE'],NULL)->>'status'<>'invalid'
 OR scc.vehicle_handoff_owner_action(own,s,a,ap,'member-set',request,ARRAY['ACCOUNTING_CONFIRM'],NULL)->>'status'<>'invalid'
 THEN RAISE EXCEPTION 'management scope denied'; END IF;
 IF scc.vehicle_handoff_owner_action(own,s,a,ap,'policy-set',NULL,NULL,'SELF')->>'status'<>'ready'
 OR scc.vehicle_handoff_owner_action(own,s,a,ap,'member-set',request,ARRAY['CAPTURE_SUBMIT'],NULL)->>'status'<>'ready'
 OR scc.vehicle_handoff_owner_action(own,s,a,ap,'member-read',request,NULL,NULL)->'capabilities'<>'["CAPTURE_SUBMIT"]'::jsonb
 OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'CAPTURE_SUBMIT'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'EXPENSE_APPEND')) THEN RAISE EXCEPTION 'exact capability'; END IF;
 IF scc.vehicle_handoff_owner_action(own,s,a,ap,'member-set',request,ARRAY[]::text[],NULL)->>'status'<>'ready'
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'CAPTURE_SUBMIT'))
 OR NOT EXISTS(SELECT 1 FROM scc.b09_personal_drive_invitation WHERE id=driving AND revoked_at IS NULL) THEN RAISE EXCEPTION 'remove without driving change'; END IF;
 IF scc.vehicle_handoff_owner_action(own,s,a,ap,'member-set',request,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM'],NULL)->>'status'<>'ready' THEN RAISE EXCEPTION 'review rights'; END IF;
 UPDATE scc.b09_personal_drive_invitation SET revoked_at=clock_timestamp() WHERE id=driving;
 IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'CAPTURE_REVIEW')) OR scc.vehicle_handoff_has_accountant(a,ap) THEN RAISE EXCEPTION 'source revoke'; END IF;
END $manage$;
SELECT 'M51_OWNER_SCOPED_MANAGEMENT_PASS';
