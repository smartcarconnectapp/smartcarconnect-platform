\set ON_ERROR_STOP on
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE ROLE scc_app_login;
CREATE SCHEMA scc;
CREATE SCHEMA scc_auth_private;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid UNIQUE,status text);
ALTER TABLE scc."AppUser" ADD COLUMN "displayName" text;
CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,"garageId" uuid,status text);
ALTER TABLE scc."Vehicle" ADD COLUMN nickname text, ADD COLUMN "enteredMake" text, ADD COLUMN "enteredModel" text, ADD COLUMN "makeId" uuid, ADD COLUMN "modelId" uuid;
CREATE TABLE scc."VehicleMake"(id uuid PRIMARY KEY,name text);
CREATE TABLE scc."VehicleModel"(id uuid PRIMARY KEY,name text);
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

CREATE TYPE scc."VehicleComplianceType" AS ENUM('ROAD_TAX','INSPECTION','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE');
ALTER TABLE scc."VehicleDocumentExpiry" ALTER COLUMN type TYPE scc."VehicleComplianceType" USING type::scc."VehicleComplianceType", ALTER COLUMN status SET DEFAULT 'ACTIVE';
ALTER TABLE scc."VehicleDocumentExpiry" ADD COLUMN "expiresOn" date, ADD COLUMN "effectiveFrom" date, ADD COLUMN "supersedesId" uuid UNIQUE,
 ADD COLUMN note text, ADD COLUMN "requestDigest" text, ADD COLUMN "odometerRecordId" uuid, ADD COLUMN "updatedAt" timestamptz;
CREATE TABLE scc."VehicleTaxRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"expiryId" uuid UNIQUE,"paidOn" date,"updatedAt" timestamptz);
CREATE TABLE scc."VehicleInspectionRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"expiryId" uuid UNIQUE,"inspectedOn" date,"updatedAt" timestamptz);
CREATE TABLE scc."VehicleInsurancePolicy"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"expiryId" uuid UNIQUE,type scc."VehicleComplianceType","updatedAt" timestamptz);
CREATE TYPE scc."ExpenseKind" AS ENUM('GENERAL','FUEL','CHARGING','SERVICE','COMPLIANCE');
CREATE TYPE scc."ObservationSource" AS ENUM('MANUAL','CALCULATED');
ALTER TABLE scc."OdometerRecord" ADD COLUMN "occurredAt" timestamptz, ADD COLUMN "valueKm" integer, ADD COLUMN source scc."ObservationSource" DEFAULT 'MANUAL',
 ADD COLUMN "verificationStatus" text DEFAULT 'UNVERIFIED', ADD COLUMN "idempotencyKey" text, ADD COLUMN "updatedAt" timestamptz;
ALTER TABLE scc."ServiceRecord" ADD COLUMN "performedAt" timestamptz, ADD COLUMN "workType" text,
 ADD COLUMN "odometerRecordId" uuid, ADD COLUMN summary text, ADD COLUMN "idempotencyKey" text, ADD COLUMN "updatedAt" timestamptz;
ALTER TABLE scc."ServiceRecord" ALTER COLUMN status SET DEFAULT 'ACTIVE';
ALTER TABLE scc."Expense" ALTER COLUMN kind TYPE scc."ExpenseKind" USING kind::scc."ExpenseKind", ALTER COLUMN status SET DEFAULT 'ACTIVE';
ALTER TABLE scc."Expense" ADD COLUMN "occurredAt" timestamptz, ADD COLUMN "categoryId" uuid, ADD COLUMN amount numeric, ADD COLUMN currency text,
 ADD COLUMN note text, ADD COLUMN "odometerRecordId" uuid, ADD COLUMN "idempotencyKey" text, ADD COLUMN "updatedAt" timestamptz;
