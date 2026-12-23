-- Organization-level relationship; dynamic owned fleet, never a per-car derived grant.
BEGIN;
CREATE TABLE scc."ProviderOrganizationGrant" (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 "organizationId" uuid NOT NULL REFERENCES scc."FleetOrganization"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "providerId" uuid NOT NULL REFERENCES scc."ServiceProvider"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "invitedById" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 status scc."MembershipStatus" NOT NULL DEFAULT 'PENDING',
 "readCategories" scc."ProviderReadCategory"[] NOT NULL DEFAULT ARRAY['BASIC','COMPLIANCE']::scc."ProviderReadCategory"[],
 "writeCategories" scc."ProviderReadCategory"[] NOT NULL DEFAULT ARRAY[]::scc."ProviderReadCategory"[],
 "expiresAt" timestamptz(3) NOT NULL,
 "acceptedAt" timestamptz(3),
 "revokedAt" timestamptz(3),
 "createdAt" timestamptz(3) NOT NULL DEFAULT now(),
 "updatedAt" timestamptz(3) NOT NULL,
 CONSTRAINT provider_org_scope CHECK ("readCategories" <@ ARRAY['BASIC','COMPLIANCE','SERVICE']::scc."ProviderReadCategory"[] AND 'BASIC'=ANY("readCategories") AND "writeCategories" <@ ARRAY['COMPLIANCE','SERVICE']::scc."ProviderReadCategory"[] AND "writeCategories" <@ "readCategories" AND array_position("readCategories",NULL) IS NULL AND array_position("writeCategories",NULL) IS NULL),
 CONSTRAINT provider_org_state CHECK ((status='PENDING' AND "acceptedAt" IS NULL AND "revokedAt" IS NULL) OR (status='ACTIVE' AND "acceptedAt" IS NOT NULL AND "revokedAt" IS NULL) OR (status='REVOKED' AND "revokedAt" IS NOT NULL))
);
CREATE UNIQUE INDEX provider_org_current ON scc."ProviderOrganizationGrant"("organizationId","providerId") WHERE status IN ('PENDING','ACTIVE');
CREATE INDEX "ProviderOrganizationGrant_providerId_status_idx" ON scc."ProviderOrganizationGrant"("providerId",status);
CREATE INDEX "ProviderOrganizationGrant_organizationId_status_idx" ON scc."ProviderOrganizationGrant"("organizationId",status);
ALTER TABLE scc."ProviderOrganizationGrant" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."ProviderOrganizationGrant" FORCE ROW LEVEL SECURITY;
CREATE POLICY provider_org_migration ON scc."ProviderOrganizationGrant" FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON TABLE scc."ProviderOrganizationGrant" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.provider_org_role(p_user uuid,p_org uuid,p_provider uuid)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId" WHERE f.id=p_org AND f.status='ACTIVE' AND m."userId"=p_user AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL) THEN 'OWNER'
 WHEN EXISTS(SELECT 1 FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' AND g."createdById"=p_user JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=p_user AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE sp.id=p_provider AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED') THEN 'PROVIDER' END
