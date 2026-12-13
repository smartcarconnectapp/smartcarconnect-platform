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
 "writeCategories" scc."ProviderReadCategory"[] NOT NULL DEFAULT ARRAY[]::scc."ProviderReadCategory"[],
 "customerGroup" text,
 CONSTRAINT a16_write_categories CHECK (cardinality("writeCategories")<=2 AND array_position("writeCategories",NULL) IS NULL AND "writeCategories" <@ ARRAY['SERVICE','COMPLIANCE']::scc."ProviderReadCategory"[]),
 CONSTRAINT a16_customer_group CHECK ("customerGroup" IS NULL OR length("customerGroup") BETWEEN 1 AND 120),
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


CREATE TYPE scc."ProviderIntakeState" AS ENUM ('DRAFT','INVITED','CLAIMED','CANCELLED');
CREATE TABLE scc."ProviderVehicleIntake" (
 id uuid PRIMARY KEY,
 "providerId" uuid NOT NULL REFERENCES scc."ServiceProvider"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "createdById" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "recipientId" uuid REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 state scc."ProviderIntakeState" NOT NULL DEFAULT 'DRAFT',
 make text, model text, "modelYear" int, "customerGroup" text,
 "serviceProposals" jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof("serviceProposals")='array' AND jsonb_array_length("serviceProposals")<=20),
 "insuranceExpiresOn" date, "compulsoryExpiresOn" date, "taxExpiresOn" date,
 "expiresAt" timestamptz(3),
 "linkId" uuid REFERENCES scc."ProviderVehicleLink"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "claimedAt" timestamptz(3),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "updatedAt" timestamptz(3) NOT NULL,
 CONSTRAINT a16_intake_state CHECK (
 (state='DRAFT' AND "recipientId" IS NULL AND "expiresAt" IS NULL AND "linkId" IS NULL AND "claimedAt" IS NULL) OR
 (state='INVITED' AND "recipientId" IS NOT NULL AND "expiresAt" IS NOT NULL AND "linkId" IS NULL AND "claimedAt" IS NULL) OR
 (state='CLAIMED' AND "recipientId" IS NOT NULL AND "linkId" IS NOT NULL AND "claimedAt" IS NOT NULL) OR
 (state='CANCELLED' AND "linkId" IS NULL AND "claimedAt" IS NULL)),
 CONSTRAINT a16_intake_basic CHECK (coalesce(length(btrim(make)),0)+coalesce(length(btrim(model)),0)>0 AND length(make)<=120 AND length(model)<=120 AND ("modelYear" IS NULL OR "modelYear" BETWEEN 1900 AND 2200) AND ("customerGroup" IS NULL OR length("customerGroup") BETWEEN 1 AND 120))
);
CREATE INDEX "ProviderVehicleIntake_providerId_state_id_idx" ON scc."ProviderVehicleIntake"("providerId",state,id);
CREATE INDEX "ProviderVehicleIntake_recipientId_state_expiresAt_idx" ON scc."ProviderVehicleIntake"("recipientId",state,"expiresAt");
CREATE INDEX "ProviderVehicleIntake_linkId_idx" ON scc."ProviderVehicleIntake"("linkId");
ALTER TABLE scc."ProviderVehicleIntake" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE scc."ProviderVehicleIntake" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."VehicleDocumentExpiry" ADD COLUMN "providerLinkId" uuid REFERENCES scc."ProviderVehicleLink"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE scc."ProviderVehicleLink" ADD CONSTRAINT a16_link_scope_unique UNIQUE(id,"vehicleId","periodId");
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT a16_expiry_provider_scope FOREIGN KEY ("providerLinkId","vehicleId","periodId") REFERENCES scc."ProviderVehicleLink"(id,"vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT;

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
 IF act IS NULL OR act NOT IN ('invite','accept','revoke','policy','writePolicy','list') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'invite' THEN ARRAY['action','providerId','vehicleId','linkId','categories'] WHEN 'accept' THEN ARRAY['action','linkId','categories'] WHEN 'list' THEN ARRAY['action','vehicleId'] WHEN 'policy' THEN ARRAY['action','linkId','categories'] WHEN 'writePolicy' THEN ARRAY['action','linkId','categories'] ELSE ARRAY['action','linkId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.id,'providerId',l."providerId",'name',sp.name,'state',CASE WHEN l.status='PENDING' AND l."expiresAt"<=clock_timestamp() THEN 'EXPIRED' WHEN l.status IN ('ACTIVE','PENDING') AND NOT EXISTS(SELECT 1 FROM scc."Garage" pg JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=pg."createdById" AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL JOIN scc."AppUser" pa ON pa.id=pg."createdById" AND pa.status='ACTIVE' AND pa."authSubject" IS NOT NULL WHERE pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED') THEN 'UNAVAILABLE' ELSE l.status::text END,'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END END,'categories',l."readCategories",'custom',l."customRead",'writeCategories',l."writeCategories",'expiresAt',l."expiresAt") ORDER BY l."createdAt" DESC,l.id),'[]'::jsonb) INTO rows_out
  FROM scc."ProviderVehicleLink" l JOIN scc."ServiceProvider" sp ON sp.id=l."providerId" WHERE l."vehicleId"=v AND l."periodId"=pid;
  RETURN jsonb_build_object('status','ready','links',rows_out,'people',coalesce((SELECT jsonb_agg(jsonb_build_object('id',vm.id,'name',coalesce(au."displayName",'สมาชิก'),'role',vm.role,'state',CASE WHEN vm.status='PENDING' AND vm."shareExpiresAt"<=clock_timestamp() THEN 'EXPIRED' ELSE vm.status::text END) ORDER BY vm."createdAt",vm.id) FROM scc."VehicleMembership" vm JOIN scc."AppUser" au ON au.id=vm."userId" WHERE vm."vehicleId"=v AND vm."sharePeriodId"=pid AND au.status='ACTIVE' AND vm.status IN ('PENDING','ACTIVE')),'[]'::jsonb));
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
 IF p ? 'categories' AND NOT owner_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF NOT (p ? 'categories') OR jsonb_typeof(p->'categories')='null' THEN
    cats:=ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[];
   ELSE
    IF jsonb_typeof(p->'categories')<>'array' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    IF jsonb_array_length(p->'categories')>5 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p->'categories') j WHERE jsonb_typeof(j)<>'string' OR j#>>'{}' NOT IN ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
    SELECT coalesce(array_agg(DISTINCT e::scc."ProviderReadCategory" ORDER BY e::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO cats FROM jsonb_array_elements_text(p->'categories') e;
   END IF;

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
  INSERT INTO scc."ProviderVehicleLink"(id,"providerId","vehicleId","periodId","invitedById","ownerApprovedAt","providerAcceptedAt","expiresAt","updatedAt","readCategories","customRead") VALUES(lid,pr,v,pid,u,CASE WHEN owner_ok THEN t END,CASE WHEN provider_ok THEN t END,t+interval '48 hours',t,cats,coalesce(jsonb_typeof(p->'categories')<>'null',false));
 ELSE
  SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid AND "vehicleId"=v AND "periodId"=pid AND "providerId"=pr FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='accept' THEN
   IF x.status='ACTIVE' THEN RETURN jsonb_build_object('status','ready','id',lid,'state','ACTIVE'); END IF;
   IF x.status<>'PENDING' OR x."expiresAt"<=t OR partner IS NULL THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF (owner_ok AND x."providerAcceptedAt" IS NOT NULL AND x."ownerApprovedAt" IS NULL) OR (provider_ok AND x."ownerApprovedAt" IS NOT NULL AND x."providerAcceptedAt" IS NULL) THEN
    UPDATE scc."ProviderVehicleLink" SET status='ACTIVE',"ownerApprovedAt"=coalesce("ownerApprovedAt",t),"providerAcceptedAt"=coalesce("providerAcceptedAt",t),"readCategories"=CASE WHEN owner_ok AND p ? 'categories' THEN cats ELSE "readCategories" END,"customRead"=CASE WHEN owner_ok AND p ? 'categories' THEN jsonb_typeof(p->'categories')<>'null' ELSE "customRead" END,"updatedAt"=t WHERE id=lid;
   ELSE RETURN jsonb_build_object('status','denied'); END IF;
  ELSIF act='revoke' THEN
   IF NOT owner_ok AND NOT provider_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF x.status='REVOKED' THEN RETURN jsonb_build_object('status','ready','id',lid,'state','REVOKED'); END IF;
   UPDATE scc."ProviderVehicleLink" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t WHERE id=lid;
  ELSIF act='writePolicy' THEN
   IF NOT owner_ok OR x.status<>'ACTIVE' OR NOT (p ? 'categories') OR jsonb_typeof(p->'categories')<>'array' OR NOT (cats <@ ARRAY['SERVICE','COMPLIANCE']::scc."ProviderReadCategory"[]) OR NOT (cats <@ x."readCategories") THEN RETURN jsonb_build_object('status','denied'); END IF;
   UPDATE scc."ProviderVehicleLink" SET "writeCategories"=cats,"updatedAt"=t WHERE id=lid;
  ELSE
   IF NOT owner_ok OR x.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF NOT (p ? 'categories') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   UPDATE scc."ProviderVehicleLink" SET "readCategories"=cats,"customRead"=jsonb_typeof(p->'categories')<>'null',"writeCategories"=ARRAY(SELECT e FROM unnest("writeCategories") e WHERE e=ANY(cats)),"updatedAt"=t WHERE id=lid;
  END IF;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_'||upper(act),'ProviderVehicleLink',lid::text,t,t,jsonb_build_object('vehicleId',v,'periodId',pid,'providerId',pr));
 SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid;
 RETURN jsonb_build_object('status','ready','id',lid,'state',x.status,'categories',x."readCategories",'custom',x."customRead",'writeCategories',x."writeCategories");
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) TO scc_app_login;

-- Provider self-registration creates an organization context only, never a customer's garage.
-- DRAFT/UNVERIFIED stays private and conveys no regulated insurance authority.
CREATE FUNCTION scc.a16_partner_workspace(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pr uuid; g uuid; n text; act text; t timestamptz; a jsonb; cursor_id uuid; next_id uuid; records_out jsonb; query_text text; group_text text; due_filter text; state_filter text; due_type text; today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; lid uuid;
pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('register','workspaces','portfolio','group') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'register' THEN ARRAY['action','providerId','name'] WHEN 'portfolio' THEN ARRAY['action','providerId','after','query','group','due','dueType','state'] WHEN 'group' THEN ARRAY['action','providerId','linkId','group'] ELSE ARRAY['action'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF act='workspaces' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',sp.id,'name',sp.name,'verification',sp."verificationStatus") ORDER BY sp.name,sp.id),'[]'::jsonb) INTO a
  FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
  WHERE sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  RETURN jsonb_build_object('status','ready','workspaces',a);
 END IF;
 IF coalesce(p->>'providerId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
 pr:=(p->>'providerId')::uuid;
 IF act='register' THEN
  IF jsonb_typeof(p->'name') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  n:=btrim(p->>'name');
  IF length(n)<1 OR length(n)>120 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  SELECT ga.id INTO g FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE sp.id=pr AND sp.name=n AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  IF FOUND THEN RETURN jsonb_build_object('status','ready','providerId',pr); END IF;
  IF EXISTS(SELECT 1 FROM scc."ServiceProvider" WHERE id=pr) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  t:=date_trunc('milliseconds',clock_timestamp());g:=gen_random_uuid();
  INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION',n,u,t);
  INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
  INSERT INTO scc."ServiceProvider"(id,name,"organizationGarageId","updatedAt") VALUES(pr,n,g,t);
  INSERT INTO scc."ServiceLocation"(id,"providerId",name,"updatedAt") VALUES(gen_random_uuid(),pr,n,t);
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'A16_REGISTER','ServiceProvider',pr::text,t,t);
  RETURN jsonb_build_object('status','ready','providerId',pr);
 END IF;
 SELECT ga.id INTO g FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,ga,gm;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='group' THEN
  IF coalesce(p->>'linkId','')!~*pat OR NOT(p ? 'group') OR jsonb_typeof(p->'group') NOT IN ('string','null') OR length(p->>'group')>120 OR p->>'group'~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  lid:=(p->>'linkId')::uuid;
  UPDATE scc."ProviderVehicleLink" l SET "customerGroup"=nullif(btrim(p->>'group'),''),"updatedAt"=clock_timestamp()
  WHERE l.id=lid AND l."providerId"=pr AND l.status='ACTIVE' AND EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL WHERE v.id=l."vehicleId" AND op.id=l."periodId" AND v.status='ACTIVE');
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  RETURN jsonb_build_object('status','ready','id',lid);
 END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('query','group','due','dueType','state') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120 OR j.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 query_text:=nullif(lower(btrim(p->>'query')),'');group_text:=nullif(btrim(p->>'group'),'');due_filter:=coalesce(p->>'due','ALL');state_filter:=coalesce(p->>'state','ALL');due_type:=coalesce(p->>'dueType','ALL');
 IF due_filter NOT IN ('ALL','OVERDUE','DUE30','UNKNOWN') OR state_filter NOT IN ('ALL','ACTIVE','PENDING') OR due_type NOT IN ('ALL','ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF p->>'after' IS NOT NULL THEN
  IF p->>'after' !~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;cursor_id:=(p->>'after')::uuid;
 END IF;
 -- Pagination by the relationship ID, not a copy of the vehicle table. No pending vehicle facts.
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.id),'[]'::jsonb),(array_agg(q.id ORDER BY q.id DESC))[1] INTO records_out,next_id
 FROM (
 SELECT l.id,jsonb_build_object('id',l.id,'state',l.status,'categories',l."readCategories",'writeCategories',l."writeCategories",'customerGroup',l."customerGroup",'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END ELSE NULL END,
 'vehicleId',CASE WHEN l.status='ACTIVE' THEN v.id END,
 'basic',CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN jsonb_build_object('make',coalesce(mk.name,v."enteredMake"),'model',coalesce(md.name,v."enteredModel"),'year',v."modelYear") END,
 'compliance',CASE WHEN l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'type',e.type,'expiresOn',e."expiresOn",'own',e."providerLinkId"=l.id) ORDER BY e.type),'[]'::jsonb) FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) END,
 'serviceHistory',CASE WHEN l.status='ACTIVE' AND 'SERVICE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',sr.id,'performedAt',sr."performedAt",'workType',sr."workType",'parts',(SELECT coalesce(jsonb_agg(jsonb_build_object('description',sl.description,'quantity',sl.quantity::text,'brand',sl."brandSnapshot") ORDER BY sl.id),'[]'::jsonb) FROM scc."ServiceLine" sl WHERE sl."serviceRecordId"=sr.id AND sl."lineType"='PART')) ORDER BY sr."performedAt" DESC,sr.id),'[]'::jsonb) FROM (SELECT * FROM scc."ServiceRecord" s WHERE s."vehicleId"=v.id AND s."periodId"=op.id AND s.status='ACTIVE' ORDER BY s."performedAt" DESC,s.id LIMIT 10) sr) END,
 'lastService',CASE WHEN l.status='ACTIVE' AND 'SERVICE'=ANY(l."readCategories") THEN (SELECT sr."performedAt" FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=v.id AND sr."periodId"=op.id AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id LIMIT 1) END,
 'lastFuel',CASE WHEN l.status='ACTIVE' AND 'FUEL'=ANY(l."readCategories") THEN (SELECT jsonb_build_object('litres',fr.litres::text,'occurredAt',ex."occurredAt") FROM scc."FuelRecord" fr JOIN scc."Expense" ex ON ex.id=fr."expenseId" AND ex."vehicleId"=v.id AND ex."periodId"=op.id AND ex.status='ACTIVE' WHERE fr."vehicleId"=v.id AND fr."periodId"=op.id ORDER BY ex."occurredAt" DESC,ex.id LIMIT 1) END,
 'odometer',CASE WHEN l.status='ACTIVE' AND 'ODOMETER'=ANY(l."readCategories") THEN (SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o."vehicleId"=v.id AND o."periodId"=op.id AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" n WHERE n."correctionOfId"=o.id) ORDER BY o."occurredAt" DESC,o.id LIMIT 1) END) item
 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" v ON v.id=l."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND og.kind='PERSONAL'
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE'
 JOIN scc."GarageMembership" om ON om."garageId"=og.id AND om."userId"=ou.id AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 WHERE l."providerId"=pr AND (cursor_id IS NULL OR l.id>cursor_id) AND (l.status='ACTIVE' OR (l.status='PENDING' AND l."expiresAt">clock_timestamp()))
 AND (state_filter='ALL' OR l.status::text=state_filter)
 AND (group_text IS NULL OR l."customerGroup"=group_text)
 AND (query_text IS NULL OR strpos(lower(coalesce(l."customerGroup",'')),query_text)>0 OR (l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") AND strpos(lower(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text)),query_text)>0))
 AND (due_filter='ALL' OR (l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") AND (
  (due_filter IN ('OVERDUE','DUE30') AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND (due_type='ALL' OR e.type::text=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE') AND (CASE WHEN due_filter='OVERDUE' THEN e."expiresOn"<today ELSE e."expiresOn" BETWEEN today AND today+30 END)))
  OR (due_filter='UNKNOWN' AND EXISTS(SELECT 1 FROM unnest(ARRAY['ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION']) dt WHERE (due_type='ALL' OR dt=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type::text=dt AND e."expiresOn" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE'))))
 )))
 ORDER BY l.id LIMIT 100 FOR SHARE OF l,v,op,og,ou,om
 ) q;
 RETURN jsonb_build_object('status','ready','links',records_out,'next',CASE WHEN jsonb_array_length(records_out)=100 THEN next_id END);
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_partner_workspace(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_partner_workspace(uuid,uuid,jsonb) TO scc_app_login;

-- End current-period access and archive links without transferring grants to a new owner.
CREATE FUNCTION scc.a16_revoke_ended_period() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
BEGIN
 IF OLD."endedAt" IS NULL AND NEW."endedAt" IS NOT NULL THEN
 UPDATE scc."ProviderVehicleLink" SET status='REVOKED',"revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE "periodId"=NEW.id AND status IN ('PENDING','ACTIVE');
 END IF;RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_revoke_ended_period() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER a16_revoke_ended_period AFTER UPDATE OF "endedAt" ON scc."VehicleOwnershipPeriod" FOR EACH ROW EXECUTE FUNCTION scc.a16_revoke_ended_period();
CREATE FUNCTION scc.a16_revoke_archived_vehicle() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
BEGIN
 IF OLD.status='ACTIVE' AND NEW.status<>'ACTIVE' THEN
 UPDATE scc."ProviderVehicleLink" SET status='REVOKED',"revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE "vehicleId"=NEW.id AND status IN ('PENDING','ACTIVE');
 END IF;RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_revoke_archived_vehicle() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER a16_revoke_archived_vehicle AFTER UPDATE OF status ON scc."Vehicle" FOR EACH ROW EXECUTE FUNCTION scc.a16_revoke_archived_vehicle();


-- Single restricted resolver for provider writes. No impersonation; live actor must own provider workspace.
CREATE FUNCTION scc.a16_write_scope(p_user uuid,p_vehicle uuid,p_link uuid,p_category scc."ProviderReadCategory")
RETURNS TABLE(garage_id uuid,period_id uuid,started_at timestamptz,location_id uuid,provider_name text)
LANGUAGE sql SECURITY INVOKER SET search_path=pg_catalog AS $scope$
 SELECT v."garageId",op.id,op."startedAt",sl.id,sp.name
 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND og.kind='PERSONAL'
 JOIN scc."GarageMembership" om ON om."garageId"=og.id AND om."userId"=og."createdById" AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE' AND ou."authSubject" IS NOT NULL
 JOIN scc."ProviderVehicleLink" l ON l.id=p_link AND l."vehicleId"=v.id AND l."periodId"=op.id AND l.status='ACTIVE' AND l."revokedAt" IS NULL AND p_category=ANY(l."writeCategories") AND p_category=ANY(l."readCategories")
 JOIN scc."ServiceProvider" sp ON sp.id=l."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED'
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' AND pg."createdById"=p_user
 JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=p_user AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL
 JOIN LATERAL (SELECT s.id FROM scc."ServiceLocation" s WHERE s."providerId"=sp.id AND s.status<>'RETIRED' ORDER BY s.id LIMIT 1) sl ON true
 WHERE v.id=p_vehicle AND v.status='ACTIVE' FOR UPDATE OF v FOR SHARE OF op,l,om,ou,og,sp,pg,pm
$scope$;
REVOKE ALL ON FUNCTION scc.a16_write_scope(uuid,uuid,uuid,scc."ProviderReadCategory") FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a16_services_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE provider_location uuid; provider_name text; scope_role text:='OWNER'; u uuid;g uuid;pid uuid;started timestamptz;op text;event_id uuid;when_at timestamptz;idem text;work_text text;shop text;summary_text text;payment_state text;odo uuid;odoprobe jsonb;old_service scc."ServiceRecord"%ROWTYPE;replayed boolean:=false;
 line jsonb;payment jsonb;warranty jsonb;tasks jsonb;lines jsonb;payments jsonb;warranties jsonb;line_id uuid;expense_id uuid;cat uuid;amount numeric;paid_at timestamptz;qty numeric;unit_cost numeric;task_code text;task_id uuid;target_line uuid;starts date;ends date;old_exp scc."Expense"%ROWTYPE;entries jsonb;eligible jsonb;task_list jsonb;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
 time_pattern constant text:='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_link IS NOT NULL THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.location_id,s.provider_name INTO g,pid,started,provider_location,provider_name FROM scc.a16_write_scope(u,p_vehicle,p_link,'SERVICE') s;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  scope_role:='PROVIDER';
 ELSE
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,opd FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.share_role INTO g,pid,started,scope_role FROM scc.a13_shared_scope(u,p_vehicle) s;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF scope_role='PROVIDER' THEN
  IF p_payload->>'action' IS DISTINCT FROM 'record' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(ARRAY['action','requestId','performedAt','workType','lines','tasks'])) THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF jsonb_typeof(coalesce(p_payload->'lines','[]'::jsonb))<>'array' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p_payload->'lines','[]'::jsonb)) j WHERE jsonb_typeof(j)<>'object' OR j ? 'unitCost') THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 IF scope_role='VIEWER' AND p_payload->>'action' IS DISTINCT FROM 'list' THEN RETURN jsonb_build_object('status','denied'); END IF;

 op:=p_payload->>'action';
 IF scope_role<>'OWNER' AND op='record' AND coalesce(p_payload->'warranties','[]'::jsonb)<>'[]'::jsonb THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','record') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action'] ELSE ARRAY['action','requestId','performedAt','workType','provider','summary','odometerKm','lines','payments','warranties','tasks','noPayment'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='record' THEN
  IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key NOT IN ('lines','payments','warranties','tasks') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'performedAt','')!~time_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  work_text:=nullif(btrim(p_payload->>'workType'),'');shop:=CASE WHEN p_link IS NOT NULL THEN provider_name ELSE nullif(btrim(p_payload->>'provider'),'') END;summary_text:=nullif(btrim(p_payload->>'summary'),'');
  IF work_text IS NULL OR length(work_text)>240 OR length(shop)>240 THEN RETURN jsonb_build_object('status','invalid');END IF;
  BEGIN when_at:=(p_payload->>'performedAt')::timestamptz;EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid');END;
  IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  lines:=coalesce(p_payload->'lines','[]'::jsonb);payments:=coalesce(p_payload->'payments','[]'::jsonb);warranties:=coalesce(p_payload->'warranties','[]'::jsonb);tasks:=coalesce(p_payload->'tasks','[]'::jsonb);
  IF jsonb_typeof(lines)<>'array' OR jsonb_typeof(payments)<>'array' OR jsonb_typeof(warranties)<>'array' OR jsonb_typeof(tasks)<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(lines)>30 OR jsonb_array_length(payments)>10 OR jsonb_array_length(warranties)>10 OR jsonb_array_length(tasks)>6 THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF coalesce(p_payload->>'noPayment','false') NOT IN ('true','false') OR (p_payload->>'noPayment'='true' AND jsonb_array_length(payments)>0) THEN RETURN jsonb_build_object('status','invalid');END IF;
  payment_state:=CASE WHEN jsonb_array_length(payments)>0 THEN 'RECORDED' WHEN p_payload->>'noPayment'='true' THEN 'NONE' ELSE 'UNKNOWN' END;
  idem:='a05:'||event_id::text||':'||CASE WHEN p_link IS NOT NULL THEN p_link::text||':' ELSE '' END||encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO old_service FROM scc."ServiceRecord" WHERE id=event_id;
  IF FOUND THEN
   IF old_service."vehicleId"<>p_vehicle OR old_service."periodId"<>pid OR old_service."recordedById"<>u OR old_service."idempotencyKey" IS DISTINCT FROM idem OR old_service.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','invalid');END IF;
   replayed:=true;
  ELSE
   -- The subtransaction rolls back every service/line/payment/odometer effect on any invalid child.
   BEGIN
    IF p_payload->>'odometerKm' IS NOT NULL THEN
     IF p_payload->>'odometerKm'!~'^[0-9]{1,9}$' THEN RAISE EXCEPTION 'invalid odometer' USING ERRCODE='22023';END IF;
     odo:=md5('a05:odometer:'||event_id::text)::uuid;
     odoprobe:=scc.personal_usage(p_subject,p_session,p_vehicle,jsonb_build_object('action','odometer','requestId',odo::text,'occurredAt',p_payload->>'performedAt','odometerKm',p_payload->>'odometerKm'));
     IF odoprobe->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'odometer denied' USING ERRCODE='22023';END IF;
    END IF;
    INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","providerSnapshot","providerLocationId","paymentState",summary,"odometerRecordId","recordedById","idempotencyKey","updatedAt")
    VALUES(event_id,p_vehicle,pid,when_at,work_text,shop,provider_location,payment_state,summary_text,odo,u,idem,statement_timestamp());
    FOR line IN SELECT value FROM jsonb_array_elements(lines) LOOP
     IF jsonb_typeof(line)<>'object' THEN RAISE EXCEPTION 'line shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(line) j WHERE j.key<>ALL(ARRAY['id','type','description','brand','code','quantity','unitCost']) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>240 OR (j.value#>>'{}')~'[[:cntrl:]]') OR coalesce(line->>'id','')!~*uuid_pattern OR coalesce(line->>'type','') NOT IN ('PART','LABOR','OTHER') OR nullif(btrim(line->>'description'),'') IS NULL THEN RAISE EXCEPTION 'invalid line' USING ERRCODE='22023';END IF;
     line_id:=(line->>'id')::uuid;qty:=NULL;unit_cost:=NULL;
     IF line->>'quantity' IS NOT NULL THEN
      IF line->>'quantity'!~'^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RAISE EXCEPTION 'invalid quantity' USING ERRCODE='22023';END IF;
      qty:=(line->>'quantity')::numeric;IF qty<=0 THEN RAISE EXCEPTION 'invalid quantity' USING ERRCODE='22023';END IF;
     END IF;
     IF line->>'unitCost' IS NOT NULL THEN
      IF line->>'unitCost'!~'^[0-9]{1,16}([.][0-9]{1,2})?$' THEN RAISE EXCEPTION 'invalid cost' USING ERRCODE='22023';END IF;
      unit_cost:=(line->>'unitCost')::numeric;
     END IF;
     INSERT INTO scc."ServiceLine"(id,"serviceRecordId","lineType",description,"brandSnapshot","codeSnapshot",quantity,"unitCost",currency,"updatedAt")
     VALUES(line_id,event_id,(line->>'type')::scc."ServiceLineType",btrim(line->>'description'),nullif(btrim(line->>'brand'),''),nullif(btrim(line->>'code'),''),qty,unit_cost,CASE WHEN unit_cost IS NOT NULL THEN 'THB' ELSE NULL END,statement_timestamp());
    END LOOP;
    FOR payment IN SELECT value FROM jsonb_array_elements(payments) LOOP
     IF jsonb_typeof(payment)<>'object' THEN RAISE EXCEPTION 'payment shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(payment) j WHERE j.key<>ALL(ARRAY['id','mode','amount','category','paidAt']) OR jsonb_typeof(j.value) NOT IN ('string','null')) OR coalesce(payment->>'id','')!~*uuid_pattern THEN RAISE EXCEPTION 'invalid payment' USING ERRCODE='22023';END IF;
     expense_id:=(payment->>'id')::uuid;
     IF payment->>'mode'='existing' THEN
      IF payment ? 'amount' OR payment ? 'category' OR payment ? 'paidAt' THEN RAISE EXCEPTION 'existing payment cannot be modified' USING ERRCODE='22023';END IF;
      SELECT e.* INTO old_exp FROM scc."Expense" e JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
      WHERE e.id=expense_id AND e."vehicleId"=p_vehicle AND e."periodId"=pid AND e."recordedById"=u AND e.kind='GENERAL' AND e.status='ACTIVE' AND e.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') FOR UPDATE OF e;
      IF NOT FOUND THEN RAISE EXCEPTION 'payment ineligible' USING ERRCODE='22023';END IF;
      -- Explicit selection only. Retain identity, date, category, money and original provenance.
      UPDATE scc."Expense" SET kind='SERVICE',"updatedAt"=statement_timestamp() WHERE id=expense_id;
     ELSIF payment->>'mode'='new' THEN
      IF coalesce(payment->>'amount','')!~'^[0-9]{1,16}([.][0-9]{1,2})?$' OR coalesce(payment->>'category','') NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR') OR coalesce(payment->>'paidAt','')!~time_pattern THEN RAISE EXCEPTION 'invalid new payment' USING ERRCODE='22023';END IF;
      amount:=(payment->>'amount')::numeric;paid_at:=(payment->>'paidAt')::timestamptz;
      IF amount<=0 OR paid_at>statement_timestamp()+interval '1 minute' OR paid_at<'1900-01-01'::timestamptz OR (paid_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RAISE EXCEPTION 'invalid payment date or amount' USING ERRCODE='22023';END IF;
      SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=payment->>'category' AND status='ACTIVE';
      IF NOT FOUND THEN RAISE EXCEPTION 'category missing' USING ERRCODE='22023';END IF;
      INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt")
      VALUES(expense_id,p_vehicle,pid,cat,paid_at,amount,'THB','SERVICE',work_text,u,'a05:payment:'||expense_id::text,statement_timestamp());
     ELSE RAISE EXCEPTION 'invalid payment mode' USING ERRCODE='22023';END IF;
     INSERT INTO scc."ServiceExpenseLink"(id,"vehicleId","periodId","serviceRecordId","expenseId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,event_id,expense_id,statement_timestamp());
    END LOOP;
    FOR warranty IN SELECT value FROM jsonb_array_elements(warranties) LOOP
     IF jsonb_typeof(warranty)<>'object' THEN RAISE EXCEPTION 'warranty shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(warranty) j WHERE j.key<>ALL(ARRAY['lineId','startsOn','endsOn','terms','providerRef']) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]') THEN RAISE EXCEPTION 'invalid warranty' USING ERRCODE='22023';END IF;
     target_line:=NULL;starts:=NULL;ends:=NULL;
     IF warranty->>'lineId' IS NOT NULL THEN
      IF warranty->>'lineId'!~*uuid_pattern THEN RAISE EXCEPTION 'invalid warranty target' USING ERRCODE='22023';END IF;
      target_line:=(warranty->>'lineId')::uuid;
      IF NOT EXISTS(SELECT 1 FROM scc."ServiceLine" WHERE id=target_line AND "serviceRecordId"=event_id) THEN RAISE EXCEPTION 'foreign line' USING ERRCODE='22023';END IF;
     END IF;
     IF warranty->>'startsOn' IS NOT NULL THEN IF warranty->>'startsOn'!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'invalid start' USING ERRCODE='22023';END IF;starts:=(warranty->>'startsOn')::date;END IF;
     IF warranty->>'endsOn' IS NOT NULL THEN IF warranty->>'endsOn'!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'invalid end' USING ERRCODE='22023';END IF;ends:=(warranty->>'endsOn')::date;END IF;
     IF starts>ends OR (starts IS NULL AND ends IS NULL AND nullif(btrim(warranty->>'terms'),'') IS NULL AND nullif(btrim(warranty->>'providerRef'),'') IS NULL) THEN RAISE EXCEPTION 'invalid warranty facts' USING ERRCODE='22023';END IF;
     INSERT INTO scc."Warranty"(id,"serviceRecordId","serviceLineId","startsOn","endsOn",terms,"providerRef","updatedAt")
     VALUES(gen_random_uuid(),CASE WHEN target_line IS NULL THEN event_id ELSE NULL END,target_line,starts,ends,nullif(btrim(warranty->>'terms'),''),nullif(btrim(warranty->>'providerRef'),''),statement_timestamp());
    END LOOP;
    FOR task_code IN SELECT value #>> '{}' FROM jsonb_array_elements(tasks) LOOP
     SELECT id INTO task_id FROM scc."MaintenanceTask" WHERE code=task_code AND status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT');
     IF NOT FOUND THEN RAISE EXCEPTION 'unknown task' USING ERRCODE='22023';END IF;
     INSERT INTO scc."ServiceTaskCompletion"(id,"serviceRecordId","taskId","updatedAt") VALUES(gen_random_uuid(),event_id,task_id,statement_timestamp());
    END LOOP;
    SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
    SET CONSTRAINTS scc.expense_detail_required DEFERRED;
   EXCEPTION WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR numeric_value_out_of_range OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','invalid');END;
  END IF;
 END IF;
 IF p_link IS NOT NULL THEN
  IF NOT replayed THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_SERVICE','ServiceRecord',event_id::text,statement_timestamp(),statement_timestamp(),jsonb_build_object('linkId',p_link)); END IF;
  RETURN jsonb_build_object('status','ready','recordId',event_id,'replayed',replayed);
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'performedAt',s."performedAt",'workType',s."workType",'provider',s."providerSnapshot",'paymentState',s."paymentState",'summary',s.summary,
 'odometerKm',(SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o.id=s."odometerRecordId" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'),
 'lines',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id,'type',l."lineType",'description',l.description,'brand',l."brandSnapshot",'code',l."codeSnapshot",'quantity',l.quantity::text,'unitCost',l."unitCost"::text) ORDER BY l."createdAt",l.id) FROM scc."ServiceLine" l WHERE l."serviceRecordId"=s.id),'[]'::jsonb),
 'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'currency',e.currency,'paidAt',e."occurredAt",'category',c.name) ORDER BY e."occurredAt",e.id) FROM scc."ServiceExpenseLink" x JOIN scc."Expense" e ON e.id=x."expenseId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId" WHERE x."serviceRecordId"=s.id AND e.status='ACTIVE'),'[]'::jsonb),
 'warranties',CASE WHEN scope_role<>'OWNER' THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'lineId',w."serviceLineId",'startsOn',w."startsOn",'endsOn',w."endsOn",'terms',w.terms,'providerRef',w."providerRef") ORDER BY w.id) FROM scc."Warranty" w WHERE w."serviceRecordId"=s.id OR EXISTS(SELECT 1 FROM scc."ServiceLine" l WHERE l.id=w."serviceLineId" AND l."serviceRecordId"=s.id)),'[]'::jsonb) END,
 'tasks',coalesce((SELECT jsonb_agg(t.name ORDER BY t.code) FROM scc."ServiceTaskCompletion" x JOIN scc."MaintenanceTask" t ON t.id=x."taskId" WHERE x."serviceRecordId"=s.id),'[]'::jsonb)) ORDER BY s."performedAt" DESC,s.id DESC),'[]'::jsonb)
 INTO entries FROM (SELECT sr.* FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=p_vehicle AND sr."periodId"=pid AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id DESC LIMIT 100) s;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'category',e.name,'paidAt',e."occurredAt",'note',e.note) ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible
 FROM (SELECT ex.*,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId" WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO task_list FROM scc."MaintenanceTask" WHERE status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT');
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'entries',entries,'eligible',eligible,'tasks',task_list,'replayed',replayed,'historyLimit',100);
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_services_core(uuid,uuid,uuid,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE OR REPLACE FUNCTION scc.personal_services(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $wrapper$
 SELECT scc.a16_services_core(p_subject,p_session,p_vehicle,p_payload,NULL::uuid)
$wrapper$;
REVOKE ALL ON FUNCTION scc.personal_services(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.personal_services(uuid,uuid,uuid,jsonb) TO scc_app_login;

CREATE FUNCTION scc.a16_maintenance_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE provider_location uuid; provider_name text; scope_role text:='OWNER';u uuid;g uuid;pid uuid;started timestamptz;op text;today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 variant_id uuid;task_row scc."MaintenanceTask"%ROWTYPE;rule_row scc."MaintenanceRule"%ROWTYPE;rule_count int;last_service scc."ServiceRecord"%ROWTYPE;anchor_odo scc."OdometerRecord"%ROWTYPE;latest_odo scc."OdometerRecord"%ROWTYPE;safe_km int;anchor_km int;assessment jsonb;items jsonb:='[]'::jsonb;reason text;doc_id uuid;old_doc scc."VehicleDocumentExpiry"%ROWTYPE;prev uuid;doc_type scc."VehicleComplianceType";expiry date;effective date;event_date date;note_text text;provider text;plan text;tax_year int;outcome scc."VehicleInspectionOutcome";payment_id uuid;category_id uuid;payment_amount numeric;amount_text text;payment_time timestamptz;category_code text;existing_payment scc."Expense"%ROWTYPE;insured numeric;deductible_value numeric;eligible jsonb;doc_rows jsonb;warranty_rows jsonb;payload_hash text;old_hash text;replayed boolean:=false;
 personal scc."VehicleMaintenanceSchedule"%ROWTYPE;target_task uuid;expected_revision int;plan_req uuid;plan_km int;plan_month int;next_km int;next_date date;plan_hash text;personal_mode text;plan_trigger scc."MaintenanceTrigger";current_actual int;plan_state text;plan_missing boolean;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';date_pattern constant text:='^[0-9]{4}-[0-9]{2}-[0-9]{2}$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_link IS NOT NULL THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.location_id,s.provider_name INTO g,pid,started,provider_location,provider_name FROM scc.a16_write_scope(u,p_vehicle,p_link,'COMPLIANCE') s;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  scope_role:='PROVIDER';
 ELSE
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,opd FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.share_role INTO g,pid,started,scope_role FROM scc.a13_shared_scope(u,p_vehicle) s;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 END IF;
 IF p_link IS NOT NULL AND (p_payload->>'action' IS DISTINCT FROM 'record' OR jsonb_typeof(p_payload)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(ARRAY['action','requestId','type','expiresOn','effectiveFrom','eventDate','supersedesId'])) OR p_payload->>'type' NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') OR p_payload->>'expiresOn' IS NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','PROVIDER') AND (p_payload IS DISTINCT FROM '{"action":"list"}'::jsonb) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;


 op:=p_payload->>'action';
 IF op IS NULL OR op NOT IN ('list','record','setPlan') OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key<>ALL(CASE WHEN op='list' THEN ARRAY['action'] WHEN op='setPlan' THEN ARRAY['action','requestId','taskCode','expectedRevision','kmInterval','monthInterval','nextKm','nextDate'] ELSE ARRAY['action','requestId','type','expiresOn','effectiveFrom','eventDate','note','provider','plan','taxYear','outcome','supersedesId','amount','paidOn','existingExpenseId','insuredAmount','deductible','coverageNotes'] END) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]') THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='setPlan' THEN
  BEGIN
   IF coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'expectedRevision','')!~'^[0-9]{1,9}$' THEN RAISE EXCEPTION 'invalid plan request' USING ERRCODE='22023';END IF;
   SELECT id INTO target_task FROM scc."MaintenanceTask" WHERE code=p_payload->>'taskCode' AND status='ACTIVE';
   IF NOT FOUND THEN RAISE EXCEPTION 'unknown task' USING ERRCODE='22023';END IF;
   IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('kmInterval','monthInterval','nextKm') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~'^[0-9]{1,9}$') OR (p_payload->>'nextDate' IS NOT NULL AND p_payload->>'nextDate'!~date_pattern) THEN RAISE EXCEPTION 'invalid plan target' USING ERRCODE='22023';END IF;
   plan_req:=(p_payload->>'requestId')::uuid;expected_revision:=(p_payload->>'expectedRevision')::int;plan_km:=(p_payload->>'kmInterval')::int;plan_month:=(p_payload->>'monthInterval')::int;next_km:=(p_payload->>'nextKm')::int;next_date:=(p_payload->>'nextDate')::date;
   IF plan_km<=0 OR plan_month NOT BETWEEN 1 AND 1200 OR next_km<0 OR next_date<'1900-01-01'::date OR next_date>'9999-12-31'::date OR ((plan_km IS NOT NULL OR plan_month IS NOT NULL) AND (next_km IS NOT NULL OR next_date IS NOT NULL)) THEN RAISE EXCEPTION 'invalid plan mode or range' USING ERRCODE='22023';END IF;
   plan_hash:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
   SELECT * INTO personal FROM scc."VehicleMaintenanceSchedule" WHERE "vehicleId"=p_vehicle AND "periodId"=pid AND "taskId"=target_task FOR UPDATE;
   IF FOUND AND personal."personalPlanRequestId"=plan_req THEN
    IF personal."personalPlanDigest" IS DISTINCT FROM plan_hash THEN RAISE EXCEPTION 'conflicting plan replay' USING ERRCODE='22023';END IF;
    replayed:=true;
   ELSE
    IF coalesce(personal."personalPlanRevision",0)<>expected_revision THEN RAISE EXCEPTION 'stale plan revision' USING ERRCODE='22023';END IF;
    INSERT INTO scc."VehicleMaintenanceSchedule"(id,"vehicleId","periodId","taskId","calculationVersion","computedAt","updatedAt","personalKmInterval","personalMonthInterval","personalNextKm","personalNextDate","personalPlanRevision","personalPlanRequestId","personalPlanDigest","personalPlanSetAt")
     VALUES(gen_random_uuid(),p_vehicle,pid,target_task,'a06-v2',statement_timestamp(),statement_timestamp(),plan_km,plan_month,next_km,next_date,expected_revision+1,plan_req,plan_hash,statement_timestamp())
     ON CONFLICT("vehicleId","periodId","taskId") DO UPDATE SET "personalKmInterval"=excluded."personalKmInterval","personalMonthInterval"=excluded."personalMonthInterval","personalNextKm"=excluded."personalNextKm","personalNextDate"=excluded."personalNextDate","personalPlanRevision"=excluded."personalPlanRevision","personalPlanRequestId"=excluded."personalPlanRequestId","personalPlanDigest"=excluded."personalPlanDigest","personalPlanSetAt"=excluded."personalPlanSetAt","updatedAt"=excluded."updatedAt";
   END IF;
  EXCEPTION WHEN data_exception OR check_violation OR unique_violation THEN RETURN jsonb_build_object('status','invalid');END;
 END IF;
 IF op='record' THEN
  IF coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'type','') NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','OTHER') THEN RETURN jsonb_build_object('status','invalid');END IF;
  doc_id:=(p_payload->>'requestId')::uuid;doc_type:=(p_payload->>'type')::scc."VehicleComplianceType";
  payload_hash:=encode(sha256(convert_to(p_payload::text||coalesce(p_link::text,''),'UTF8')),'hex');
  -- Native id and payload hash keep a retry identical, including a linked payment.
  SELECT * INTO old_doc FROM scc."VehicleDocumentExpiry" WHERE id=doc_id;
  IF FOUND THEN
   IF old_doc."vehicleId"<>p_vehicle OR old_doc."periodId"<>pid OR old_doc."recordedById" IS DISTINCT FROM u OR old_doc."requestDigest" IS DISTINCT FROM payload_hash THEN RETURN jsonb_build_object('status','invalid');END IF;
   replayed:=true;
  ELSE
   BEGIN
    IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('expiresOn','effectiveFrom','eventDate','paidOn') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~date_pattern) THEN RAISE EXCEPTION 'invalid date' USING ERRCODE='22023';END IF;
    expiry:=(p_payload->>'expiresOn')::date;effective:=(p_payload->>'effectiveFrom')::date;event_date:=(p_payload->>'eventDate')::date;
    IF expiry<'1900-01-01'::date OR effective<'1900-01-01'::date OR event_date<'1900-01-01'::date OR event_date>today OR effective>expiry THEN RAISE EXCEPTION 'invalid validity' USING ERRCODE='22023';END IF;
    IF EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid) AND (effective<(started AT TIME ZONE 'Asia/Bangkok')::date OR event_date<(started AT TIME ZONE 'Asia/Bangkok')::date) THEN RAISE EXCEPTION 'prior period' USING ERRCODE='22023';END IF;
    note_text:=nullif(btrim(p_payload->>'note'),'');provider:=CASE WHEN p_link IS NOT NULL THEN provider_name ELSE nullif(btrim(p_payload->>'provider'),'') END;plan:=nullif(btrim(p_payload->>'plan'),'');
    IF length(provider)>240 OR length(plan)>240 THEN RAISE EXCEPTION 'invalid provider' USING ERRCODE='22023';END IF;
    IF p_payload->>'supersedesId' IS NOT NULL THEN
     IF p_payload->>'supersedesId'!~*uuid_pattern THEN RAISE EXCEPTION 'invalid renewal' USING ERRCODE='22023';END IF;prev:=(p_payload->>'supersedesId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d.id=prev AND d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.type=doc_type AND d.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id)) THEN RAISE EXCEPTION 'invalid renewal target' USING ERRCODE='22023';END IF;
    END IF;
    -- A provider may record a first known fact or explicitly supersede its own current fact only.
    IF p_link IS NOT NULL AND ((prev IS NULL AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.type=doc_type AND d.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id))) OR (prev IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d.id=prev AND d."providerLinkId"=p_link))) THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF p_payload->>'taxYear' IS NOT NULL THEN IF doc_type<>'ROAD_TAX' OR p_payload->>'taxYear'!~'^[0-9]{4}$' THEN RAISE EXCEPTION 'invalid tax year' USING ERRCODE='22023';END IF;tax_year:=(p_payload->>'taxYear')::int;IF tax_year NOT BETWEEN 1900 AND 2200 THEN RAISE EXCEPTION 'invalid tax year' USING ERRCODE='22023';END IF;END IF;
    IF p_payload->>'outcome' IS NOT NULL THEN IF doc_type<>'INSPECTION' OR p_payload->>'outcome' NOT IN ('UNKNOWN','PASSED','FAILED') THEN RAISE EXCEPTION 'invalid outcome' USING ERRCODE='22023';END IF;outcome:=(p_payload->>'outcome')::scc."VehicleInspectionOutcome";END IF;
    IF plan IS NOT NULL AND doc_type NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') THEN RAISE EXCEPTION 'invalid plan' USING ERRCODE='22023';END IF;
    IF event_date IS NOT NULL AND doc_type NOT IN ('ROAD_TAX','INSPECTION') THEN RAISE EXCEPTION 'invalid event date' USING ERRCODE='22023';END IF;
    IF doc_type NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') AND (p_payload->>'insuredAmount' IS NOT NULL OR p_payload->>'deductible' IS NOT NULL OR p_payload->>'coverageNotes' IS NOT NULL) THEN RAISE EXCEPTION 'insurance details not applicable' USING ERRCODE='22023';END IF;
    IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('insuredAmount','deductible') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~'^[0-9]{1,16}([.][0-9]{1,2})?$') THEN RAISE EXCEPTION 'invalid coverage amount' USING ERRCODE='22023';END IF;
    insured:=(p_payload->>'insuredAmount')::numeric;deductible_value:=(p_payload->>'deductible')::numeric;
    INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","effectiveFrom","recordedById","supersedesId",note,"requestDigest","providerLinkId","updatedAt") VALUES(doc_id,p_vehicle,pid,doc_type,expiry,effective,u,prev,note_text,payload_hash,p_link,statement_timestamp());
    IF doc_type='ROAD_TAX' THEN INSERT INTO scc."VehicleTaxRecord"(id,"vehicleId","periodId","expiryId","paidOn","taxYear","officeName","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,event_date,tax_year,provider,statement_timestamp());
    ELSIF doc_type IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') THEN INSERT INTO scc."VehicleInsurancePolicy"(id,"vehicleId","periodId","expiryId",type,"providerNameSnapshot","planName","insuredAmount",deductible,currency,"coverageNotes","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,doc_type,provider,plan,insured,deductible_value,CASE WHEN insured IS NOT NULL OR deductible_value IS NOT NULL THEN 'THB' ELSE NULL END,nullif(btrim(p_payload->>'coverageNotes'),''),statement_timestamp());
    ELSIF doc_type='INSPECTION' THEN INSERT INTO scc."VehicleInspectionRecord"(id,"vehicleId","periodId","expiryId","inspectedOn",outcome,"stationName","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,event_date,coalesce(outcome,'UNKNOWN'),provider,statement_timestamp());END IF;
    amount_text:=p_payload->>'amount';
    category_code:=CASE doc_type WHEN 'ROAD_TAX' THEN 'VEHICLE_TAX' WHEN 'COMPULSORY_INSURANCE' THEN 'COMPULSORY_INSURANCE' WHEN 'VOLUNTARY_INSURANCE' THEN 'VOLUNTARY_INSURANCE' WHEN 'INSPECTION' THEN 'INSPECTION' END;
    IF p_payload->>'existingExpenseId' IS NOT NULL THEN
     IF amount_text IS NOT NULL OR p_payload->>'paidOn' IS NOT NULL OR coalesce(p_payload->>'existingExpenseId','')!~*uuid_pattern OR category_code IS NULL THEN RAISE EXCEPTION 'invalid adoption' USING ERRCODE='22023';END IF;
     payment_id:=(p_payload->>'existingExpenseId')::uuid;
     SELECT e.* INTO existing_payment FROM scc."Expense" e JOIN scc."ExpenseCategory" c ON c.id=e."categoryId" WHERE e.id=payment_id AND e."vehicleId"=p_vehicle AND e."periodId"=pid AND e."recordedById"=u AND e.status='ACTIVE' AND e.kind='GENERAL' AND e.currency='THB' AND c.code=category_code FOR UPDATE OF e;
     IF NOT FOUND THEN RAISE EXCEPTION 'ineligible adoption' USING ERRCODE='22023';END IF;
     UPDATE scc."Expense" SET kind='COMPLIANCE',"updatedAt"=statement_timestamp() WHERE id=payment_id;
     INSERT INTO scc."VehicleComplianceExpense"(id,"vehicleId","periodId","expiryId","expenseId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,payment_id,statement_timestamp());
     SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;SET CONSTRAINTS scc.expense_detail_required DEFERRED;
    ELSIF amount_text IS NOT NULL THEN
     -- New recorded payment only; no auto-link or reclassification of an existing expense.
     IF amount_text!~'^[0-9]{1,16}([.][0-9]{1,2})?$' OR amount_text::numeric<=0 OR doc_type='OTHER' THEN RAISE EXCEPTION 'invalid payment' USING ERRCODE='22023';END IF;
     -- Payment date is an explicitly entered fact, not inferred from expiry/inspection.
     IF p_payload->>'paidOn' IS NULL OR (p_payload->>'paidOn')::date>today OR (p_payload->>'paidOn')::date<'1900-01-01'::date OR ((p_payload->>'paidOn')::date<(started AT TIME ZONE 'Asia/Bangkok')::date AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RAISE EXCEPTION 'invalid paid date' USING ERRCODE='22023';END IF;
     payment_time:=((p_payload->>'paidOn')::date::timestamp AT TIME ZONE 'Asia/Bangkok');
     category_code:=CASE doc_type WHEN 'ROAD_TAX' THEN 'VEHICLE_TAX' WHEN 'COMPULSORY_INSURANCE' THEN 'COMPULSORY_INSURANCE' WHEN 'VOLUNTARY_INSURANCE' THEN 'VOLUNTARY_INSURANCE' WHEN 'INSPECTION' THEN 'INSPECTION' END;
     SELECT id INTO category_id FROM scc."ExpenseCategory" WHERE code=category_code AND status='ACTIVE';IF NOT FOUND THEN RAISE EXCEPTION 'category unavailable' USING ERRCODE='22023';END IF;
     payment_id:=md5('a06:payment:'||doc_id::text)::uuid;payment_amount:=amount_text::numeric;
     INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt") VALUES(payment_id,p_vehicle,pid,category_id,payment_time,payment_amount,'THB','COMPLIANCE',note_text,u,'a06:payment:'||doc_id::text,statement_timestamp());
     INSERT INTO scc."VehicleComplianceExpense"(id,"vehicleId","periodId","expiryId","expenseId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,payment_id,statement_timestamp());
     SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;SET CONSTRAINTS scc.expense_detail_required DEFERRED;
    ELSIF p_payload->>'paidOn' IS NOT NULL THEN RAISE EXCEPTION 'payment amount required' USING ERRCODE='22023';END IF;
   EXCEPTION WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR numeric_value_out_of_range OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','invalid');END;
  END IF;
 END IF;
 IF p_link IS NOT NULL THEN
  IF NOT replayed THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_COMPLIANCE','VehicleDocumentExpiry',doc_id::text,statement_timestamp(),statement_timestamp(),jsonb_build_object('linkId',p_link)); END IF;
  RETURN jsonb_build_object('status','ready','recordId',doc_id,'replayed',replayed);
 END IF;
 -- Exact catalog variant plus qualified variant evidence. Do not guess by entered strings.
 SELECT v."variantId" INTO variant_id FROM scc."Vehicle" v JOIN scc."VehicleVariant" vv ON vv.id=v."variantId" AND vv.status='ACTIVE' JOIN scc."EvidenceSource" ev ON ev.id=vv."evidenceId" AND ev."reviewStatus"='VERIFIED' AND length(btrim(ev.reference))>0 AND ev."observedAt"<=statement_timestamp() WHERE v.id=p_vehicle;
 SELECT o.* INTO latest_odo FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt"<=statement_timestamp() AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED') ORDER BY o."occurredAt" DESC,o.id DESC LIMIT 1;
 FOR task_row IN SELECT * FROM scc."MaintenanceTask" WHERE status='ACTIVE' ORDER BY code LOOP
  SELECT * INTO personal FROM scc."VehicleMaintenanceSchedule" WHERE "vehicleId"=p_vehicle AND "periodId"=pid AND "taskId"=task_row.id;
  personal_mode:=CASE WHEN personal."personalKmInterval" IS NOT NULL OR personal."personalMonthInterval" IS NOT NULL THEN 'INTERVAL' WHEN personal."personalNextKm" IS NOT NULL OR personal."personalNextDate" IS NOT NULL THEN 'TARGET' ELSE 'NONE' END;
  rule_row:=NULL;last_service:=NULL;anchor_odo:=NULL;anchor_km:=NULL;safe_km:=NULL;reason:=NULL;
  SELECT count(*) INTO rule_count FROM scc."MaintenanceRule" r JOIN scc."MaintenanceRuleApplicability" a ON a."ruleId"=r.id AND a."variantId"=variant_id JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" AND e."reviewStatus"='VERIFIED' AND length(btrim(e.reference))>0 AND e."observedAt"<=statement_timestamp() WHERE r."taskId"=task_row.id AND r.status='ACTIVE' AND (r."effectiveFrom" IS NULL OR r."effectiveFrom"<=today) AND (r."effectiveTo" IS NULL OR r."effectiveTo">=today);
  IF rule_count=1 THEN SELECT r.* INTO rule_row FROM scc."MaintenanceRule" r JOIN scc."MaintenanceRuleApplicability" a ON a."ruleId"=r.id AND a."variantId"=variant_id JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" AND e."reviewStatus"='VERIFIED' AND length(btrim(e.reference))>0 AND e."observedAt"<=statement_timestamp() WHERE r."taskId"=task_row.id AND r.status='ACTIVE' AND (r."effectiveFrom" IS NULL OR r."effectiveFrom"<=today) AND (r."effectiveTo" IS NULL OR r."effectiveTo">=today);END IF;
  SELECT s.* INTO last_service FROM scc."ServiceRecord" s JOIN scc."ServiceTaskCompletion" t ON t."serviceRecordId"=s.id AND t."taskId"=task_row.id WHERE s."vehicleId"=p_vehicle AND s."periodId"=pid AND s.status='ACTIVE' AND s."performedAt"<=statement_timestamp() ORDER BY s."performedAt" DESC,s.id DESC LIMIT 1;
  IF last_service."odometerRecordId" IS NOT NULL THEN
   SELECT o.* INTO anchor_odo FROM scc."OdometerRecord" o WHERE o.id=last_service."odometerRecordId" AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt"=last_service."performedAt" AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED');
   IF anchor_odo.id IS NOT NULL AND latest_odo.id IS NOT NULL AND latest_odo."occurredAt">=anchor_odo."occurredAt" AND NOT EXISTS(
     SELECT 1 FROM (SELECT o."valueKm",o."resetReason",lag(o."valueKm") OVER(ORDER BY o."occurredAt",o.id) prior_km,lag(o."occurredAt") OVER(ORDER BY o."occurredAt",o.id) prior_time,o."occurredAt" FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt" BETWEEN anchor_odo."occurredAt" AND latest_odo."occurredAt" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED')) z WHERE z."resetReason" IS NOT NULL OR z."valueKm"<z.prior_km OR (z."occurredAt"=z.prior_time AND z."valueKm"<>z.prior_km)) THEN anchor_km:=anchor_odo."valueKm";safe_km:=latest_odo."valueKm";END IF;
  END IF;
  assessment:=scc.maintenance_assess(rule_row."triggerType",(last_service."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,rule_row."kmInterval",rule_row."monthInterval",today);
  reason:=CASE WHEN variant_id IS NULL THEN 'VARIANT_UNKNOWN' WHEN rule_count=0 THEN 'NO_VERIFIED_RULE' WHEN rule_count>1 THEN 'AMBIGUOUS_RULE' WHEN rule_row."triggerType"='CONDITION' THEN 'CONDITION_CHECK' WHEN last_service.id IS NULL THEN 'NO_CONFIRMED_COMPLETION' WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'EVIDENCE_BASED' END;
  IF personal_mode='INTERVAL' THEN
   plan_trigger:=CASE WHEN personal."personalKmInterval" IS NOT NULL AND personal."personalMonthInterval" IS NOT NULL THEN 'EITHER'::scc."MaintenanceTrigger" WHEN personal."personalKmInterval" IS NOT NULL THEN 'DISTANCE'::scc."MaintenanceTrigger" ELSE 'TIME'::scc."MaintenanceTrigger" END;
   assessment:=scc.maintenance_assess(plan_trigger,(last_service."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,personal."personalKmInterval",personal."personalMonthInterval",today);
   reason:=CASE WHEN last_service.id IS NULL THEN 'NO_CONFIRMED_COMPLETION' WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'PERSONAL_PLAN' END;
  ELSIF personal_mode='TARGET' THEN
   current_actual:=NULL;
   IF latest_odo.id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt"<=statement_timestamp() AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED') AND ((o."occurredAt"=latest_odo."occurredAt" AND o."valueKm"<>latest_odo."valueKm") OR (o."occurredAt">=personal."personalPlanSetAt" AND (o."resetReason" IS NOT NULL OR o."correctionOfId" IS NOT NULL)))) THEN current_actual:=latest_odo."valueKm";END IF;
   plan_missing:=personal."personalNextKm" IS NOT NULL AND current_actual IS NULL;
   plan_state:=CASE WHEN personal."personalNextDate"<=today OR personal."personalNextKm"<=current_actual THEN 'DUE' WHEN plan_missing THEN 'UNKNOWN' WHEN personal."personalNextDate"<=today+30 OR personal."personalNextKm"::bigint-current_actual<=500 THEN 'DUE_SOON' ELSE 'NOT_DUE' END;
   assessment:=jsonb_build_object('state',plan_state,'dueDate',personal."personalNextDate",'dueKm',personal."personalNextKm");safe_km:=current_actual;
   reason:=CASE WHEN plan_state='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'PERSONAL_TARGET' END;
  END IF;
  IF scope_role='OWNER' THEN
  INSERT INTO scc."VehicleMaintenanceSchedule"(id,"vehicleId","periodId","taskId","ruleId","lastServiceRecordId","lastOdometerRecordId","dueDate","dueKm",state,"calculationVersion","computedAt","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,task_row.id,CASE WHEN personal_mode='NONE' THEN rule_row.id ELSE NULL END,CASE WHEN personal_mode='TARGET' THEN NULL ELSE last_service.id END,CASE WHEN safe_km IS NOT NULL THEN latest_odo.id ELSE NULL END,(assessment->>'dueDate')::date,(assessment->>'dueKm')::int,(assessment->>'state')::scc."MaintenanceState",'a06-v2',statement_timestamp(),statement_timestamp())
  ON CONFLICT("vehicleId","periodId","taskId") DO UPDATE SET "ruleId"=excluded."ruleId","lastServiceRecordId"=excluded."lastServiceRecordId","lastOdometerRecordId"=excluded."lastOdometerRecordId","dueDate"=excluded."dueDate","dueKm"=excluded."dueKm",state=excluded.state,"calculationVersion"=excluded."calculationVersion","computedAt"=excluded."computedAt","updatedAt"=excluded."updatedAt";
  END IF;
  items:=items||jsonb_build_array(assessment||jsonb_build_object('code',task_row.code,'name',task_row.name,'reason',reason,'lastServiceAt',last_service."performedAt",'actualKm',safe_km,'actualAt',CASE WHEN safe_km IS NOT NULL THEN latest_odo."occurredAt" ELSE NULL END,'planMode',personal_mode,'planRevision',coalesce(personal."personalPlanRevision",0),'personalKmInterval',personal."personalKmInterval",'personalMonthInterval',personal."personalMonthInterval",'personalNextKm',personal."personalNextKm",'personalNextDate',personal."personalNextDate",'ruleRevision',rule_row.revision,'trigger',rule_row."triggerType",'conditionNotes',rule_row."conditionNotes",'evidence',(SELECT jsonb_build_object('title',e.title,'publisher',e.publisher,'reference',e.reference,'version',e.version) FROM scc."EvidenceSource" e WHERE e.id=rule_row."evidenceId")));
 END LOOP;
 IF scope_role<>'OWNER' THEN
  -- Explicit field projection, no raw insurance/policy/warranty/receipt data or plan mutation.
  SELECT coalesce(jsonb_agg(jsonb_build_object('code',x->>'code','name',x->>'name','state',x->>'state','dueDate',x->'dueDate','dueKm',x->'dueKm') ORDER BY x->>'code'),'[]'::jsonb) INTO items FROM jsonb_array_elements(items) x;
  SELECT coalesce(jsonb_agg(jsonb_build_object('type',d.type,'expiresOn',d."expiresOn",'state',CASE WHEN d."expiresOn" IS NULL THEN 'UNKNOWN' WHEN d."expiresOn"<today THEN 'EXPIRED' WHEN d."effectiveFrom">today THEN 'FUTURE' WHEN d."expiresOn"<=today+30 THEN 'EXPIRING' ELSE 'CURRENT' END) ORDER BY d.type,d."expiresOn"),'[]'::jsonb) INTO doc_rows
  FROM scc."VehicleDocumentExpiry" d WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.status='ACTIVE' AND d.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id AND n.status='ACTIVE');
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'asOf',today,'variantKnown',variant_id IS NOT NULL,'items',items,'documents',doc_rows,'warranties','[]'::jsonb,'eligible','[]'::jsonb,'replayed',false);
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'type',d.type,'expiresOn',d."expiresOn",'effectiveFrom',d."effectiveFrom",'supersedesId',d."supersedesId",'superseded',EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id),'note',d.note,'state',CASE WHEN d."expiresOn"<today THEN 'EXPIRED' WHEN d."effectiveFrom">today THEN 'FUTURE' WHEN d."expiresOn" IS NULL THEN 'UNKNOWN' WHEN d."expiresOn"<=today+30 THEN 'EXPIRING' ELSE 'CURRENT' END,'provider',coalesce(t."officeName",i."providerNameSnapshot",x."stationName"),'eventDate',coalesce(t."paidOn",x."inspectedOn"),'taxYear',t."taxYear",'plan',i."planName",'insuredAmount',i."insuredAmount"::text,'deductible',i.deductible::text,'coverageNotes',i."coverageNotes",'outcome',x.outcome,'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('amount',e.amount::text,'paidOn',(e."occurredAt" AT TIME ZONE 'Asia/Bangkok')::date,'currency',e.currency)) FROM scc."VehicleComplianceExpense" ce JOIN scc."Expense" e ON e.id=ce."expenseId" WHERE ce."expiryId"=d.id AND e.status='ACTIVE'),'[]'::jsonb)) ORDER BY d."createdAt" DESC,d.id),'[]'::jsonb) INTO doc_rows
 FROM (SELECT * FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=p_vehicle AND "periodId"=pid AND status='ACTIVE' ORDER BY "createdAt" DESC,id LIMIT 200) d LEFT JOIN scc."VehicleTaxRecord" t ON t."expiryId"=d.id LEFT JOIN scc."VehicleInsurancePolicy" i ON i."expiryId"=d.id LEFT JOIN scc."VehicleInspectionRecord" x ON x."expiryId"=d.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('work',s."workType",'endsOn',w."endsOn",'startsOn',w."startsOn",'terms',w.terms,'line',l.description) ORDER BY w."endsOn" NULLS LAST),'[]'::jsonb) INTO warranty_rows FROM scc."Warranty" w LEFT JOIN scc."ServiceLine" l ON l.id=w."serviceLineId" JOIN scc."ServiceRecord" s ON s.id=coalesce(w."serviceRecordId",l."serviceRecordId") WHERE s."vehicleId"=p_vehicle AND s."periodId"=pid AND s.status='ACTIVE';
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'category',e.code,'name',e.name,'amount',e.amount::text,'paidOn',(e."occurredAt" AT TIME ZONE 'Asia/Bangkok')::date,'note',e.note) ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible FROM (SELECT ex.*,c.code,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId" WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'asOf',today,'variantKnown',variant_id IS NOT NULL,'items',items,'documents',doc_rows,'warranties',warranty_rows,'eligible',eligible,'replayed',replayed);
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_maintenance_core(uuid,uuid,uuid,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE OR REPLACE FUNCTION scc.personal_maintenance(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $wrapper$
 SELECT scc.a16_maintenance_core(p_subject,p_session,p_vehicle,p_payload,NULL::uuid)
$wrapper$;
REVOKE ALL ON FUNCTION scc.personal_maintenance(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.personal_maintenance(uuid,uuid,uuid,jsonb) TO scc_app_login;

CREATE FUNCTION scc.a16_partner_write(p_subject uuid,p_session uuid,p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $write$
DECLARE lid uuid; vid uuid; action text;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','linkId','details')) OR coalesce(p->>'linkId','')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p->'details') IS DISTINCT FROM 'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 lid:=(p->>'linkId')::uuid;action:=p->>'action';
 SELECT "vehicleId" INTO vid FROM scc."ProviderVehicleLink" WHERE id=lid;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF action='service' THEN RETURN scc.a16_services_core(p_subject,p_session,vid,p->'details',lid);
 ELSIF action='compliance' THEN RETURN scc.a16_maintenance_core(p_subject,p_session,vid,p->'details',lid);
 ELSE RETURN jsonb_build_object('status','invalid'); END IF;
END $write$;
REVOKE ALL ON FUNCTION scc.a16_partner_write(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_partner_write(uuid,uuid,jsonb) TO scc_app_login;


-- Provisional intake is not canonical vehicle ownership. Recipient binding is explicit and verified.
CREATE FUNCTION scc.a16_intake(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $intake$
DECLARE u uuid; pr uuid; iid uuid; target uuid; v uuid; pid uuid; owner_g uuid; partner uuid; x scc."ProviderVehicleIntake"%ROWTYPE; sp_name text; act text; t timestamptz; a jsonb; r jsonb; mk text; md text; yr int; grp text; insurance date; compulsory date; tax date; cats scc."ProviderReadCategory"[]; dr record; doc_id uuid; link_id uuid; import_dates boolean; provider_ok boolean; existing_link uuid; selected uuid; cursor_id uuid; proposal jsonb; proposal_id uuid; performed timestamptz; work_text text; part_text text; task_text text; line_items jsonb; import_services boolean; location_id uuid; service_id uuid; existing_state scc."MembershipStatus"; query_text text;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('draft','list','inbox','invite','cancel','decline','claim','addService') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE act WHEN 'draft' THEN ARRAY['action','providerId','intakeId','make','model','modelYear','customerGroup','insuranceExpiresOn','compulsoryExpiresOn','taxExpiresOn'] WHEN 'list' THEN ARRAY['action','providerId','after','query'] WHEN 'addService' THEN ARRAY['action','intakeId','proposalId','performedAt','workType','part','task'] WHEN 'inbox' THEN ARRAY['action'] WHEN 'invite' THEN ARRAY['action','intakeId','recipientCode'] WHEN 'claim' THEN ARRAY['action','intakeId','vehicleId','newVehicle','importDates','categories','importServices'] ELSE ARRAY['action','intakeId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 IF act='inbox' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'providerName',sp.name,'make',i.make,'model',i.model,'modelYear',i."modelYear",'insuranceExpiresOn',i."insuranceExpiresOn",'compulsoryExpiresOn',i."compulsoryExpiresOn",'taxExpiresOn',i."taxExpiresOn",'serviceProposals',i."serviceProposals",'expiresAt',i."expiresAt") ORDER BY i."createdAt" DESC,i.id),'[]'::jsonb) INTO a
  FROM (SELECT * FROM scc."ProviderVehicleIntake" WHERE "recipientId"=u AND state='INVITED' AND "expiresAt">t ORDER BY "createdAt" DESC,id LIMIT 201) i
  JOIN scc."ServiceProvider" sp ON sp.id=i."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  IF jsonb_array_length(a)>200 THEN RETURN jsonb_build_object('status','limit'); END IF;
  RETURN jsonb_build_object('status','ready','intakes',a,'accountCode',u);
 END IF;
 IF act IN ('draft','list') THEN
  IF coalesce(p->>'providerId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;pr:=(p->>'providerId')::uuid;
 ELSE
  IF coalesce(p->>'intakeId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;iid:=(p->>'intakeId')::uuid;
  SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;pr:=x."providerId";
 END IF;
 SELECT pg."createdById",sp.name INTO partner,sp_name FROM scc."ServiceProvider" sp
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION'
 JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=pg."createdById" AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL
 JOIN scc."AppUser" pa ON pa.id=pg."createdById" AND pa.status='ACTIVE' AND pa."authSubject" IS NOT NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,pg,pm,pa;
 provider_ok:=FOUND AND partner=u;
 IF act IN ('draft','list','invite','cancel','addService') AND NOT provider_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act IN ('claim','decline') AND (x."recipientId" IS DISTINCT FROM u OR partner IS NULL OR partner=u) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='list' THEN
  IF p ? 'query' AND (jsonb_typeof(p->'query') NOT IN ('string','null') OR length(p->>'query')>120 OR p->>'query'~'[[:cntrl:]]') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  query_text:=nullif(lower(btrim(p->>'query')),'');
  IF p->>'after' IS NOT NULL THEN IF p->>'after'!~*pat THEN RETURN jsonb_build_object('status','invalid');END IF;cursor_id:=(p->>'after')::uuid;END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'make',i.make,'model',i.model,'modelYear',i."modelYear",'customerGroup',i."customerGroup",'state',CASE WHEN i.state='INVITED' AND i."expiresAt"<=t THEN 'EXPIRED' ELSE i.state::text END,'insuranceExpiresOn',i."insuranceExpiresOn",'compulsoryExpiresOn',i."compulsoryExpiresOn",'taxExpiresOn',i."taxExpiresOn",'serviceProposals',i."serviceProposals") ORDER BY i.id),'[]'::jsonb),(array_agg(i.id ORDER BY i.id DESC))[1] INTO a,selected
  FROM (SELECT * FROM scc."ProviderVehicleIntake" WHERE "providerId"=pr AND state IN ('DRAFT','INVITED') AND (cursor_id IS NULL OR id>cursor_id) AND (query_text IS NULL OR strpos(lower(concat_ws(' ',make,model,"modelYear"::text,"customerGroup")),query_text)>0) ORDER BY id LIMIT 100) i;
  RETURN jsonb_build_object('status','ready','intakes',a,'next',CASE WHEN jsonb_array_length(a)=100 THEN selected END);
 END IF;
 IF act='draft' THEN
  IF coalesce(p->>'intakeId','')!~*pat OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('make','model','customerGroup') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR (p->>'modelYear' IS NOT NULL AND (p->>'modelYear'!~'^[0-9]{4}$' OR jsonb_typeof(p->'modelYear')<>'number')) OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('insuranceExpiresOn','compulsoryExpiresOn','taxExpiresOn') AND j.value<>'null'::jsonb AND (jsonb_typeof(j.value)<>'string' OR j.value#>>'{}'!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  iid:=(p->>'intakeId')::uuid;mk:=nullif(btrim(p->>'make'),'');md:=nullif(btrim(p->>'model'),'');grp:=nullif(btrim(p->>'customerGroup'),'');
  IF mk IS NULL AND md IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  BEGIN yr:=(p->>'modelYear')::int;insurance:=(p->>'insuranceExpiresOn')::date;compulsory:=(p->>'compulsoryExpiresOn')::date;tax:=(p->>'taxExpiresOn')::date;
  EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN jsonb_build_object('status','invalid'); END;
  IF yr NOT BETWEEN 1900 AND 2200 OR insurance<'1900-01-01' OR compulsory<'1900-01-01' OR tax<'1900-01-01' THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid FOR UPDATE;
  IF FOUND THEN
   IF x."providerId"=pr AND x."createdById"=u AND x.make IS NOT DISTINCT FROM mk AND x.model IS NOT DISTINCT FROM md AND x."modelYear" IS NOT DISTINCT FROM yr AND x."customerGroup" IS NOT DISTINCT FROM grp AND x."insuranceExpiresOn" IS NOT DISTINCT FROM insurance AND x."compulsoryExpiresOn" IS NOT DISTINCT FROM compulsory AND x."taxExpiresOn" IS NOT DISTINCT FROM tax THEN RETURN jsonb_build_object('status','ready','id',iid,'state',x.state); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  INSERT INTO scc."ProviderVehicleIntake"(id,"providerId","createdById",make,model,"modelYear","customerGroup","insuranceExpiresOn","compulsoryExpiresOn","taxExpiresOn","updatedAt") VALUES(iid,pr,u,mk,md,yr,grp,insurance,compulsory,tax,t);
 ELSIF act='addService' THEN
  -- Only the provider may append a bounded nonfinancial proposal before invitation.
  IF x.state<>'DRAFT' AND NOT (x.state='INVITED' AND x."expiresAt"<=t) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF coalesce(p->>'proposalId','')!~*pat OR coalesce(p->>'performedAt','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$' OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('workType','part','task') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>240 OR j.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  proposal_id:=(p->>'proposalId')::uuid;work_text:=nullif(btrim(p->>'workType'),'');part_text:=nullif(btrim(p->>'part'),'');task_text:=nullif(btrim(p->>'task'),'');
  BEGIN performed:=(p->>'performedAt')::timestamptz; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN jsonb_build_object('status','invalid'); END;
  IF work_text IS NULL OR performed<'1900-01-01' OR performed>t+interval '1 minute' OR (task_text IS NOT NULL AND task_text NOT IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  proposal:=jsonb_build_object('id',proposal_id,'performedAt',to_char(performed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType',work_text,'part',part_text,'task',task_text,'createdById',u);
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(x."serviceProposals") j WHERE j->>'id'=proposal_id::text) THEN
   IF x."serviceProposals" @> jsonb_build_array(proposal) THEN RETURN jsonb_build_object('status','ready','id',iid,'state',x.state); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  IF jsonb_array_length(x."serviceProposals")>=20 OR EXISTS(SELECT 1 FROM jsonb_array_elements(x."serviceProposals") j WHERE (j->>'performedAt')::timestamptz=performed AND lower(j->>'workType')=lower(work_text)) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."ProviderVehicleIntake" SET "serviceProposals"="serviceProposals"||jsonb_build_array(proposal),state='DRAFT',"recipientId"=NULL,"expiresAt"=NULL,"updatedAt"=t WHERE id=iid;
 ELSIF act='invite' THEN
  IF coalesce(p->>'recipientCode','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;target:=(p->>'recipientCode')::uuid;
  IF target=u OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=target AND status='ACTIVE' AND "authSubject" IS NOT NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF x.state='INVITED' AND x."recipientId"=target AND x."expiresAt">t THEN RETURN jsonb_build_object('status','ready','id',iid,'state','INVITED'); END IF;
  IF x.state<>'DRAFT' AND NOT (x.state='INVITED' AND x."expiresAt"<=t) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."ProviderVehicleIntake" SET state='INVITED',"recipientId"=target,"expiresAt"=t+interval '48 hours',"updatedAt"=t WHERE id=iid;
 ELSIF act IN ('cancel','decline') THEN
  IF x.state='CANCELLED' THEN RETURN jsonb_build_object('status','ready','id',iid,'state','CANCELLED'); END IF;
  IF x.state='CLAIMED' THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."ProviderVehicleIntake" SET state='CANCELLED',"updatedAt"=t WHERE id=iid;
 ELSE
  -- The verified recipient explicitly chooses an existing owned vehicle or creates one.
  -- No inferred match by registration/VIN, no provider-created personal ownership.
  IF jsonb_typeof(p->'newVehicle') IS DISTINCT FROM 'boolean' OR jsonb_typeof(p->'importDates') IS DISTINCT FROM 'boolean' OR (p->>'newVehicle'='true' AND p->>'vehicleId' IS NOT NULL) OR (p->>'newVehicle'='false' AND coalesce(p->>'vehicleId','')!~*pat) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  v:=CASE WHEN p->>'newVehicle'='true' THEN iid ELSE (p->>'vehicleId')::uuid END;
  IF p ? 'importServices' AND jsonb_typeof(p->'importServices') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  import_dates:=(p->>'importDates')::boolean;import_services:=coalesce((p->>'importServices')::boolean,false);
  IF x.state='CLAIMED' THEN
   IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" vv ON vv.id=l."vehicleId" JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."endedAt" IS NULL JOIN scc."Garage" ga ON ga.id=vv."garageId" AND ga."createdById"=u AND ga.kind='PERSONAL' WHERE l.id=x."linkId" AND l."vehicleId"=v AND op."garageId"=ga.id AND vv.status='ACTIVE') THEN RETURN jsonb_build_object('status','ready','id',iid,'state','CLAIMED','vehicleId',v); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  IF x.state<>'INVITED' OR x."expiresAt"<=t THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF NOT (p ? 'categories') OR jsonb_typeof(p->'categories')='null' THEN cats:=ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[];
  ELSE
   IF jsonb_typeof(p->'categories')<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF jsonb_array_length(p->'categories')>5 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'categories') j WHERE j NOT IN ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE') OR j IS NULL) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   SELECT coalesce(array_agg(DISTINCT j::scc."ProviderReadCategory" ORDER BY j::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO cats FROM jsonb_array_elements_text(p->'categories') j;
  END IF;
  BEGIN
   IF p->>'newVehicle'='true' THEN
    IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=v) THEN RAISE EXCEPTION 'duplicate id' USING ERRCODE='22023'; END IF;
    r:=scc.personal_garage(p_subject,p_session,'create',v,jsonb_strip_nulls(jsonb_build_object('make',x.make,'model',x.model,'modelYear',x."modelYear")));
    IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle admission' USING ERRCODE='22023'; END IF;
   END IF;
   SELECT ga.id,op.id INTO owner_g,pid FROM scc."Vehicle" vv JOIN scc."Garage" ga ON ga.id=vv."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=u
   JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
   JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=vv.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
   WHERE vv.id=v AND vv.status='ACTIVE' FOR UPDATE OF vv FOR SHARE OF op,gm,ga;
   IF NOT FOUND THEN RAISE EXCEPTION 'not current owner' USING ERRCODE='22023'; END IF;
   -- No silent replacement of an existing provider relationship or another party's policy.
   SELECT id,status INTO existing_link,existing_state FROM scc."ProviderVehicleLink" WHERE "providerId"=pr AND "vehicleId"=v AND "periodId"=pid AND status IN ('PENDING','ACTIVE') FOR UPDATE;
   IF FOUND THEN
    IF existing_state<>'ACTIVE' THEN RAISE EXCEPTION 'pending relationship: resolve first' USING ERRCODE='22023'; END IF;
    -- Never expand or replace previously granted access during claim.
    link_id:=existing_link;
   ELSE
    link_id:=gen_random_uuid();
    INSERT INTO scc."ProviderVehicleLink"(id,"providerId","vehicleId","periodId","invitedById",status,"ownerApprovedAt","providerAcceptedAt","expiresAt","readCategories","customRead","customerGroup","updatedAt") VALUES(link_id,pr,v,pid,x."createdById",'ACTIVE',t,x."updatedAt",x."expiresAt",cats,coalesce(jsonb_typeof(p->'categories')<>'null',false),x."customerGroup",t);
   END IF;
   IF import_dates THEN
    FOR dr IN SELECT * FROM (VALUES ('VOLUNTARY_INSURANCE'::scc."VehicleComplianceType",x."insuranceExpiresOn"),('COMPULSORY_INSURANCE'::scc."VehicleComplianceType",x."compulsoryExpiresOn"),('ROAD_TAX'::scc."VehicleComplianceType",x."taxExpiresOn")) d(typ,expiry) WHERE d.expiry IS NOT NULL LOOP
     IF EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v AND e."periodId"=pid AND e.type=dr.typ AND e.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id)) THEN
      -- Same value is already canonical; a different/unknown current value requires owner reconciliation.
      IF EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v AND e."periodId"=pid AND e.type=dr.typ AND e.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id) AND e."expiresOn" IS DISTINCT FROM dr.expiry) THEN RAISE EXCEPTION 'conflicting existing expiry' USING ERRCODE='22023'; END IF;
     ELSE
      doc_id:=md5('a16:intake:'||iid::text||':'||dr.typ::text)::uuid;
      r:=scc.personal_maintenance(p_subject,p_session,v,jsonb_build_object('action','record','requestId',doc_id::text,'type',dr.typ::text,'expiresOn',dr.expiry::text,'provider',sp_name));
      IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical expiry admission' USING ERRCODE='22023'; END IF;
      UPDATE scc."VehicleDocumentExpiry" SET "providerLinkId"=link_id WHERE id=doc_id AND "vehicleId"=v AND "periodId"=pid;
     END IF;
    END LOOP;
   END IF;
   IF import_services AND jsonb_array_length(x."serviceProposals")>0 THEN
    SELECT id INTO location_id FROM scc."ServiceLocation" WHERE "providerId"=pr AND status<>'RETIRED' ORDER BY id LIMIT 1 FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'provider location unavailable' USING ERRCODE='22023';END IF;
    FOR proposal IN SELECT value FROM jsonb_array_elements(x."serviceProposals") LOOP
     performed:=(proposal->>'performedAt')::timestamptz;
     -- Ambiguous matching historical service is not silently duplicated or overwritten.
     IF EXISTS(SELECT 1 FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=v AND sr."periodId"=pid AND sr.status='ACTIVE' AND (sr."performedAt" AT TIME ZONE 'Asia/Bangkok')::date=(performed AT TIME ZONE 'Asia/Bangkok')::date AND lower(btrim(sr."workType"))=lower(btrim(proposal->>'workType'))) THEN RAISE EXCEPTION 'potential duplicate service; owner reconciliation required' USING ERRCODE='22023';END IF;
     service_id:=md5('a16:intake:service:'||iid::text||':'||(proposal->>'id'))::uuid;
     line_items:=CASE WHEN proposal->>'part' IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_build_object('id',md5('a16:intake:part:'||service_id::text)::uuid,'type','PART','description',proposal->>'part')) END;
     r:=scc.personal_services(p_subject,p_session,v,jsonb_build_object('action','record','requestId',service_id::text,'performedAt',proposal->>'performedAt','workType',proposal->>'workType','provider',sp_name,'lines',line_items,'tasks',CASE WHEN proposal->>'task' IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(proposal->>'task') END));
     IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical service admission' USING ERRCODE='22023';END IF;
     UPDATE scc."ServiceRecord" SET "providerLocationId"=location_id WHERE id=service_id AND "vehicleId"=v AND "periodId"=pid;
     INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_INTAKE_SERVICE_ADOPT','ServiceRecord',service_id::text,t,t,jsonb_build_object('intakeId',iid,'proposalId',proposal->>'id','providerId',pr,'sourceActorId',proposal->>'createdById','linkId',link_id));
    END LOOP;
   END IF;
   UPDATE scc."ProviderVehicleIntake" SET state='CLAIMED',"linkId"=link_id,"claimedAt"=t,"serviceProposals"='[]'::jsonb,"updatedAt"=t WHERE id=iid;
  EXCEPTION WHEN invalid_parameter_value OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','conflict'); END;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_INTAKE_'||upper(act),'ProviderVehicleIntake',iid::text,t,t,jsonb_build_object('providerId',pr,'linkId',link_id));
 SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid;
 RETURN jsonb_build_object('status','ready','id',iid,'state',x.state,'vehicleId',CASE WHEN act='claim' THEN v END);
END $intake$;
REVOKE ALL ON FUNCTION scc.a16_intake(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_intake(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
