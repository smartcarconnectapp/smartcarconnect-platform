-- Owner-initiated one-use service provider consent on the existing vehicle.
BEGIN;
CREATE TABLE scc."OwnerProviderShareLink" (
 "vehicleId" uuid PRIMARY KEY REFERENCES scc."Vehicle"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "periodId" uuid NOT NULL,
 "issuedById" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "tokenHash" text NOT NULL UNIQUE CHECK ("tokenHash" ~ '^[0-9a-f]{64}$'),
 "issuedAt" timestamptz(3) NOT NULL,
 "expiresAt" timestamptz(3) NOT NULL CHECK ("expiresAt">"issuedAt"),
 "revokedAt" timestamptz(3),
 "claimedAt" timestamptz(3),
 "claimedById" uuid REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "providerId" uuid REFERENCES scc."ServiceProvider"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "linkId" uuid REFERENCES scc."ProviderVehicleLink"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 FOREIGN KEY ("periodId","vehicleId") REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId") ON DELETE RESTRICT ON UPDATE RESTRICT,
 CHECK (("claimedAt" IS NULL AND "claimedById" IS NULL AND "providerId" IS NULL AND "linkId" IS NULL) OR ("claimedAt" IS NOT NULL AND "claimedById" IS NOT NULL AND "providerId" IS NOT NULL AND "linkId" IS NOT NULL AND "revokedAt" IS NULL))
);
ALTER TABLE scc."OwnerProviderShareLink" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."OwnerProviderShareLink" FORCE ROW LEVEL SECURITY;
CREATE POLICY owner_provider_share_migration ON scc."OwnerProviderShareLink" FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON TABLE scc."OwnerProviderShareLink" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.owner_provider_share_action(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; v uuid; own uuid; pid uuid; pr uuid; lid uuid; act text; token text; h text; t timestamptz; inv scc."OwnerProviderShareLink"%ROWTYPE; existing scc."ProviderVehicleLink"%ROWTYPE; providers jsonb; pname text; vehicle_name text; open_link boolean;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN '{"status":"invalid"}'; END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('providerShareStatus','providerShareIssue','providerShareRevoke','providerSharePreview','providerShareClaim') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE act WHEN 'providerShareClaim' THEN ARRAY['action','token','providerId'] WHEN 'providerSharePreview' THEN ARRAY['action','token'] ELSE ARRAY['action','vehicleId'] END)) THEN RETURN '{"status":"invalid"}'; END IF;
 IF act IN ('providerShareStatus','providerShareIssue','providerShareRevoke') THEN
  IF coalesce(p->>'vehicleId','')!~pat THEN RETURN '{"status":"invalid"}'; END IF; v:=(p->>'vehicleId')::uuid;
 ELSE
  token:=p->>'token'; IF coalesce(token,'')!~'^[0-9a-f]{64}$' THEN RETURN '{"status":"invalid"}'; END IF;
  h:=encode(sha256(convert_to(token,'UTF8')),'hex');
  SELECT "vehicleId" INTO v FROM scc."OwnerProviderShareLink" WHERE "tokenHash"=h; IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 -- The same organization/vehicle locks as the canonical provider link and fleet operations.
 PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."Vehicle" cv ON cv."garageId"=f."garageId" WHERE cv.id=v FOR UPDATE OF f;
 SELECT op.id,ga."createdById" INTO pid,own FROM scc."Vehicle" ve
 JOIN scc."Garage" ga ON ga.id=ve."garageId" AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById")
 JOIN scc."AppUser" a ON a.id=ga."createdById" AND a.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ve.id=v AND ve.status='ACTIVE' FOR UPDATE OF ve FOR SHARE OF op,ga,a;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO inv FROM scc."OwnerProviderShareLink" WHERE "vehicleId"=v FOR UPDATE;
 t:=date_trunc('milliseconds',clock_timestamp());
 open_link:=coalesce(inv."periodId"=pid AND inv."issuedById"=own AND inv."expiresAt">t AND inv."revokedAt" IS NULL AND inv."claimedAt" IS NULL,false);
 IF act IN ('providerShareStatus','providerShareIssue','providerShareRevoke') THEN
  IF own<>u THEN RETURN '{"status":"denied"}'; END IF;
  IF act='providerShareStatus' THEN RETURN jsonb_build_object('status','ready','open',open_link,'expiresAt',CASE WHEN open_link THEN inv."expiresAt" END); END IF;
  IF act='providerShareRevoke' THEN
   IF open_link THEN UPDATE scc."OwnerProviderShareLink" SET "revokedAt"=t WHERE "vehicleId"=v;
    INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'OWNER_PROVIDER_SHARE_REVOKE','Vehicle',v::text,t,t); END IF;
   RETURN '{"status":"ready","open":false}';
  END IF;
  token:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');h:=encode(sha256(convert_to(token,'UTF8')),'hex');
  INSERT INTO scc."OwnerProviderShareLink"("vehicleId","periodId","issuedById","tokenHash","issuedAt","expiresAt") VALUES(v,pid,u,h,t,t+interval '48 hours')
  ON CONFLICT ("vehicleId") DO UPDATE SET "periodId"=excluded."periodId","issuedById"=excluded."issuedById","tokenHash"=excluded."tokenHash","issuedAt"=excluded."issuedAt","expiresAt"=excluded."expiresAt","revokedAt"=NULL,"claimedAt"=NULL,"claimedById"=NULL,"providerId"=NULL,"linkId"=NULL;
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'OWNER_PROVIDER_SHARE_ISSUE','Vehicle',v::text,t,t);
  RETURN jsonb_build_object('status','ready','open',true,'token',token,'expiresAt',t+interval '48 hours');
 END IF;
 IF own=u OR inv."tokenHash" IS DISTINCT FROM h OR inv."periodId" IS DISTINCT FROM pid OR inv."issuedById" IS DISTINCT FROM own THEN RETURN '{"status":"denied"}'; END IF;
 IF NOT open_link AND inv."claimedById" IS DISTINCT FROM u THEN RETURN '{"status":"denied"}'; END IF;
 IF act='providerSharePreview' THEN
  -- Before acceptance only show the recipient's own eligible workspaces, never vehicle or owner data.
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'name',q.name) ORDER BY q.name,q.id),'[]'::jsonb) INTO providers FROM (
   SELECT sp.id,sp.name FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' AND g."createdById"=u
   JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
   WHERE sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' ORDER BY sp.name,sp.id LIMIT 101) q;
  IF jsonb_array_length(providers)>100 THEN RETURN '{"status":"limit"}'; END IF;
  IF inv."claimedAt" IS NOT NULL THEN
   IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l WHERE l.id=inv."linkId" AND l.status='ACTIVE') AND providers @> jsonb_build_array(jsonb_build_object('id',inv."providerId")) THEN
    RETURN jsonb_build_object('status','ready','state','CLAIMED','providerId',inv."providerId");
   END IF; RETURN '{"status":"denied"}';
  END IF;
  RETURN jsonb_build_object('status','ready','state','OPEN','providers',providers,'expiresAt',inv."expiresAt");
 END IF;
 IF coalesce(p->>'providerId','')!~pat THEN RETURN '{"status":"invalid"}'; END IF; pr:=(p->>'providerId')::uuid;
 SELECT sp.name INTO pname FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' AND g."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,g,gm;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF inv."claimedAt" IS NOT NULL THEN
  IF inv."claimedById"=u AND inv."providerId"=pr AND EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l WHERE l.id=inv."linkId" AND l.status='ACTIVE') THEN SELECT left(coalesce(nullif(ve.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,ve."enteredMake"),coalesce(md.name,ve."enteredModel"),ve."modelYear"::text),'')),120) INTO vehicle_name FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" ve ON ve.id=l."vehicleId" LEFT JOIN scc."VehicleMake" mk ON mk.id=ve."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=ve."modelId" WHERE l.id=coalesce(lid,inv."linkId") AND 'BASIC'=ANY(l."readCategories"); RETURN jsonb_build_object('status','ready','state','CLAIMED','providerId',pr,'providerName',pname,'vehicleName',vehicle_name); END IF;
  RETURN '{"status":"denied"}';
 END IF;
 IF NOT open_link OR inv."expiresAt"<=clock_timestamp() THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO existing FROM scc."ProviderVehicleLink" WHERE "providerId"=pr AND "vehicleId"=v AND "periodId"=pid AND status IN ('PENDING','ACTIVE') FOR UPDATE;
 IF FOUND THEN
  IF existing.status<>'ACTIVE' THEN RETURN '{"status":"conflict"}'; END IF;
  lid:=existing.id; -- Existing scope is never broadened by a new link.
 ELSE
  lid:=gen_random_uuid();
  INSERT INTO scc."ProviderVehicleLink"(id,"providerId","vehicleId","periodId","invitedById",status,"ownerApprovedAt","providerAcceptedAt","expiresAt","updatedAt","readCategories","customRead","ownerNameConsent")
  VALUES(lid,pr,v,pid,own,'ACTIVE',inv."issuedAt",t,inv."expiresAt",t,ARRAY['BASIC','COMPLIANCE']::scc."ProviderReadCategory"[],true,true);
 END IF;
 UPDATE scc."OwnerProviderShareLink" SET "claimedAt"=t,"claimedById"=u,"providerId"=pr,"linkId"=lid WHERE "vehicleId"=v;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'OWNER_PROVIDER_SHARE_CLAIM','ProviderVehicleLink',lid::text,t,t,jsonb_build_object('vehicleId',v,'periodId',pid,'providerId',pr,'ownerId',own));
 SELECT left(coalesce(nullif(ve.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,ve."enteredMake"),coalesce(md.name,ve."enteredModel"),ve."modelYear"::text),'')),120) INTO vehicle_name FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" ve ON ve.id=l."vehicleId" LEFT JOIN scc."VehicleMake" mk ON mk.id=ve."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=ve."modelId" WHERE l.id=coalesce(lid,inv."linkId") AND 'BASIC'=ANY(l."readCategories"); RETURN jsonb_build_object('status','ready','state','CLAIMED','providerId',pr,'providerName',pname,'vehicleName',vehicle_name);
END $fn$;
REVOKE ALL ON FUNCTION scc.owner_provider_share_action(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.owner_provider_share_action(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
