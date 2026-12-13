BEGIN;
CREATE TYPE scc."ProviderReadCategory" AS ENUM ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE');
CREATE TABLE scc."ProviderVehicleLink" (
 id uuid PRIMARY KEY,
 "providerId" uuid NOT NULL REFERENCES scc."ServiceProvider"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "vehicleId" uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "periodId" uuid NOT NULL,
 "invitedById" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 status scc."MembershipStatus" NOT NULL DEFAULT 'PENDING',
 "readCategories" scc."ProviderReadCategory"[] NOT NULL DEFAULT ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[],
 "customRead" boolean NOT NULL DEFAULT false,
 "ownerApprovedAt" timestamptz(3),
 "providerAcceptedAt" timestamptz(3),
 "expiresAt" timestamptz(3) NOT NULL,
 "revokedAt" timestamptz(3),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "updatedAt" timestamptz(3) NOT NULL,
 CONSTRAINT "ProviderVehicleLink_periodId_vehicleId_fkey" FOREIGN KEY ("periodId","vehicleId") REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId") ON DELETE RESTRICT ON UPDATE RESTRICT,
 CONSTRAINT a16_link_state CHECK (
 (status='PENDING' AND "revokedAt" IS NULL AND (("ownerApprovedAt" IS NULL) <> ("providerAcceptedAt" IS NULL))) OR
 (status='ACTIVE' AND "ownerApprovedAt" IS NOT NULL AND "providerAcceptedAt" IS NOT NULL AND "revokedAt" IS NULL) OR
 (status='REVOKED' AND "revokedAt" IS NOT NULL)),
 CONSTRAINT a16_link_categories CHECK (cardinality("readCategories")<=5 AND array_position("readCategories",NULL) IS NULL AND ("customRead" OR "readCategories"=ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[]))
);
CREATE UNIQUE INDEX a16_one_open_link ON scc."ProviderVehicleLink"("providerId","vehicleId","periodId") WHERE status IN ('PENDING','ACTIVE');
CREATE INDEX "ProviderVehicleLink_providerId_status_vehicleId_idx" ON scc."ProviderVehicleLink"("providerId",status,"vehicleId");
CREATE INDEX "ProviderVehicleLink_vehicleId_periodId_status_idx" ON scc."ProviderVehicleLink"("vehicleId","periodId",status);
ALTER TABLE scc."ProviderVehicleLink" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE scc."ProviderVehicleLink" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Initial existing-vehicle relationship slice. No provider-side access through family or fleet membership.
-- Owner is currently the verified personal garage owner; company admission is deliberately deferred to A17.
CREATE FUNCTION scc.a16_provider_link(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; v uuid; pid uuid; pr uuid; g uuid; own uuid; partner uuid; lid uuid; act text; x scc."ProviderVehicleLink"%ROWTYPE; t timestamptz; cats scc."ProviderReadCategory"[]; rows_out jsonb; owner_ok boolean; provider_ok boolean;
pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('invite','accept','revoke','policy','list') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'invite' THEN ARRAY['action','providerId','vehicleId','linkId'] WHEN 'list' THEN ARRAY['action','vehicleId'] WHEN 'policy' THEN ARRAY['action','linkId','categories'] ELSE ARRAY['action','linkId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF act IN ('invite','list') THEN
  IF coalesce(p->>'vehicleId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
  v:=(p->>'vehicleId')::uuid;
  IF act='invite' THEN
   IF coalesce(p->>'providerId','')!~*pat OR coalesce(p->>'linkId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
   pr:=(p->>'providerId')::uuid; lid:=(p->>'linkId')::uuid;
  END IF;
 ELSE
  IF coalesce(p->>'linkId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
  lid:=(p->>'linkId')::uuid;
  SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  v:=x."vehicleId"; pr:=x."providerId";
 END IF;
 SELECT ve."garageId",op.id,ga."createdById" INTO g,pid,own FROM scc."Vehicle" ve
 JOIN scc."Garage" ga ON ga.id=ve."garageId" AND ga.kind='PERSONAL'
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=ga."createdById" AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 JOIN scc."AppUser" a ON a.id=ga."createdById" AND a.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ve.id=v AND ve.status='ACTIVE' FOR UPDATE OF ve FOR SHARE OF op,gm,ga,a;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 owner_ok:=own=u;
 IF act='list' THEN
  IF NOT owner_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.id,'providerId',l."providerId",'name',sp.name,'state',CASE WHEN l.status='PENDING' AND l."expiresAt"<=clock_timestamp() THEN 'EXPIRED' ELSE l.status::text END,'categories',l."readCategories",'custom',l."customRead",'expiresAt',l."expiresAt") ORDER BY l."createdAt" DESC,l.id),'[]'::jsonb) INTO rows_out
  FROM scc."ProviderVehicleLink" l JOIN scc."ServiceProvider" sp ON sp.id=l."providerId" WHERE l."vehicleId"=v AND l."periodId"=pid;
  RETURN jsonb_build_object('status','ready','links',rows_out);
 END IF;
 SELECT ga."createdById" INTO partner FROM scc."ServiceProvider" sp
 JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION'
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=ga."createdById" AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 JOIN scc."AppUser" a ON a.id=ga."createdById" AND a.status='ACTIVE' AND a."authSubject" IS NOT NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,ga,gm,a;
 provider_ok:=FOUND AND partner=u;
 IF NOT owner_ok AND NOT provider_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 IF act='invite' THEN
  -- Existing-vehicle invite uses owner-supplied opaque vehicle code or known provider code; no vehicle facts returned.
  IF partner IS NULL OR partner=own THEN RETURN jsonb_build_object('status','denied'); END IF;
  SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid FOR UPDATE;
  IF FOUND THEN
   IF x."providerId"=pr AND x."vehicleId"=v AND x."periodId"=pid AND x."invitedById"=u THEN RETURN jsonb_build_object('status','ready','id',x.id,'state',x.status); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  UPDATE scc."ProviderVehicleLink" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t WHERE "providerId"=pr AND "vehicleId"=v AND "periodId"=pid AND status='PENDING' AND "expiresAt"<=t;
  IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE "providerId"=pr AND "vehicleId"=v AND "periodId"=pid AND status IN ('PENDING','ACTIVE')) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  INSERT INTO scc."ProviderVehicleLink"(id,"providerId","vehicleId","periodId","invitedById","ownerApprovedAt","providerAcceptedAt","expiresAt","updatedAt") VALUES(lid,pr,v,pid,u,CASE WHEN owner_ok THEN t END,CASE WHEN provider_ok THEN t END,t+interval '48 hours',t);
 ELSE
  SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid AND "vehicleId"=v AND "periodId"=pid AND "providerId"=pr FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='accept' THEN
   IF x.status='ACTIVE' THEN RETURN jsonb_build_object('status','ready','id',lid,'state','ACTIVE'); END IF;
   IF x.status<>'PENDING' OR x."expiresAt"<=t OR partner IS NULL THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF (owner_ok AND x."providerAcceptedAt" IS NOT NULL AND x."ownerApprovedAt" IS NULL) OR (provider_ok AND x."ownerApprovedAt" IS NOT NULL AND x."providerAcceptedAt" IS NULL) THEN
    UPDATE scc."ProviderVehicleLink" SET status='ACTIVE',"ownerApprovedAt"=coalesce("ownerApprovedAt",t),"providerAcceptedAt"=coalesce("providerAcceptedAt",t),"updatedAt"=t WHERE id=lid;
   ELSE RETURN jsonb_build_object('status','denied'); END IF;
  ELSIF act='revoke' THEN
   IF NOT owner_ok AND NOT provider_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF x.status='REVOKED' THEN RETURN jsonb_build_object('status','ready','id',lid,'state','REVOKED'); END IF;
   UPDATE scc."ProviderVehicleLink" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t WHERE id=lid;
  ELSE
   IF NOT owner_ok OR x.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF NOT (p ? 'categories') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF jsonb_typeof(p->'categories')='null' THEN
    cats:=ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[];
   ELSE
    IF jsonb_typeof(p->'categories')<>'array' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    IF jsonb_array_length(p->'categories')>5 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p->'categories') j WHERE jsonb_typeof(j)<>'string' OR j#>>'{}' NOT IN ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
    SELECT coalesce(array_agg(DISTINCT e::scc."ProviderReadCategory" ORDER BY e::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO cats FROM jsonb_array_elements_text(p->'categories') e;
   END IF;
   UPDATE scc."ProviderVehicleLink" SET "readCategories"=cats,"customRead"=jsonb_typeof(p->'categories')<>'null',"updatedAt"=t WHERE id=lid;
  END IF;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_'||upper(act),'ProviderVehicleLink',lid::text,t,t,jsonb_build_object('vehicleId',v,'periodId',pid,'providerId',pr));
 SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid;
 RETURN jsonb_build_object('status','ready','id',lid,'state',x.status,'categories',x."readCategories",'custom',x."customRead");
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
