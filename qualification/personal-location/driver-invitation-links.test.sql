\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE scc_app_login NOLOGIN;
CREATE SCHEMA scc;
CREATE SCHEMA scc_auth_private;
GRANT USAGE ON SCHEMA scc TO scc_app_login;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid,status text,"displayName" text);
CREATE TABLE scc."Garage"(id uuid PRIMARY KEY);
CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,"garageId" uuid,nickname text,"enteredMake" text,"enteredModel" text);
CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid PRIMARY KEY,"vehicleId" uuid,"garageId" uuid, UNIQUE(id,"vehicleId","garageId"));
CREATE TABLE scc.android_employee_invitation_scope(owner_user_id uuid,vehicle_id uuid,period_id uuid,garage_id uuid);
CREATE TABLE scc.b09_personal_drive_invitation(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid,invitee_id uuid,
 vehicle_id uuid,period_id uuid,garage_id uuid,issued_at timestamptz,starts_at timestamptz,ends_at timestamptz,accepted_at timestamptz,revoked_at timestamptz);
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT $2=md5('live')::uuid
$$;
CREATE FUNCTION scc.b09_vehicle_drive_admission(uuid,uuid,uuid) RETURNS TABLE(period_id uuid,access_basis text) LANGUAGE sql AS $$
 SELECT md5('p-'||label)::uuid,CASE WHEN label='company' THEN 'COMPANY_OWNER' ELSE 'VEHICLE_OWNER' END
 FROM unnest(ARRAY['personal','company','second']) label
 WHERE $1=md5('owner')::uuid AND $2=md5(label)::uuid AND $3=md5('g-'||label)::uuid
$$;
\ir ../../prisma/migrations/20261220_m49_driver_invitation_links/migration.sql
REVOKE ALL ON FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid) FROM PUBLIC;
\ir ../../prisma/migrations/20261220_m47_android_download_invite_read/migration.sql
INSERT INTO scc."AppUser" SELECT md5(x)::uuid,md5(x)::uuid,'ACTIVE',x FROM unnest(ARRAY['owner','staff','outsider']) x;
INSERT INTO scc."Garage" SELECT md5('g-'||x)::uuid FROM unnest(ARRAY['personal','company','second']) x;
INSERT INTO scc."Vehicle" SELECT md5(x)::uuid,md5('g-'||x)::uuid,x,NULL,NULL FROM unnest(ARRAY['personal','company','second']) x;
INSERT INTO scc."VehicleOwnershipPeriod" SELECT md5('p-'||x)::uuid,md5(x)::uuid,md5('g-'||x)::uuid FROM unnest(ARRAY['personal','company','second']) x;
INSERT INTO scc.android_employee_invitation_scope VALUES(md5('owner')::uuid,md5('personal')::uuid,md5('p-personal')::uuid,md5('g-personal')::uuid);
SET ROLE scc_app_login;
DO $$
DECLARE own uuid:=md5('owner')::uuid; staff uuid:=md5('staff')::uuid; outsider uuid:=md5('outsider')::uuid; sid uuid:=md5('live')::uuid;
 car uuid; period uuid; req uuid; k uuid; alt uuid; r jsonb; kind text; pilot boolean;