CREATE TABLE scc."ExpenseCategory"(id uuid PRIMARY KEY,code text UNIQUE,status text);
CREATE TABLE scc."FuelRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"expenseId" uuid UNIQUE,"odometerRecordId" uuid,litres numeric,"quantitySource" scc."ObservationSource","updatedAt" timestamptz);
CREATE TABLE scc."ChargingRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"expenseId" uuid UNIQUE,"odometerRecordId" uuid,"kWh" numeric,"quantitySource" scc."ObservationSource","updatedAt" timestamptz);
CREATE FUNCTION scc.fixture_expense_detail() RETURNS trigger LANGUAGE plpgsql AS $test$
BEGIN
 IF (NEW.kind='FUEL' AND NOT EXISTS(SELECT 1 FROM scc."FuelRecord" WHERE "expenseId"=NEW.id))
  OR (NEW.kind='CHARGING' AND NOT EXISTS(SELECT 1 FROM scc."ChargingRecord" WHERE "expenseId"=NEW.id))
 THEN RAISE EXCEPTION 'canonical detail required'; END IF;
 RETURN NEW;
END $test$;
CREATE CONSTRAINT TRIGGER expense_detail_required AFTER INSERT OR UPDATE ON scc."Expense" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scc.fixture_expense_detail();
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

DO $account$
DECLARE v uuid:=md5('car-b')::uuid; p uuid:=md5('p-car-b')::uuid; wrong uuid:=md5('p-car-a')::uuid;
 o uuid:=md5('owner')::uuid; a uuid:=md5('outsider')::uuid; d uuid:=md5('driver')::uuid; sess uuid:=md5('session')::uuid;
 token uuid; old_token uuid; req uuid; missing uuid:=md5('missing-session')::uuid; before_count int;
