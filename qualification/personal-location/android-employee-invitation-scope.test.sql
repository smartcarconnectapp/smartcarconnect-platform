\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE scc_app_login NOLOGIN;
CREATE SCHEMA scc;
CREATE SCHEMA scc_auth_private;
GRANT USAGE ON SCHEMA scc TO scc_app_login;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid,status text);
CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY);
CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid PRIMARY KEY);
CREATE TABLE scc."Garage"(id uuid PRIMARY KEY);
CREATE TABLE scc.b09_personal_drive_invitation(id uuid PRIMARY KEY,owner_id uuid,invitee_id uuid,vehicle_id uuid,period_id uuid,garage_id uuid);
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT $1 IN (md5('owner')::uuid,md5('employee')::uuid,md5('stranger')::uuid) AND $2=md5('live')::uuid
$$;
CREATE FUNCTION scc.b09_vehicle_drive_admission(uuid,uuid,uuid) RETURNS TABLE(period_id uuid,access_basis text) LANGUAGE sql AS $$
 SELECT md5('period')::uuid,'VEHICLE_OWNER'::text WHERE $1=md5('owner')::uuid AND $2=md5('tritron')::uuid AND $3=md5('garage')::uuid
$$;
CREATE FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)
 RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
 IF $3='list' THEN RETURN jsonb_build_object('status','ready','invitations',(SELECT coalesce(jsonb_agg(
   jsonb_build_object('invitationId',i.id,'vehicleId',i.vehicle_id,'periodId',i.period_id,'endsAt',now()+interval '1 day')),
   '[]'::jsonb) FROM scc.b09_personal_drive_invitation i WHERE $1 IN (i.owner_id,i.invitee_id)));
 END IF;
 RETURN jsonb_build_object('status','ready','invitationId',$4);
END $$;
REVOKE ALL ON FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid) FROM PUBLIC;
\ir ../../prisma/migrations/20261220_m48_tritron_employee_invitation_scope/migration.sql
INSERT INTO scc."AppUser" SELECT md5(a)::uuid,md5(a)::uuid,'ACTIVE' FROM unnest(ARRAY['owner','employee','stranger']) AS a;
INSERT INTO scc."Vehicle" VALUES(md5('tritron')::uuid);
INSERT INTO scc."VehicleOwnershipPeriod" VALUES(md5('period')::uuid);
INSERT INTO scc."Garage" VALUES(md5('garage')::uuid);
INSERT INTO scc.b09_personal_drive_invitation VALUES
 (md5('test-invite')::uuid,md5('owner')::uuid,md5('employee')::uuid,md5('tritron')::uuid,md5('period')::uuid,md5('garage')::uuid),
 (md5('other-invite')::uuid,md5('owner')::uuid,md5('employee')::uuid,md5('other')::uuid,md5('period')::uuid,md5('garage')::uuid);
SET ROLE scc_app_login;
DO $$ BEGIN
 IF scc.android_employee_invitation_action(md5('owner')::uuid,md5('live')::uuid,'list',NULL,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'empty scope is not closed'; END IF;
END $$;
RESET ROLE;
INSERT INTO scc.android_employee_invitation_scope(owner_user_id,vehicle_id,period_id,garage_id)
 VALUES(md5('owner')::uuid,md5('tritron')::uuid,md5('period')::uuid,md5('garage')::uuid);
SET ROLE scc_app_login;
DO $$
DECLARE owner_id uuid:=md5('owner')::uuid; employee uuid:=md5('employee')::uuid; other uuid:=md5('stranger')::uuid;
 sid uuid:=md5('live')::uuid; car uuid:=md5('tritron')::uuid; garage uuid:=md5('garage')::uuid; period uuid:=md5('period')::uuid; invite uuid:=md5('test-invite')::uuid;
 r jsonb;
BEGIN
 r:=scc.android_employee_invitation_action(owner_id,sid,'list',NULL,NULL,NULL,NULL,NULL,NULL);
 IF r#>>'{issuerScope,vehicleId}' IS DISTINCT FROM car::text OR jsonb_array_length(r->'invitations')<>1 THEN RAISE EXCEPTION 'wrong owner list'; END IF;
 r:=scc.android_employee_invitation_action(employee,sid,'list',NULL,NULL,NULL,NULL,NULL,NULL);
 IF r->'issuerScope' IS DISTINCT FROM 'null'::jsonb OR jsonb_array_length(r->'invitations')<>1 THEN RAISE EXCEPTION 'wrong employee list'; END IF;
 r:=scc.android_employee_invitation_action(other,sid,'list',NULL,NULL,NULL,NULL,NULL,NULL);
 IF jsonb_array_length(r->'invitations')<>0 THEN RAISE EXCEPTION 'stranger can see invitation'; END IF;
 IF scc.android_employee_invitation_action(owner_id,sid,'issue',invite,car,garage,employee,now()+interval '1 day',period)->>'status' IS DISTINCT FROM 'ready'
 OR scc.android_employee_invitation_action(owner_id,sid,'issue',invite,md5('other')::uuid,garage,employee,now()+interval '1 day',period)->>'status' IS DISTINCT FROM 'denied'
 OR scc.android_employee_invitation_action(employee,sid,'issue',invite,car,garage,other,now()+interval '1 day',period)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'issue is not scoped'; END IF;
 IF scc.android_employee_invitation_action(employee,sid,'accept',invite,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
 OR scc.android_employee_invitation_action(employee,sid,'accept',md5('other-invite')::uuid,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.android_employee_invitation_action(other,sid,'accept',invite,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.android_employee_invitation_action(owner_id,sid,'revoke',invite,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
 OR scc.android_employee_invitation_action(other,sid,'revoke',invite,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'accept or revoke is not scoped'; END IF;
 IF has_table_privilege(current_user,'scc.android_employee_invitation_scope','UPDATE')
 OR has_function_privilege(current_user,'scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)','EXECUTE')
 OR has_function_privilege('anon','scc.android_employee_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected ACL'; END IF;
END $$;
RESET ROLE;
SELECT 'M48_TRITRON_SCOPE_PASS' AS result;
