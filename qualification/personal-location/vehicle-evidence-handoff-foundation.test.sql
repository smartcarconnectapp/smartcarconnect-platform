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
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT $2=md5('session')::uuid $$;
CREATE FUNCTION scc.driver_invitation_link_owner(uuid,uuid,uuid,uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT $1=md5('owner')::uuid AND EXISTS (SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p ON p."vehicleId"=v.id AND p."garageId"=v."garageId"
 WHERE v.id=$2 AND p.id=$3 AND p."garageId"=$4 AND p."endedAt" IS NULL AND v.status='ACTIVE')
$$;
\ir ../../prisma/migrations/20261220_m51_vehicle_evidence_handoff_foundation/migration.sql
INSERT INTO scc."AppUser" SELECT md5(x)::uuid,md5(x)::uuid,'ACTIVE' FROM unnest(ARRAY['owner','driver','accounting','outsider']) x;
INSERT INTO scc."Vehicle" SELECT md5(x)::uuid,md5('garage')::uuid,'ACTIVE' FROM unnest(ARRAY['car-a','car-b']) x;
INSERT INTO scc."VehicleOwnershipPeriod" SELECT md5('p-'||x)::uuid,md5(x)::uuid,md5('garage')::uuid,now()-interval '1 day',NULL FROM unnest(ARRAY['car-a','car-b']) x;
INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,ends_at,capabilities) VALUES
 (md5('car-a')::uuid,md5('p-car-a')::uuid,md5('garage')::uuid,md5('driver')::uuid,md5('owner')::uuid,now()-interval '1 hour',NULL,ARRAY['CAPTURE_SUBMIT']),
 (md5('car-a')::uuid,md5('p-car-a')::uuid,md5('garage')::uuid,md5('accounting')::uuid,md5('owner')::uuid,now()-interval '1 hour',NULL,ARRAY['CAPTURE_REVIEW','EXPENSE_APPEND','ODOMETER_APPEND','CAPTURE_HISTORY_READ']),
 (md5('car-b')::uuid,md5('p-car-b')::uuid,md5('garage')::uuid,md5('accounting')::uuid,md5('owner')::uuid,now()-interval '1 hour',now()-interval '1 minute',ARRAY['CAPTURE_REVIEW']);
DO $$
DECLARE a uuid:=md5('car-a')::uuid; ap uuid:=md5('p-car-a')::uuid;b uuid:=md5('car-b')::uuid;bp uuid:=md5('p-car-b')::uuid;
 g uuid:=md5('garage')::uuid;d uuid:=md5('driver')::uuid;k uuid:=md5('accounting')::uuid;o uuid:=md5('outsider')::uuid;s uuid:=md5('session')::uuid;
 w uuid:=md5('work')::uuid;y uuid:=md5('second-photo')::uuid;ea uuid:=md5('expense-a')::uuid;eb uuid:=md5('expense-b')::uuid;
BEGIN
 IF has_table_privilege('scc_app_login','scc.vehicle_collaborator_grant','SELECT')
 OR has_table_privilege('authenticated','scc.vehicle_evidence_handoff','SELECT')
 OR has_function_privilege('scc_app_login','scc.vehicle_collaborator_scope(uuid,uuid,uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'private ACL'; END IF;
 IF (SELECT count(*) FROM scc.vehicle_collaborator_scope(d,s,a,ap,'CAPTURE_SUBMIT'))<>1
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'CAPTURE_REVIEW'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'EXPENSE_APPEND'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,s,a,ap,'DRIVE'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,s,a,ap,'GPS'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,s,a,ap,'EXPENSE_READ'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,s,b,bp,'CAPTURE_REVIEW'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,o,a,ap,'CAPTURE_REVIEW'))
 OR EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(o,s,a,ap,'CAPTURE_REVIEW'))
 OR (SELECT count(*) FROM scc.vehicle_collaborator_scope(k,s,a,ap,'EXPENSE_APPEND'))<>1 THEN
  RAISE EXCEPTION 'capability separation'; END IF;

 INSERT INTO scc.vehicle_evidence_handoff(id,vehicle_id,period_id,garage_id,submitted_by,topic,object_key,size_bytes,checksum,state) VALUES
 (w,a,ap,g,d,'expense','vehicle-handoff/'||g||'/'||w||'.jpg',120,repeat('a',64),'PENDING'),
 (y,a,ap,g,d,'expense','vehicle-handoff/'||g||'/'||y||'.jpg',120,repeat('b',64),'PENDING');
 IF EXISTS(SELECT 1 FROM scc."Expense") THEN RAISE EXCEPTION 'pending evidence created expense'; END IF;
 INSERT INTO scc."Expense" VALUES(ea,a,ap,k,'ACTIVE','GENERAL'),(eb,b,bp,k,'ACTIVE','GENERAL');
 IF scc.vehicle_evidence_finish(d,s,a,ap,w,ea)<>'denied'
  OR scc.vehicle_evidence_finish(k,s,a,ap,w,eb)<>'conflict'
  OR scc.vehicle_evidence_finish(k,s,a,ap,w,ea)<>'ready'
  OR scc.vehicle_evidence_finish(k,s,a,ap,w,ea)<>'ready'
  OR scc.vehicle_evidence_finish(k,s,a,ap,y,ea)<>'conflict' THEN
   RAISE EXCEPTION 'workflow scope, persistence or deduplication check failed'; END IF;
 IF (SELECT count(*) FROM scc.vehicle_evidence_handoff WHERE id=w AND state='RECORDED' AND expense_id=ea AND submitted_by=d AND recorded_by=k AND object_key='vehicle-handoff/'||g||'/'||w||'.jpg')<>1 THEN
  RAISE EXCEPTION 'source evidence or actor history lost'; END IF;
 INSERT INTO scc."OdometerRecord" VALUES(md5('odo')::uuid,a,ap,k,NULL,NULL);
 INSERT INTO scc.vehicle_evidence_handoff(id,vehicle_id,period_id,garage_id,submitted_by,topic,object_key,size_bytes,checksum,state)
 VALUES(md5('meter-photo')::uuid,a,ap,g,d,'odometer','vehicle-handoff/'||g||'/'||md5('meter-photo')::uuid||'.jpg',120,repeat('c',64),'PENDING');
 IF scc.vehicle_evidence_finish(k,s,a,ap,md5('meter-photo')::uuid,md5('odo')::uuid)<>'ready' THEN
  RAISE EXCEPTION 'odometer handoff not linked'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=clock_timestamp() WHERE member_id=d AND vehicle_id=a;
 IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(d,s,a,ap,'CAPTURE_SUBMIT')) THEN RAISE EXCEPTION 'revoked driver still has access'; END IF;
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=clock_timestamp() WHERE id=ap;
 IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(k,s,a,ap,'CAPTURE_HISTORY_READ')) THEN RAISE EXCEPTION 'transferred period exposed'; END IF;
END $$;
SELECT 'M51_HANDOFF_FOUNDATION_PASS';