BEGIN
 IF has_table_privilege('authenticated','scc.vehicle_accountant_link','SELECT')
 OR has_function_privilege('authenticated','scc.vehicle_accountant_invite(uuid,uuid,text,uuid,uuid,uuid,text[])','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.vehicle_accountant_invite(uuid,uuid,text,uuid,uuid,uuid,text[])','EXECUTE')
 THEN RAISE EXCEPTION 'accountant ACL'; END IF;
 SELECT count(*) INTO before_count FROM scc.b09_personal_drive_invitation;
 IF scc.vehicle_accountant_invite(a,sess,'issue',v,p,NULL,NULL)->>'status'<>'denied'
 OR scc.vehicle_accountant_invite(o,missing,'issue',v,p,NULL,NULL)->>'status'<>'denied'
 OR scc.vehicle_accountant_invite(o,sess,'issue',v,wrong,NULL,NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'unauthorized issue'; END IF;
 old_token:=(scc.vehicle_accountant_invite(o,sess,'issue',v,p,NULL,NULL)->>'token')::uuid;
 token:=(scc.vehicle_accountant_invite(o,sess,'issue',v,p,NULL,NULL)->>'token')::uuid;
 IF token IS NULL OR old_token IS NULL OR token=old_token OR scc.vehicle_accountant_invite(a,sess,'request',NULL,NULL,old_token,NULL)->>'status'<>'denied'
 OR scc.vehicle_accountant_invite(o,sess,'request',NULL,NULL,token,NULL)->>'status'<>'denied'
 OR scc.vehicle_accountant_invite(a,sess,'preview',NULL,NULL,token,NULL)->>'state'<>'new'
 THEN RAISE EXCEPTION 'link rotation or preview'; END IF;
 IF scc.vehicle_accountant_invite(a,sess,'request',NULL,NULL,token,NULL)->>'state'<>'pending'
 OR scc.vehicle_accountant_invite(a,sess,'request',NULL,NULL,token,NULL)->>'state'<>'pending'
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(a,sess,v,p,'CAPTURE_REVIEW')) THEN RAISE EXCEPTION 'request auto-grant or retry'; END IF;
 SELECT (x->>'requestId')::uuid INTO req FROM jsonb_array_elements(scc.vehicle_accountant_invite(o,sess,'list',v,p,NULL,NULL)->'requests') x;
 IF req IS NULL OR scc.vehicle_accountant_invite(d,sess,'approve',v,p,req,NULL)->>'status'<>'denied'
 OR scc.vehicle_accountant_invite(o,sess,'approve',v,wrong,req,NULL)->>'status'<>'denied'
 OR scc.vehicle_accountant_invite(o,sess,'approve',v,p,req,NULL)->>'status'<>'ready'
 OR scc.vehicle_accountant_invite(o,sess,'approve',v,p,req,NULL)->>'status'<>'ready' THEN RAISE EXCEPTION 'owner-approved exact vehicle only'; END IF;
 IF scc.vehicle_accountant_invite(a,sess,'preview',NULL,NULL,token,NULL)->>'state'<>'approved'
 OR scc.vehicle_accountant_invite(d,sess,'request',NULL,NULL,token,NULL)->>'status'<>'denied'
 OR NOT scc.vehicle_handoff_has_accountant(v,p)
 OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(a,sess,v,p,'CAPTURE_REVIEW'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(a,sess,v,p,'EXPENSE_APPEND'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(a,sess,v,p,'DRIVE'))
 OR before_count<>(SELECT count(*) FROM scc.b09_personal_drive_invitation)
 THEN RAISE EXCEPTION 'accountant role boundary'; END IF;
 IF scc.vehicle_accountant_invite(o,sess,'access-set',v,p,req,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','DRIVE'])->>'status'<>'invalid'
 OR scc.vehicle_accountant_invite(o,sess,'access-set',v,p,req,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_APPEND'])->>'status'<>'ready'
 OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(a,sess,v,p,'EXPENSE_APPEND')) THEN RAISE EXCEPTION 'owner makes recording explicit'; END IF;
 IF scc.vehicle_accountant_invite(o,sess,'revoke',v,p,req,NULL)->>'status'<>'ready'
 OR scc.vehicle_accountant_invite(a,sess,'preview',NULL,NULL,token,NULL)->>'status'<>'denied'
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(a,sess,v,p,'CAPTURE_REVIEW'))
 OR before_count<>(SELECT count(*) FROM scc.b09_personal_drive_invitation) THEN RAISE EXCEPTION 'revoke independent role'; END IF;
 token:=(scc.vehicle_accountant_invite(o,sess,'issue',v,p,NULL,NULL)->>'token')::uuid;
 UPDATE scc.vehicle_accountant_link SET created_at=clock_timestamp()-interval '25 hours',expires_at=clock_timestamp()-interval '2 hours' WHERE token_hash=sha256(convert_to(token::text,'UTF8'));
 IF scc.vehicle_accountant_invite(a,sess,'request',NULL,NULL,token,NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'expired link'; END IF;
END $account$;
SELECT 'M51_ACCOUNTANT_ONLY_INVITATION_PASS';


-- Run before the queue test closes car B's ownership.
DO $photos$
DECLARE v uuid:=md5('car-b')::uuid; p uuid:=md5('p-car-b')::uuid; g uuid:=md5('garage')::uuid;
 a uuid:=md5('outsider')::uuid; d uuid:=md5('driver')::uuid; k uuid:=md5('accounting')::uuid; o uuid:=md5('owner')::uuid;
 sess uuid:=md5('session')::uuid; j uuid:=md5('photos-job')::uuid; nojob uuid:=md5('photos-newjob')::uuid;
 pic uuid:=md5('photo-odo')::uuid; bill uuid:=md5('photo-bill')::uuid; second uuid:=md5('photo-bill-2')::uuid;
 img bytea:=decode('ffd8'||repeat('01',20)||'ffd9','hex'); img2 bytea:=decode('ffd8'||repeat('02',20)||'ffd9','hex');
 q jsonb;
BEGIN
 IF has_table_privilege('scc_app_login','scc.vehicle_evidence_blob','SELECT')
 OR has_function_privilege('authenticated','scc.vehicle_handoff_photo_action(uuid,uuid,uuid,uuid,uuid,text,text,uuid,text,bytea)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.vehicle_handoff_photo_action(uuid,uuid,uuid,uuid,uuid,text,text,uuid,text,bytea)','EXECUTE')
 THEN RAISE EXCEPTION 'photo ACL'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=v AND member_id=d AND revoked_at IS NULL;
 INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,capabilities)
 VALUES(v,p,g,d,o,now()-interval '1 hour',ARRAY['CAPTURE_SUBMIT']),
       (v,p,g,a,o,now()-interval '1 hour',ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']);
 IF scc.vehicle_handoff_photo_action(a,sess,v,p,j,'upload','TAX',pic,'ODOMETER',img)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_handoff_photo_action(d,sess,v,p,j,'upload','TAX',pic,'ODOMETER',decode(repeat('01',25),'hex'))->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'photo auth or invalid upload'; END IF;
 IF scc.vehicle_handoff_photo_action(d,sess,v,p,j,'upload','TAX',pic,'ODOMETER',img)->>'status' IS DISTINCT FROM 'ready'
 OR scc.vehicle_handoff_photo_action(d,sess,v,p,j,'upload','TAX',pic,'ODOMETER',img)->>'status' IS DISTINCT FROM 'ready'
 OR scc.vehicle_handoff_photo_action(d,sess,v,p,j,'upload','TAX',bill,'ODOMETER',img2)->>'status' IS DISTINCT FROM 'conflict'
 OR scc.vehicle_handoff_photo_action(d,sess,v,p,j,'upload','TAX',bill,'BILL',img2)->>'status' IS DISTINCT FROM 'ready'
 OR scc.vehicle_handoff_photo_action(d,sess,v,p,j,'upload','TAX',second,'BILL',decode('ffd8'||repeat('03',20)||'ffd9','hex'))->>'status' IS DISTINCT FROM 'ready'
 OR scc.vehicle_handoff_photo_action(d,sess,v,p,nojob,'upload','INSURANCE',pic,'ODOMETER',img)->>'status' IS DISTINCT FROM 'conflict'
 OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff WHERE id=nojob)
 THEN RAISE EXCEPTION 'image retry, one odometer, many bills, or atomic rollback'; END IF;
 q:=scc.vehicle_handoff_photo_action(a,sess,v,p,j,'list',NULL,NULL,NULL,NULL);
 IF jsonb_array_length(q->'photos') IS DISTINCT FROM 3 OR q::text ~ 'vehicle-handoff/|checksum' THEN RAISE EXCEPTION 'photo metadata'; END IF;
 IF scc.vehicle_handoff_photo_action(k,sess,v,p,j,'view',NULL,pic,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_handoff_photo_action(a,sess,v,p,nojob,'view',NULL,pic,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_handoff_photo_action(a,sess,v,p,j,'view',NULL,pic,NULL,NULL)->>'image' IS DISTINCT FROM encode(img,'base64')
 THEN RAISE EXCEPTION 'photo read scope'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=v AND member_id IN(a,d) AND revoked_at IS NULL;
 IF scc.vehicle_handoff_photo_action(a,sess,v,p,j,'view',NULL,pic,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'photo revocation'; END IF;
 DELETE FROM scc.vehicle_evidence_blob WHERE photo_id IN(pic,bill,second);
 DELETE FROM scc.vehicle_evidence_photo WHERE job_id=j;
 DELETE FROM scc.vehicle_evidence_handoff WHERE id=j;
END $photos$;
SELECT 'M51_PRIVATE_PHOTO_TRANSPORT_PASS';

DO $confirm_test$
DECLARE v uuid:=md5('car-b')::uuid; p uuid:=md5('p-car-b')::uuid; g uuid:=md5('garage')::uuid;
 a uuid:=md5('outsider')::uuid; d uuid:=md5('driver')::uuid; o uuid:=md5('owner')::uuid; s uuid:=md5('session')::uuid;
 j uuid:=md5('confirm-tires')::uuid; oil uuid:=md5('confirm-oil')::uuid; fuel uuid:=md5('confirm-fuel')::uuid; direct uuid:=md5('confirm-direct')::uuid;
 pic uuid:=md5('confirm-photo')::uuid; receipt uuid:=md5('confirm-receipt')::uuid; fuelpic uuid:=md5('confirm-fuel-photo')::uuid;
 recent uuid:=md5('confirm-recent')::uuid;
 tax1 uuid:=md5('confirm-tax')::uuid; tax2 uuid:=md5('confirm-tax-renew')::uuid; ins uuid:=md5('confirm-insurance')::uuid;
 taxpic1 uuid:=md5('confirm-tax-photo')::uuid; taxpic2 uuid:=md5('confirm-tax-renew-photo')::uuid; inspic uuid:=md5('confirm-ins-photo')::uuid;
 img bytea:=decode('ffd8'||repeat('01',20)||'ffd9','hex'); img2 bytea:=decode('ffd8'||repeat('02',20)||'ffd9','hex');
 moment text:=to_char((clock_timestamp()-interval '3 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"');
 data jsonb; result jsonb;
BEGIN
 IF has_function_privilege('authenticated','scc.vehicle_handoff_confirm(uuid,uuid,uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'confirm ACL'; END IF;
 INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,capabilities)
 VALUES(v,p,g,d,o,now()-interval '1 hour',ARRAY['DRIVE','CAPTURE_SUBMIT','SERVICE_APPEND','ODOMETER_APPEND','DOCUMENT_APPEND']),
       (v,p,g,a,o,now()-interval '1 hour',ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','SERVICE_APPEND','ODOMETER_APPEND','ENERGY_APPEND','DOCUMENT_APPEND']);
 INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","recordedById","occurredAt","valueKm") VALUES(recent,v,p,o,now()-interval '1 hour',6000);
 INSERT INTO scc."ExpenseCategory" VALUES(gen_random_uuid(),'FUEL','ACTIVE');
 IF scc.vehicle_handoff_photo_action(d,s,v,p,j,'upload','TIRES',pic,'ODOMETER',img)->>'status' IS DISTINCT FROM 'ready'
  OR scc.vehicle_handoff_photo_action(d,s,v,p,j,'upload','TIRES',receipt,'BILL',img2)->>'status' IS DISTINCT FROM 'ready'
  OR scc.vehicle_handoff_photo_action(d,s,v,p,fuel,'upload','FUEL',fuelpic,'BILL',img)->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'confirm fixture upload'; END IF;
 data:=jsonb_build_object('occurredAt',moment,'odometerKm','5900','photos',jsonb_build_array(pic,receipt));
 IF scc.vehicle_handoff_confirm(d,s,v,p,j,data)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_handoff_confirm(a,s,v,p,j,data||jsonb_build_object('photos',jsonb_build_array(pic)))->>'status' IS DISTINCT FROM 'conflict'
 OR scc.vehicle_handoff_confirm(a,s,v,p,j,data||'{"odometerKm":"6100"}')->>'status' IS DISTINCT FROM 'odometer_conflict'
 OR EXISTS(SELECT 1 FROM scc."ServiceRecord" WHERE id=j)
 OR (SELECT count(*) FROM scc.vehicle_evidence_blob WHERE photo_id IN(pic,receipt))<>2 THEN RAISE EXCEPTION 'denied, newer odometer or stale evidence must preserve photos'; END IF;
 result:=scc.vehicle_handoff_confirm(a,s,v,p,j,data);
 IF result->>'replayed' IS DISTINCT FROM 'false'
 OR scc.vehicle_handoff_confirm(a,s,v,p,j,data||jsonb_build_object('photos',jsonb_build_array(receipt,pic)))->>'replayed' IS DISTINCT FROM 'true'
 OR scc.vehicle_handoff_confirm(a,s,v,p,j,data||'{"odometerKm":"5800"}')->>'status' IS DISTINCT FROM 'conflict'
 OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=j)
 OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob WHERE photo_id IN(pic,receipt))
 OR NOT EXISTS(SELECT 1 FROM scc."ServiceRecord" WHERE id=j AND "odometerRecordId"=j AND "recordedById"=a AND "workType"='เปลี่ยนยาง')
 OR (SELECT id FROM scc."OdometerRecord" WHERE "vehicleId"=v ORDER BY "occurredAt" DESC NULLS LAST LIMIT 1) IS DISTINCT FROM recent
 THEN RAISE EXCEPTION 'exact canonical write, replay, image cleanup, or odometer chronology %',result; END IF;
 result:=scc.vehicle_handoff_confirm(a,s,v,p,fuel,jsonb_build_object('occurredAt',moment,'amount','900','quantity','30','photos',jsonb_build_array(fuelpic)));
 IF result->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT 1 FROM scc."FuelRecord" WHERE "expenseId"=fuel AND litres=30)
 OR NOT EXISTS(SELECT 1 FROM scc."Expense" WHERE id=fuel AND amount=900 AND kind='FUEL')
 THEN RAISE EXCEPTION 'canonical energy and expense %',result; END IF;

 -- Accountant must record the actual type. Renewal preserves the older history entry and does not accept a stale date.
 IF cardinality(scc.vehicle_handoff_direct_types(d,s,v,p,d))<>0 THEN RAISE EXCEPTION 'direct hidden with accountant'; END IF;
 IF scc.vehicle_handoff_photo_action(d,s,v,p,tax1,'upload','TAX',taxpic1,'BILL',img)->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'tax upload'; END IF;
 data:=jsonb_build_object('occurredAt',moment,'photos',jsonb_build_array(taxpic1),'documentType','ROAD_TAX',
  'effectiveFrom',((now() AT TIME ZONE 'Asia/Bangkok')::date)::text,'expiresOn',(((now() AT TIME ZONE 'Asia/Bangkok')::date)+300)::text,'renewCurrent','yes');
 result:=scc.vehicle_handoff_confirm(a,s,v,p,tax1,data);
 IF result->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT 1 FROM scc."VehicleTaxRecord" WHERE "expiryId"=tax1)
  OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob WHERE photo_id=taxpic1)
 THEN RAISE EXCEPTION 'tax initial %',result; END IF;
 IF scc.vehicle_handoff_photo_action(d,s,v,p,tax2,'upload','TAX',taxpic2,'BILL',img2)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'tax renewal upload'; END IF;
 data:=data||jsonb_build_object('photos',jsonb_build_array(taxpic2));
 IF scc.vehicle_handoff_confirm(a,s,v,p,tax2,data)->>'status' IS DISTINCT FROM 'document_conflict'
  OR NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob WHERE photo_id=taxpic2)
 THEN RAISE EXCEPTION 'stale tax date must preserve photo'; END IF;
 data:=data||jsonb_build_object('expiresOn',(((now() AT TIME ZONE 'Asia/Bangkok')::date)+600)::text);
 result:=scc.vehicle_handoff_confirm(a,s,v,p,tax2,data);
 IF result->>'status' IS DISTINCT FROM 'ready'
 OR NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" WHERE id=tax2 AND "supersedesId"=tax1 AND "vehicleId"=v AND "periodId"=p)
 THEN RAISE EXCEPTION 'same-period tax renewal %',result; END IF;
 IF scc.vehicle_handoff_photo_action(d,s,v,p,ins,'upload','INSURANCE',inspic,'BILL',img)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'insurance upload'; END IF;
 data:=data||jsonb_build_object('photos',jsonb_build_array(inspic),'documentType','COMPULSORY_INSURANCE');
 result:=scc.vehicle_handoff_confirm(a,s,v,p,ins,data);
 IF result->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT 1 FROM scc."VehicleInsurancePolicy" WHERE "expiryId"=ins AND type='COMPULSORY_INSURANCE')
 THEN RAISE EXCEPTION 'canonical compulsory policy %',result; END IF;
 IF scc.vehicle_handoff_open(d,s,v,p,oil,'TIRES',true) IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'release same event after clearing'; END IF;
 DELETE FROM scc.vehicle_evidence_handoff WHERE id=oil;
 data:=jsonb_build_object('occurredAt',moment,'odometerKm','5900','photos','[]'::jsonb,'directEvent','OIL_CHANGE');
 IF scc.vehicle_handoff_confirm(d,s,v,p,direct,data)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'accountant requires photo review'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=v AND member_id=a AND revoked_at IS NULL;
 IF NOT ('TAX'=ANY(scc.vehicle_handoff_direct_types(d,s,v,p,d))) OR 'FUEL'=ANY(scc.vehicle_handoff_direct_types(d,s,v,p,d))
 THEN RAISE EXCEPTION 'direct discovery only writer capabilities'; END IF;
 result:=scc.vehicle_handoff_confirm(d,s,v,p,direct,data);
 IF result->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff WHERE id=direct AND state='CLEARED')
 THEN RAISE EXCEPTION 'sole driver direct %',result; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=v AND member_id=d AND revoked_at IS NULL;
