-- M30B: PA03 owner partner overview and consented support cases.
-- Function-only; canonical tables and prior migrations unchanged.
BEGIN;
CREATE FUNCTION scc.platform_partner_overview(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; op uuid; roster jsonb; more boolean; population bigint; open_members bigint;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}'::jsonb; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'::jsonb; END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=statement_timestamp() FOR SHARE;
 IF NOT FOUND OR scc.a09_operator_role(op) IS DISTINCT FROM 'OWNER' OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}'::jsonb; END IF;
 -- Separate existing registries; never infer that a provider and fleet organization are equivalent.
 WITH entries AS (
  SELECT id,'SERVICE_PROVIDER'::text AS kind,left(name,200) AS name,status::text AS state,"verificationStatus"::text AS verification,NULL::text AS insurance_kind FROM scc."ServiceProvider"
  UNION ALL
  SELECT id,'FLEET_ORGANIZATION',left("displayName",200),status::text,NULL,NULL FROM scc."FleetOrganization"
  UNION ALL
  SELECT id,'INSURANCE_PARTNER',left("displayName",200),status::text,NULL,kind::text FROM scc."InsuranceCommercePartner"
 ), bounded AS (
  SELECT *,row_number() OVER(ORDER BY kind,name,id) AS rn FROM (SELECT * FROM entries ORDER BY kind,name,id LIMIT 201) e
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',kind,'name',name,'state',state,'verification',verification,'insuranceKind',insurance_kind) ORDER BY rn) FILTER(WHERE rn<=200),'[]'::jsonb),count(*)>200 INTO roster,more FROM bounded;
 -- One fixed privacy-safe metric; no free filters, identities, case subject or access-grant detail.
 WITH eligible AS (SELECT id FROM scc."AppUser" WHERE "authSubject" IS NOT NULL AND status='ACTIVE')
 SELECT count(*),count(*) FILTER(WHERE EXISTS(SELECT 1 FROM scc."SupportCase" c WHERE c."requesterId"=eligible.id AND c.state IN ('OPEN','IN_PROGRESS'))) INTO population,open_members FROM eligible;
 RETURN jsonb_build_object('status','ready','asOf',statement_timestamp(),'minimumCohort',5,'partners',roster,'truncated',more,
 'membersWithOpenSupport',CASE WHEN open_members>=5 AND population-open_members>=5 THEN open_members ELSE NULL END);
END $fn$;
REVOKE ALL ON FUNCTION scc.platform_partner_overview(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
DO $acl$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN EXECUTE 'REVOKE ALL ON FUNCTION scc.platform_partner_overview(uuid,uuid) FROM scc_runtime'; END IF; END $acl$;
GRANT EXECUTE ON FUNCTION scc.platform_partner_overview(uuid,uuid) TO scc_app_login;

CREATE FUNCTION scc.platform_support_case(p_subject uuid,p_session uuid,p_admin boolean,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; op uuid; act text; rid uuid; cid uuid; cat text; title text; digest text; prior scc."AuditEvent"%ROWTYPE; case_row scc."SupportCase"%ROWTYPE; items jsonb; more boolean; revoked integer:=0; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF p_admin IS NULL OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_admin THEN
  SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=statement_timestamp() FOR SHARE;
  IF NOT FOUND OR scc.a09_operator_role(op) IS DISTINCT FROM 'OWNER' THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}'; END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN '{"status":"invalid"}'; END IF;
 act:=p_payload->>'action';
 IF act='receipt' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId')) OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* uuid_pattern THEN RETURN '{"status":"invalid"}'; END IF;
  rid:=(p_payload->>'requestId')::uuid;
  PERFORM pg_advisory_xact_lock(hashtextextended('pa03-request:'||rid::text,0));
  -- Only the original actor in the same authority context can reconcile a receipt.
  RETURN jsonb_build_object('status','ready','recorded',EXISTS(SELECT 1 FROM scc."AuditEvent" a WHERE a.id=rid AND a."actorId"=u AND a."platformOperatorId" IS NOT DISTINCT FROM op AND a."entityType"='SupportCase' AND a.action IN ('PA03_SUPPORT_CREATE','PA03_SUPPORT_CLAIM','PA03_SUPPORT_RESOLVE','PA03_SUPPORT_CLOSE','PA03_SUPPORT_RECOVER')));
 END IF;
 IF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
  WITH bounded AS (
   SELECT c.id,c.category,c.subject,c.state,c."createdAt",c."updatedAt",
    CASE WHEN p_admin THEN CASE
     WHEN c.state='OPEN' AND c."assignedOperatorId" IS NULL THEN 'claim'
     WHEN c.state IN ('IN_PROGRESS','RESOLVED') AND c."assignedOperatorId"=op THEN CASE WHEN c.state='IN_PROGRESS' THEN 'resolve' ELSE 'close' END
     WHEN c.state IN ('IN_PROGRESS','RESOLVED') AND scc.a09_operator_role(c."assignedOperatorId") IS DISTINCT FROM 'OWNER' THEN 'recover'
     ELSE NULL END
    ELSE CASE WHEN c.state<>'CLOSED' THEN 'close' ELSE NULL END END AS "nextAction",
    row_number() OVER(ORDER BY (c.state IN ('OPEN','IN_PROGRESS')) DESC,c."createdAt" DESC,c.id) AS rn
   FROM (SELECT * FROM scc."SupportCase" s WHERE (p_admin OR s."requesterId"=u)
    AND EXISTS(SELECT 1 FROM scc."AuditEvent" a WHERE a.id=s.id AND a.action='PA03_SUPPORT_CREATE' AND a."actorId"=s."requesterId" AND a."entityType"='SupportCase' AND a."entityRef"=s.id::text AND a."safeMetadata"->'consent'='true'::jsonb)
    ORDER BY (s.state IN ('OPEN','IN_PROGRESS')) DESC,s."createdAt" DESC,s.id LIMIT 101) c
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'category',category,'subject',subject,'state',state,'createdAt',"createdAt",'updatedAt',"updatedAt",'nextAction',"nextAction") ORDER BY rn) FILTER(WHERE rn<=100),'[]'::jsonb),count(*)>100 INTO items,more FROM bounded;
  RETURN jsonb_build_object('status','ready','items',items,'truncated',more);
 END IF;
 IF (p_admin AND act NOT IN ('claim','resolve','close','recover')) OR (NOT p_admin AND act NOT IN ('create','close')) THEN RETURN '{"status":"invalid"}'; END IF;
 IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* uuid_pattern THEN RETURN '{"status":"invalid"}'; END IF;
 rid:=(p_payload->>'requestId')::uuid;
 IF act='create' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','category','subject','consent'))
   OR p_payload->'consent' IS DISTINCT FROM 'true'::jsonb OR jsonb_typeof(p_payload->'category') IS DISTINCT FROM 'string'
   OR jsonb_typeof(p_payload->'subject') IS DISTINCT FROM 'string' THEN RETURN '{"status":"invalid"}'; END IF;
  cat:=p_payload->>'category'; title:=btrim(p_payload->>'subject');
  IF cat NOT IN ('ACCOUNT','VEHICLE_APP','COMMERCE','PRIVACY','OTHER') OR char_length(title) NOT BETWEEN 3 AND 160 OR title ~ '[[:cntrl:]]' THEN RETURN '{"status":"invalid"}'; END IF;
  cid:=rid;
 ELSE
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','caseId','expectedState'))
   OR jsonb_typeof(p_payload->'caseId') IS DISTINCT FROM 'string' OR (p_payload->>'caseId') !~* uuid_pattern
   OR jsonb_typeof(p_payload->'expectedState') IS DISTINCT FROM 'string' OR p_payload->>'expectedState' NOT IN ('OPEN','IN_PROGRESS','RESOLVED') THEN RETURN '{"status":"invalid"}'; END IF;
  cid:=(p_payload->>'caseId')::uuid;
 END IF;
 -- Serialize retry identities and new-case limits; never treat a UUID as authorization.
 PERFORM pg_advisory_xact_lock(hashtextextended('pa03-request:'||rid::text,0));
 IF act='create' THEN PERFORM pg_advisory_xact_lock(hashtextextended('pa03-requester:'||u::text,0)); END IF;
 digest:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
 SELECT * INTO case_row FROM scc."SupportCase" WHERE id=cid FOR UPDATE;
 IF act<>'create' AND (case_row.id IS NULL OR (NOT p_admin AND case_row."requesterId"<>u) OR NOT EXISTS(
   SELECT 1 FROM scc."AuditEvent" a WHERE a.id=case_row.id AND a.action='PA03_SUPPORT_CREATE' AND a."actorId"=case_row."requesterId" AND a."entityType"='SupportCase' AND a."entityRef"=case_row.id::text AND a."safeMetadata"->'consent'='true'::jsonb)) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
 IF FOUND THEN
  IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'PA03_SUPPORT_'||upper(act)
   OR prior."entityType" IS DISTINCT FROM 'SupportCase' OR prior."entityRef" IS DISTINCT FROM cid::text OR prior."safeMetadata"->>'digest' IS DISTINCT FROM digest OR case_row.id IS NULL
   OR (NOT p_admin AND case_row."requesterId"<>u) THEN RETURN '{"status":"conflict"}'; END IF;
 ELSE
  IF act='create' THEN
   IF case_row.id IS NOT NULL THEN RETURN '{"status":"conflict"}'; END IF;
   IF (SELECT count(*) FROM scc."SupportCase" WHERE "requesterId"=u AND state IN ('OPEN','IN_PROGRESS'))>=5 THEN RETURN '{"status":"limit"}'; END IF;
   INSERT INTO scc."SupportCase"(id,"requesterId",subject,category,"updatedAt") VALUES(cid,u,title,cat,now_at);
  ELSE
   IF case_row.state::text IS DISTINCT FROM p_payload->>'expectedState' THEN RETURN '{"status":"conflict"}'; END IF;
   IF act='claim' THEN
    IF case_row.state<>'OPEN' OR case_row."assignedOperatorId" IS NOT NULL THEN RETURN '{"status":"conflict"}'; END IF;
    UPDATE scc."SupportCase" SET state='IN_PROGRESS',"assignedOperatorId"=op,"updatedAt"=now_at WHERE id=cid;
   ELSIF act='recover' THEN
    IF case_row.state NOT IN ('IN_PROGRESS','RESOLVED') OR case_row."assignedOperatorId" IS NOT DISTINCT FROM op THEN RETURN '{"status":"conflict"}'; END IF;
    -- Lock the prior operator before testing the authority boundary; no active owner may be displaced.
    PERFORM 1 FROM scc."PlatformOperator" WHERE id=case_row."assignedOperatorId" FOR SHARE;
    IF scc.a09_operator_role(case_row."assignedOperatorId")='OWNER' THEN RETURN '{"status":"conflict"}'; END IF;
    UPDATE scc."SupportCase" SET "assignedOperatorId"=op,"updatedAt"=now_at WHERE id=cid;
   ELSIF act='resolve' THEN
    IF case_row.state<>'IN_PROGRESS' OR case_row."assignedOperatorId" IS DISTINCT FROM op THEN RETURN '{"status":"conflict"}'; END IF;
    UPDATE scc."SupportCase" SET state='RESOLVED',"resolvedAt"=now_at,"updatedAt"=now_at WHERE id=cid;
   ELSE
    IF case_row.state='CLOSED' OR (p_admin AND (case_row.state<>'RESOLVED' OR case_row."assignedOperatorId" IS DISTINCT FROM op)) THEN RETURN '{"status":"conflict"}'; END IF;
    UPDATE scc."SupportCase" SET state='CLOSED',"closedAt"=now_at,"updatedAt"=now_at WHERE id=cid;
   END IF;
   -- Resolve or close ends the purpose. Only revoke grants of this case/requester; never create or extend one.
   IF act IN ('resolve','close','recover') THEN
    UPDATE scc."SupportAccessGrant" SET state='REVOKED',"revokedAt"=now_at,"revokedById"=op,"updatedAt"=now_at
     WHERE "caseId"=cid AND "requesterId"=case_row."requesterId" AND state IN ('PENDING','ACTIVE');
    GET DIAGNOSTICS revoked=ROW_COUNT;
   END IF;
  END IF;
  INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'PA03_SUPPORT_'||upper(act),'SupportCase',cid::text,now_at,rid::text,
    jsonb_build_object('digest',digest,'revokedGrants',revoked)||CASE WHEN act='create' THEN '{"consent":true}'::jsonb ELSE '{}'::jsonb END,now_at);
 END IF;
 SELECT * INTO case_row FROM scc."SupportCase" WHERE id=cid;
 RETURN jsonb_build_object('status','ready','item',jsonb_build_object('id',case_row.id,'category',case_row.category,'subject',case_row.subject,'state',case_row.state,'createdAt',case_row."createdAt",'updatedAt',case_row."updatedAt"));
END $fn$;
REVOKE ALL ON FUNCTION scc.platform_support_case(uuid,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
DO $acl$ BEGIN IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN EXECUTE 'REVOKE ALL ON FUNCTION scc.platform_support_case(uuid,uuid,boolean,jsonb) FROM scc_runtime'; END IF; END $acl$;
GRANT EXECUTE ON FUNCTION scc.platform_support_case(uuid,uuid,boolean,jsonb) TO scc_app_login;
COMMIT;