BEGIN
 IF has_table_privilege(current_user,'scc.driver_invitation_link','SELECT') OR
 has_function_privilege('anon','scc.driver_invitation_link_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'privileges'; END IF;
 IF scc.driver_invitation_link_action(own,sid,'create',md5('second')::uuid,md5('p-second')::uuid,NULL,NULL,1,true)->>'status'<>'denied'
 THEN RAISE EXCEPTION 'pilot escaped'; END IF;
 FOREACH kind IN ARRAY ARRAY['personal','company','second'] LOOP
  car:=md5(kind)::uuid;period:=md5('p-'||kind)::uuid;pilot:=kind='personal';
  IF scc.driver_invitation_link_action(staff,sid,'create',car,period,NULL,NULL,1,pilot)->>'status'<>'denied'
   OR scc.driver_invitation_link_action(own,staff,'create',car,period,NULL,NULL,1,pilot)->>'status'<>'denied'
   OR scc.driver_invitation_link_action(own,sid,'create',car,staff,NULL,NULL,1,pilot)->>'status'<>'denied'
   THEN RAISE EXCEPTION 'wrong scope or session'; END IF;
  k:=(scc.driver_invitation_link_action(own,sid,'create',car,period,NULL,NULL,1,pilot)->>'token')::uuid;
  IF k IS NULL OR scc.driver_invitation_link_action(own,sid,'create',car,period,NULL,NULL,1,pilot)->>'status'<>'conflict'
   THEN RAISE EXCEPTION 'duplicate active link'; END IF;
  IF scc.driver_invitation_link_action(staff,sid,'preview',NULL,NULL,k,NULL,NULL,pilot)->>'state'<>'new'
   OR scc.driver_invitation_link_action(staff,sid,'request',NULL,NULL,k,NULL,NULL,pilot)->>'state'<>'pending'
   OR scc.driver_invitation_link_action(staff,sid,'request',NULL,NULL,k,NULL,NULL,pilot)->>'state'<>'pending'
   OR jsonb_array_length(scc.android_download_invited_vehicles(staff,sid))<>0
   THEN RAISE EXCEPTION 'a click or repeat gave access'; END IF;
  PERFORM scc.driver_invitation_link_action(outsider,sid,'request',NULL,NULL,k,NULL,NULL,pilot);
  r:=scc.driver_invitation_link_action(own,sid,'list',car,period,NULL,NULL,NULL,pilot);
  SELECT (v->>'requestId')::uuid INTO req FROM jsonb_array_elements(r->'requests') v WHERE v->>'name'='staff';
  IF req IS NULL OR jsonb_array_length(r->'requests')<>2 THEN RAISE EXCEPTION 'request list'; END IF;
  IF scc.driver_invitation_link_action(staff,sid,'approve',car,period,NULL,req,NULL,pilot)->>'status'<>'denied'
   OR scc.driver_invitation_link_action(own,sid,'approve',car,period,NULL,req,NULL,pilot)->>'status'<>'ready'
   OR scc.driver_invitation_link_action(own,sid,'approve',car,period,NULL,req,NULL,pilot)->>'status'<>'ready'
   THEN RAISE EXCEPTION 'approval'; END IF;
  IF scc.driver_invitation_link_action(outsider,sid,'preview',NULL,NULL,k,NULL,NULL,pilot)->>'status'<>'denied'
   OR scc.driver_invitation_link_action(staff,sid,'preview',NULL,NULL,k,NULL,NULL,pilot)->>'state'<>'approved'
   OR jsonb_array_length(scc.android_download_invited_vehicles(outsider,sid))<>0
   THEN RAISE EXCEPTION 'approval isolation or download'; END IF;
  IF scc.driver_invitation_link_action(own,sid,'revoke',car,period,NULL,req,NULL,pilot)->>'status'<>'ready'
   OR scc.driver_invitation_link_action(staff,sid,'preview',NULL,NULL,k,NULL,NULL,pilot)->>'status'<>'denied'
   OR jsonb_array_length(scc.android_download_invited_vehicles(staff,sid))<>0
   THEN RAISE EXCEPTION 'revocation'; END IF;
  alt:=(scc.driver_invitation_link_action(own,sid,'create',car,period,NULL,NULL,1,pilot)->>'token')::uuid;
  PERFORM scc.driver_invitation_link_action(own,sid,'close',car,period,NULL,NULL,NULL,pilot);
  IF alt IS NULL OR scc.driver_invitation_link_action(staff,sid,'request',NULL,NULL,alt,NULL,NULL,pilot)->>'status'<>'denied'
   THEN RAISE EXCEPTION 'closure'; END IF;
 END LOOP;
END $$;
RESET ROLE;
-- M47 uses statement_timestamp(): verify downloads in separate statements as at the HTTP boundary.
SET ROLE scc_app_login;
SELECT (scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'create',md5('company')::uuid,md5('p-company')::uuid,NULL,NULL,1,false)->>'token') AS tok \gset
SELECT scc.driver_invitation_link_action(md5('staff')::uuid,md5('live')::uuid,'request',NULL,NULL,:'tok'::uuid,NULL,NULL,false);
SELECT (scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'list',md5('company')::uuid,md5('p-company')::uuid,NULL,NULL,NULL,false)#>>'{requests,0,requestId}') AS req \gset
SELECT scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'approve',md5('company')::uuid,md5('p-company')::uuid,NULL,:'req'::uuid,NULL,false);
DO $$BEGIN
 IF jsonb_array_length(scc.android_download_invited_vehicles(md5('staff')::uuid,md5('live')::uuid)) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'company download not visible after approval'; END IF;
 IF jsonb_array_length(scc.android_download_invited_vehicles(md5('outsider')::uuid,md5('live')::uuid)) IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'outsider download visible'; END IF;
END$$;
SELECT scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'revoke',md5('company')::uuid,md5('p-company')::uuid,NULL,:'req'::uuid,NULL,false);
DO $$BEGIN
 IF jsonb_array_length(scc.android_download_invited_vehicles(md5('staff')::uuid,md5('live')::uuid)) IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'revoked download visible'; END IF;
END$$;
RESET ROLE;
SELECT 'M49_DRIVER_INVITATION_LINKS_PASS';
