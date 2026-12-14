-- A19 candidate: own request status and pending withdrawal; not an applied migration.
BEGIN;
CREATE FUNCTION scc.a19_account_request_status(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; exports jsonb; deletions jsonb; more_exports boolean; more_deletions boolean;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'requestedAt',"requestedAt",'completedAt',"completedAt") ORDER BY "requestedAt" DESC,id DESC),'[]'::jsonb)
 INTO exports FROM (SELECT id,state,"requestedAt","completedAt" FROM scc."ExportRequest" WHERE "userId"=u AND scope='ACCOUNT' ORDER BY "requestedAt" DESC,id DESC LIMIT 20) q;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'requestedAt',"requestedAt",'completedAt',"completedAt") ORDER BY "requestedAt" DESC,id DESC),'[]'::jsonb)
 INTO deletions FROM (SELECT id,state,"requestedAt","completedAt" FROM scc."DeletionRequest" WHERE "userId"=u AND scope='ACCOUNT' ORDER BY "requestedAt" DESC,id DESC LIMIT 20) q;
 SELECT EXISTS(SELECT 1 FROM scc."ExportRequest" WHERE "userId"=u AND scope='ACCOUNT' OFFSET 20) INTO more_exports;
 SELECT EXISTS(SELECT 1 FROM scc."DeletionRequest" WHERE "userId"=u AND scope='ACCOUNT' OFFSET 20) INTO more_deletions;
 RETURN jsonb_build_object('status','ready','exports',exports,'deletions',deletions,'moreExports',more_exports,'moreDeletions',more_deletions);
END $fn$;
REVOKE ALL ON FUNCTION scc.a19_account_request_status(uuid,uuid) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a19_account_request_status(uuid,uuid) FROM %I',r);
 END IF;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a19_account_request_status(uuid,uuid) TO scc_app_login;
CREATE FUNCTION scc.a19_account_request_cancel(p_subject uuid,p_session uuid,p_kind text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; st scc."RequestState"; at_now timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('export','delete') OR p_request IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
 -- Same account lock order as M06 request admission; processor must use it too.
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind='export' THEN
  SELECT state INTO st FROM scc."ExportRequest" WHERE id=p_request AND "userId"=u AND scope='ACCOUNT' FOR UPDATE;
 ELSE
  SELECT state INTO st FROM scc."DeletionRequest" WHERE id=p_request AND "userId"=u AND scope='ACCOUNT' FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF st='CANCELLED' THEN RETURN jsonb_build_object('status','cancelled','requestId',p_request); END IF;
 IF st<>'PENDING' THEN RETURN jsonb_build_object('status','conflict'); END IF;
 IF p_kind='export' THEN
  UPDATE scc."ExportRequest" SET state='CANCELLED',"updatedAt"=at_now WHERE id=p_request AND "userId"=u AND state='PENDING';
 ELSE
  UPDATE scc."DeletionRequest" SET state='CANCELLED',"updatedAt"=at_now WHERE id=p_request AND "userId"=u AND state='PENDING';
 END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","requestId","updatedAt")
 VALUES(gen_random_uuid(),u,'ACCOUNT_REQUEST_CANCEL',CASE p_kind WHEN 'export' THEN 'ExportRequest' ELSE 'DeletionRequest' END,p_request::text,at_now,p_request::text,at_now);
 RETURN jsonb_build_object('status','cancelled','requestId',p_request);
END $fn$;
REVOKE ALL ON FUNCTION scc.a19_account_request_cancel(uuid,uuid,text,uuid) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a19_account_request_cancel(uuid,uuid,text,uuid) FROM %I',r);
 END IF;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a19_account_request_cancel(uuid,uuid,text,uuid) TO scc_app_login;
COMMIT;
