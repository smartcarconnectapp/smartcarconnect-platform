-- Additive A01 identity operations. No new business tables or model changes.
-- The separately qualified provider bootstrap must already expose only the boolean session check.
BEGIN;
DO $guard$
BEGIN
 IF to_regprocedure('scc_auth_private.is_live_session(uuid,uuid)') IS NULL
 OR NOT has_function_privilege(current_user,'scc_auth_private.is_live_session(uuid,uuid)','EXECUTE')
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_app_login' AND NOT rolsuper AND NOT rolbypassrls AND NOT rolcreaterole AND NOT rolcreatedb)
 THEN RAISE EXCEPTION 'A01 identity capability unavailable'; END IF;
END $guard$;
-- Intentionally narrow definer operation owned by the existing schema owner. All tables remain
-- private/RLS enabled. No raw table access to app/login/anon/authenticated/service_role.
CREATE FUNCTION scc.identity_admit(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
DECLARE v_id uuid; v_status scc."UserStatus"; v_locale text; v_timezone text;
BEGIN
 IF NOT scc_auth_private.is_live_session(p_subject,p_session) THEN
  RETURN jsonb_build_object('status','denied');
 END IF;
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt")
 VALUES(gen_random_uuid(),p_subject,statement_timestamp())
 ON CONFLICT ("authSubject") DO NOTHING;
 SELECT id,status,locale INTO v_id,v_status,v_locale FROM scc."AppUser" WHERE "authSubject"=p_subject;
 IF NOT FOUND OR v_status<>'ACTIVE' THEN RETURN jsonb_build_object('status','denied'); END IF;
 INSERT INTO scc."UserPreference"(id,"userId","updatedAt")
 VALUES(gen_random_uuid(),v_id,statement_timestamp())
 ON CONFLICT ("userId") DO NOTHING;
 SELECT timezone INTO v_timezone FROM scc."UserPreference" WHERE "userId"=v_id;
 RETURN jsonb_build_object('status','active','accountId',v_id,'locale',v_locale,'timezone',v_timezone);
END $fn$;
-- Idempotent request admission; this does not execute a destructive deletion or data export.
CREATE FUNCTION scc.identity_account_request(p_subject uuid,p_session uuid,p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
DECLARE v_id uuid; v_request uuid;
BEGIN
 IF p_kind NOT IN ('export','delete') OR p_kind IS NULL OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN
  RETURN jsonb_build_object('status','denied');
 END IF;
 -- Serialize duplicate requests per canonical account; never accept a client-supplied account id.
 SELECT id INTO v_id FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind='export' THEN
  SELECT id INTO v_request FROM scc."ExportRequest" WHERE "userId"=v_id AND scope='ACCOUNT' AND state IN ('PENDING','PROCESSING') ORDER BY "requestedAt",id LIMIT 1;
  IF NOT FOUND THEN
   v_request=gen_random_uuid();
   INSERT INTO scc."ExportRequest"(id,"userId",scope,"requestedAt","updatedAt") VALUES(v_request,v_id,'ACCOUNT',statement_timestamp(),statement_timestamp());
  END IF;
 ELSE
  SELECT id INTO v_request FROM scc."DeletionRequest" WHERE "userId"=v_id AND scope='ACCOUNT' AND state IN ('PENDING','PROCESSING') ORDER BY "requestedAt",id LIMIT 1;
  IF NOT FOUND THEN
   v_request=gen_random_uuid();
   INSERT INTO scc."DeletionRequest"(id,"userId",scope,"requestedAt","updatedAt") VALUES(v_request,v_id,'ACCOUNT',statement_timestamp(),statement_timestamp());
  END IF;
 END IF;
 RETURN jsonb_build_object('status','queued','requestId',v_request);
END $fn$;
REVOKE ALL ON FUNCTION scc.identity_admit(uuid,uuid),scc.identity_account_request(uuid,uuid,text) FROM PUBLIC;
DO $acl$
DECLARE r text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
  IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
   EXECUTE format('REVOKE ALL ON FUNCTION scc.identity_admit(uuid,uuid),scc.identity_account_request(uuid,uuid,text) FROM %I',r);
  END IF;
 END LOOP;
END $acl$;
GRANT USAGE ON SCHEMA scc TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.identity_admit(uuid,uuid),scc.identity_account_request(uuid,uuid,text) TO scc_app_login;
COMMIT;