END $confirm_test$;
SELECT 'M51_CANONICAL_CONFIRM_AND_CLEAR_PASS';
DO $queue$
DECLARE v uuid:=md5('car-b')::uuid; p uuid:=md5('p-car-b')::uuid; g uuid:=md5('garage')::uuid;
 a uuid:=md5('outsider')::uuid; d uuid:=md5('driver')::uuid; k uuid:=md5('accounting')::uuid; o uuid:=md5('owner')::uuid;
 sess uuid:=md5('session')::uuid; job uuid:=md5('queue-job')::uuid; draft uuid:=md5('queue-draft')::uuid;
 q jsonb;
BEGIN
 IF NOT has_function_privilege('scc_app_login','scc.vehicle_handoff_queue(uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','scc.vehicle_handoff_queue(uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','scc.vehicle_handoff_queue(uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'queue ACL'; END IF;
 IF scc.vehicle_handoff_queue(k,job,NULL)->>'status' IS DISTINCT FROM 'denied'
  OR scc.vehicle_handoff_queue(a,sess,NULL)->'vehicles' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'queue actor/session'; END IF;
 UPDATE scc."Vehicle" SET nickname='Fixture car B' WHERE id=v;
 INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,capabilities)
 VALUES(v,p,g,a,o,now()-interval '1 hour',ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']);
 q:=scc.vehicle_handoff_queue(a,sess,NULL);
 IF jsonb_array_length(q->'vehicles')<>1 OR q#>>'{vehicles,0,label}' IS DISTINCT FROM 'Fixture car B'
 OR q#>'{vehicles,0,jobs}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'empty assigned vehicle'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=v AND member_id=d AND revoked_at IS NULL;
 INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,capabilities)
 VALUES(v,p,g,d,o,now()-interval '1 hour',ARRAY['CAPTURE_SUBMIT']);
 INSERT INTO scc.vehicle_evidence_handoff(id,vehicle_id,period_id,garage_id,submitted_by,event_type,requires_accounting)
 VALUES(job,v,p,g,d,'TIRES',true),(draft,v,p,g,o,'FUEL',true);
 INSERT INTO scc.vehicle_evidence_photo(id,job_id,kind,object_key,size_bytes,checksum,received_at)
 SELECT id,job,'ODOMETER','vehicle-handoff/'||job||'/'||id||'.jpg',100,repeat('a',64),now() FROM (SELECT gen_random_uuid() id) x;
 q:=scc.vehicle_handoff_queue(a,sess,NULL);
 IF jsonb_array_length(q#>'{vehicles,0,jobs}')<>1 OR q#>>'{vehicles,0,jobs,0,jobId}' IS DISTINCT FROM job::text
 OR q#>>'{vehicles,0,jobs,0,odometerPhotos}' IS DISTINCT FROM '1'
 OR q::text ~ 'vehicle-handoff/|checksum|submitted_by' THEN RAISE EXCEPTION 'review visibility and minimization'; END IF;
 q:=scc.vehicle_handoff_queue(d,sess,NULL);
 IF jsonb_array_length(q#>'{vehicles,0,jobs}')<>1 OR q#>>'{vehicles,0,jobs,0,jobId}' IS DISTINCT FROM job::text
 OR q#>>'{vehicles,0,canReview}' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'driver views own jobs only'; END IF;
 IF scc.vehicle_handoff_queue(a,sess,v)->'vehicles' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'cursor repeats vehicle'; END IF;
 INSERT INTO scc."ServiceRecord" VALUES(draft,v,p,a,'ACTIVE');
 UPDATE scc.vehicle_evidence_handoff SET state='CONFIRMED_PENDING_DELETE',service_id=draft,recorded_by=a,recorded_at=clock_timestamp() WHERE id=job;
 q:=scc.vehicle_handoff_queue(a,sess,NULL);
 IF q#>>'{vehicles,0,jobs,0,state}' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE'
 OR q#>>'{vehicles,0,jobs,0,odometerPhotos}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'cleanup state hides photo details'; END IF;
 UPDATE scc.vehicle_evidence_handoff SET state='CLEARED',cleared_at=clock_timestamp() WHERE id=job;
 IF scc.vehicle_handoff_queue(a,sess,NULL)#>'{vehicles,0,jobs}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'cleared rows absent'; END IF;

 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE vehicle_id=v AND member_id=a AND revoked_at IS NULL;
 IF scc.vehicle_handoff_queue(a,sess,NULL)->'vehicles' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'queue revoke'; END IF;
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=clock_timestamp() WHERE id=p;
 IF scc.vehicle_handoff_queue(d,sess,NULL)->'vehicles' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'queue period closure'; END IF;
END $queue$;
SELECT 'M51_SCOPED_WORK_QUEUE_PASS';
