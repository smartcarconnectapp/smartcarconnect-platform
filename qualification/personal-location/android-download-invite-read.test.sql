\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE scc_app_login NOLOGIN;
CREATE SCHEMA scc;
CREATE SCHEMA scc_auth_private;
GRANT USAGE ON SCHEMA scc TO scc_app_login,anon,authenticated,service_role;
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT $1='00000000-0000-4000-8000-000000000001' AND $2='00000000-0000-4000-8000-000000000002'
$$;
CREATE FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE n timestamptz:=now();
BEGIN
 IF $3 IS DISTINCT FROM 'list' OR $4 IS NOT NULL OR $5 IS NOT NULL OR $6 IS NOT NULL OR $7 IS NOT NULL OR $8 IS NOT NULL OR $9 IS NOT NULL OR $10 IS NOT NULL THEN
   RAISE EXCEPTION 'attempted mutation / unexpected argument';
 END IF;
 RETURN jsonb_build_object('status','ready','invitations',jsonb_build_array(
   jsonb_build_object('invitationId','00000000-0000-4000-8000-000000000003','vehicleId','00000000-0000-4000-8000-000000000004','periodId','00000000-0000-4000-8000-000000000005','vehicle','Test car','direction','incoming','accepted',true,'startsAt',n-interval '1 hour','endsAt',n+interval '1 hour','extra','private'),
   jsonb_build_object('direction','incoming','accepted',false,'startsAt',n-interval '1 hour','endsAt',n+interval '1 hour'),
   jsonb_build_object('direction','outgoing','accepted',true,'startsAt',n-interval '1 hour','endsAt',n+interval '1 hour'),
   jsonb_build_object('direction','incoming','accepted',true,'startsAt',n-interval '2 hour','endsAt',n-interval '1 hour'),
   jsonb_build_object('direction','incoming','accepted',true,'startsAt',n+interval '1 hour','endsAt',n+interval '2 hour')
 ));
END
$$;
REVOKE ALL ON FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid) FROM PUBLIC;
\ir ../../prisma/migrations/20261220_m47_android_download_invite_read/migration.sql
SET ROLE scc_app_login;
DO $$
DECLARE r jsonb; subject uuid:='00000000-0000-4000-8000-000000000001'; sid uuid:='00000000-0000-4000-8000-000000000002';
BEGIN
 r:=scc.android_download_invited_vehicles(subject,sid);
 IF r IS NULL OR jsonb_array_length(r)<>1 OR r#>>'{0,invitationId}' IS DISTINCT FROM '00000000-0000-4000-8000-000000000003'
  OR (r->0) ? 'extra' THEN RAISE EXCEPTION 'unexpected invitation projection'; END IF;
 IF scc.android_download_invited_vehicles(subject,'00000000-0000-4000-8000-000000000009') IS NOT NULL THEN RAISE EXCEPTION 'session was not checked'; END IF;
 IF has_function_privilege(current_user,'scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)','EXECUTE')
  OR has_function_privilege('anon','scc.android_download_invited_vehicles(uuid,uuid)','EXECUTE')
  OR has_function_privilege('authenticated','scc.android_download_invited_vehicles(uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected grant'; END IF;
END
$$;
RESET ROLE;
SELECT 'M47_SCOPED_INVITATION_READ_PASS' AS result;