$fn$;
REVOKE ALL ON FUNCTION scc.provider_org_role(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.provider_org_action(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; org uuid; pr uuid; gid uuid; act text; r text; row scc."ProviderOrganizationGrant"%ROWTYPE; reads scc."ProviderReadCategory"[]; writes scc."ProviderReadCategory"[]; result jsonb; t timestamptz:=date_trunc('milliseconds',clock_timestamp());
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN '{"status":"invalid"}'; END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('ownerOrgList','providerOrgList','inviteOrg','acceptOrg','revokeOrg') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE act WHEN 'ownerOrgList' THEN ARRAY['action','organizationId'] WHEN 'providerOrgList' THEN ARRAY['action','providerId'] WHEN 'inviteOrg' THEN ARRAY['action','organizationId','providerId','grantId','readCategories','writeCategories'] ELSE ARRAY['action','grantId'] END)) THEN RETURN '{"status":"invalid"}'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('organizationId','providerId','grantId') AND (jsonb_typeof(j.value)<>'string' OR j.value#>>'{}'!~pat)) THEN RETURN '{"status":"invalid"}';END IF;
 org:=(p->>'organizationId')::uuid;pr:=(p->>'providerId')::uuid;gid:=(p->>'grantId')::uuid;
 IF act IN ('ownerOrgList','providerOrgList') THEN
  IF act='ownerOrgList' AND (org IS NULL OR scc.provider_org_role(u,org,NULL) IS DISTINCT FROM 'OWNER') OR act='providerOrgList' AND (pr IS NULL OR scc.provider_org_role(u,NULL,pr) IS DISTINCT FROM 'PROVIDER') THEN RETURN '{"status":"denied"}'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',g.id,'organizationId',g."organizationId",'providerId',g."providerId",'organizationName',f."displayName",'providerName',sp.name,'state',CASE WHEN g.status='PENDING' AND g."expiresAt"<=t THEN 'EXPIRED' ELSE g.status::text END,'readCategories',g."readCategories",'writeCategories',g."writeCategories") ORDER BY g."createdAt" DESC,g.id),'[]'::jsonb) INTO result
  FROM scc."ProviderOrganizationGrant" g JOIN scc."FleetOrganization" f ON f.id=g."organizationId" JOIN scc."ServiceProvider" sp ON sp.id=g."providerId"
  WHERE (act='ownerOrgList' AND g."organizationId"=org OR act='providerOrgList' AND g."providerId"=pr) AND g.status IN ('ACTIVE','PENDING');
  RETURN jsonb_build_object('status','ready','grants',result);
 END IF;
 IF gid IS NULL THEN RETURN '{"status":"invalid"}';END IF;
 IF act='inviteOrg' THEN
  IF org IS NULL OR pr IS NULL OR scc.provider_org_role(u,org,NULL) IS DISTINCT FROM 'OWNER' THEN RETURN '{"status":"denied"}';END IF;
  PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId" AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL WHERE f.id=org AND f.status='ACTIVE' FOR UPDATE OF f,m;
  IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
  PERFORM 1 FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=g."createdById" AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL JOIN scc."AppUser" a ON a.id=g."createdById" AND a.status='ACTIVE' WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,g,gm,a;
  IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
  IF jsonb_typeof(p->'readCategories') IS DISTINCT FROM 'array' OR jsonb_typeof(p->'writeCategories') IS DISTINCT FROM 'array' THEN RETURN '{"status":"invalid"}'; END IF;
  IF jsonb_array_length(p->'readCategories')>3 OR jsonb_array_length(p->'writeCategories')>2 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'readCategories') x WHERE x IS NULL OR x NOT IN ('BASIC','COMPLIANCE','SERVICE')) OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'writeCategories') x WHERE x IS NULL OR x NOT IN ('COMPLIANCE','SERVICE')) THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT coalesce(array_agg(DISTINCT x::scc."ProviderReadCategory" ORDER BY x::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO reads FROM jsonb_array_elements_text(p->'readCategories') x;
  SELECT coalesce(array_agg(DISTINCT x::scc."ProviderReadCategory" ORDER BY x::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO writes FROM jsonb_array_elements_text(p->'writeCategories') x;
  IF NOT 'BASIC'=ANY(reads) OR NOT writes<@reads THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT * INTO row FROM scc."ProviderOrganizationGrant" WHERE id=gid FOR UPDATE;
  IF FOUND THEN
   IF row."organizationId"=org AND row."providerId"=pr AND row."invitedById"=u AND row."readCategories"=reads AND row."writeCategories"=writes AND row.status IN ('PENDING','ACTIVE') THEN RETURN jsonb_build_object('status','ready','id',gid,'state',row.status); END IF;
   RETURN '{"status":"conflict"}';
  END IF;
  IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE id=gid) THEN RETURN '{"status":"conflict"}';END IF;
  UPDATE scc."ProviderOrganizationGrant" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t WHERE "organizationId"=org AND "providerId"=pr AND status='PENDING' AND "expiresAt"<=t;
  BEGIN INSERT INTO scc."ProviderOrganizationGrant"(id,"organizationId","providerId","invitedById","readCategories","writeCategories","expiresAt","updatedAt") VALUES(gid,org,pr,u,reads,writes,t+interval '48 hours',t);
  EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';END;
 ELSE
  SELECT * INTO row FROM scc."ProviderOrganizationGrant" WHERE id=gid;
  IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
  org:=row."organizationId";pr:=row."providerId";
  PERFORM 1 FROM scc."FleetOrganization" WHERE id=org FOR UPDATE;
  SELECT * INTO row FROM scc."ProviderOrganizationGrant" WHERE id=gid FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
  r:=scc.provider_org_role(u,org,pr);
  IF act='acceptOrg' THEN
   -- A provider owner, not the sending company role, confirms recipient-bound invitation.
   IF scc.provider_org_role(u,NULL,pr) IS DISTINCT FROM 'PROVIDER' OR scc.provider_org_role(row."invitedById",org,NULL) IS DISTINCT FROM 'OWNER' THEN RETURN '{"status":"denied"}'; END IF;
   PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId" AND m."userId"=row."invitedById" AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL WHERE f.id=org AND f.status='ACTIVE' FOR SHARE OF m;
   IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
   PERFORM 1 FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga."createdById"=u JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,ga,gm;
   IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
   IF row.status='ACTIVE' THEN RETURN jsonb_build_object('status','ready','id',gid,'state','ACTIVE');END IF;
   IF row.status<>'PENDING' OR row."expiresAt"<=t THEN RETURN '{"status":"conflict"}';END IF;
   UPDATE scc."ProviderOrganizationGrant" SET status='ACTIVE',"acceptedAt"=t,"updatedAt"=t WHERE id=gid;
  ELSE
   IF r IS NULL THEN RETURN '{"status":"denied"}';END IF;
   IF row.status='REVOKED' THEN RETURN jsonb_build_object('status','ready','id',gid,'state','REVOKED');END IF;
   UPDATE scc."ProviderOrganizationGrant" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t WHERE id=gid;
  END IF;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'PROVIDER_ORG_'||upper(act),'ProviderOrganizationGrant',gid::text,t,t,jsonb_build_object('organizationId',org,'providerId',pr));
 RETURN jsonb_build_object('status','ready','id',gid,'state',CASE act WHEN 'inviteOrg' THEN 'PENDING' WHEN 'acceptOrg' THEN 'ACTIVE' ELSE 'REVOKED' END);
END $fn$;
REVOKE ALL ON FUNCTION scc.provider_org_action(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.provider_org_action(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
