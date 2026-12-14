-- PA03 staged native read contract; integrate into the next coordinated migration, never apply directly to DEV.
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
COMMIT;
