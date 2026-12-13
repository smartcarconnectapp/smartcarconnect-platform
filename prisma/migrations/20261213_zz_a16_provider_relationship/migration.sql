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
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'invite' THEN ARRAY['action','providerId','vehicleId','linkId','categories'] WHEN 'accept' THEN ARRAY['action','linkId','categories'] WHEN 'list' THEN ARRAY['action','vehicleId'] WHEN 'policy' THEN ARRAY['action','linkId','categories'] ELSE ARRAY['action','linkId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.id,'providerId',l."providerId",'name',sp.name,'state',CASE WHEN l.status='PENDING' AND l."expiresAt"<=clock_timestamp() THEN 'EXPIRED' WHEN l.status IN ('ACTIVE','PENDING') AND NOT EXISTS(SELECT 1 FROM scc."Garage" pg JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=pg."createdById" AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL JOIN scc."AppUser" pa ON pa.id=pg."createdById" AND pa.status='ACTIVE' AND pa."authSubject" IS NOT NULL WHERE pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED') THEN 'UNAVAILABLE' ELSE l.status::text END,'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END END,'categories',l."readCategories",'custom',l."customRead",'expiresAt',l."expiresAt") ORDER BY l."createdAt" DESC,l.id),'[]'::jsonb) INTO rows_out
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
  ELSE
   IF NOT owner_ok OR x.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF NOT (p ? 'categories') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   UPDATE scc."ProviderVehicleLink" SET "readCategories"=cats,"customRead"=jsonb_typeof(p->'categories')<>'null',"updatedAt"=t WHERE id=lid;
  END IF;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_'||upper(act),'ProviderVehicleLink',lid::text,t,t,jsonb_build_object('vehicleId',v,'periodId',pid,'providerId',pr));
 SELECT * INTO x FROM scc."ProviderVehicleLink" WHERE id=lid;
 RETURN jsonb_build_object('status','ready','id',lid,'state',x.status,'categories',x."readCategories",'custom',x."customRead");
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) TO scc_app_login;

-- Provider self-registration creates an organization context only, never a customer's garage.
-- DRAFT/UNVERIFIED stays private and conveys no regulated insurance authority.
CREATE FUNCTION scc.a16_partner_workspace(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pr uuid; g uuid; n text; act text; t timestamptz; a jsonb; cursor_id uuid; next_id uuid; records_out jsonb;
pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('register','workspaces','portfolio') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'register' THEN ARRAY['action','providerId','name'] WHEN 'portfolio' THEN ARRAY['action','providerId','after'] ELSE ARRAY['action'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
 IF p->>'after' IS NOT NULL THEN
  IF p->>'after' !~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;cursor_id:=(p->>'after')::uuid;
 END IF;
 -- Pagination by the relationship ID, not a copy of the vehicle table. No pending vehicle facts.
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.id),'[]'::jsonb),(array_agg(q.id ORDER BY q.id DESC))[1] INTO records_out,next_id
 FROM (
 SELECT l.id,jsonb_build_object('id',l.id,'state',l.status,'categories',l."readCategories",'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END ELSE NULL END,
 'vehicleId',CASE WHEN l.status='ACTIVE' THEN v.id END,
 'basic',CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN jsonb_build_object('make',coalesce(mk.name,v."enteredMake"),'model',coalesce(md.name,v."enteredModel"),'year',v."modelYear") END,
 'compliance',CASE WHEN l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('type',e.type,'expiresOn',e."expiresOn") ORDER BY e.type),'[]'::jsonb) FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) END,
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

COMMIT;
;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('register','workspaces','portfolio') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'register' THEN ARRAY['action','providerId','name'] WHEN 'portfolio' THEN ARRAY['action','providerId','after'] ELSE ARRAY['action'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
 IF p->>'after' IS NOT NULL THEN
  IF p->>'after' !~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;cursor_id:=(p->>'after')::uuid;
 END IF;
 -- Pagination by the relationship ID, not a copy of the vehicle table. No pending vehicle facts.
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.id),'[]'::jsonb),(array_agg(q.id ORDER BY q.id DESC))[1] INTO records_out,next_id
 FROM (
 SELECT l.id,jsonb_build_object('id',l.id,'state',l.status,'categories',l."readCategories",'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END ELSE NULL END,
 'vehicleId',CASE WHEN l.status='ACTIVE' THEN v.id END,
 'basic',CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN jsonb_build_object('make',coalesce(mk.name,v."enteredMake"),'model',coalesce(md.name,v."enteredModel"),'year',v."modelYear") END,
 'compliance',CASE WHEN l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('type',e.type,'expiresOn',e."expiresOn") ORDER BY e.type),'[]'::jsonb) FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) END,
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

COMMIT;
