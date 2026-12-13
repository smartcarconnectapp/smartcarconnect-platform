
BEGIN;
-- Reuse M03 tables; no new vehicle, company, identity or ledger models.
ALTER TABLE scc."FleetMembership" ADD COLUMN "invitationId" uuid, ADD COLUMN "invitationExpiresAt" timestamptz(3);
ALTER TABLE scc."FleetMembership" ADD CONSTRAINT a17_pending_invitation CHECK (status<>'PENDING' OR ("invitationId" IS NOT NULL AND "invitationExpiresAt" IS NOT NULL AND "invitationExpiresAt">"joinedAt"));
CREATE FUNCTION scc.a17_fleet(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fleet$
DECLARE
 u uuid; org uuid; g uuid; vid uuid; pid uuid; target uuid; invite uuid; aid uuid; after_id uuid; mid uuid; role_now scc."FleetRole"; target_role scc."FleetRole"; m scc."FleetMembership"%ROWTYPE; a scc."FleetDriverAssignment"%ROWTYPE;
 act text; n text; mk text; md text; t timestamptz; assignment_end timestamptz; items jsonb; eligible jsonb; next_id uuid; chosen uuid; result_id uuid; allowed text[];
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action'; t:=date_trunc('milliseconds',clock_timestamp());
 allowed:=CASE act WHEN 'workspaces' THEN ARRAY['action'] WHEN 'register' THEN ARRAY['action','organizationId','name','existingGarageId'] WHEN 'invite' THEN ARRAY['action','organizationId','recipientCode','invitationId','role'] WHEN 'accept' THEN ARRAY['action','organizationId','invitationId'] WHEN 'decline' THEN ARRAY['action','organizationId','invitationId'] WHEN 'revoke' THEN ARRAY['action','organizationId','membershipId'] WHEN 'addVehicle' THEN ARRAY['action','organizationId','vehicleId','make','model','nickname'] WHEN 'assign' THEN ARRAY['action','organizationId','membershipId','vehicleId','assignmentId','endsAt'] WHEN 'endAssignment' THEN ARRAY['action','organizationId','assignmentId'] WHEN 'vehicles' THEN ARRAY['action','organizationId','after'] WHEN 'members' THEN ARRAY['action','organizationId','after'] WHEN 'assignments' THEN ARRAY['action','organizationId','after'] END;
 IF allowed IS NULL OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(allowed)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('organizationId','existingGarageId','recipientCode','invitationId','membershipId','vehicleId','assignmentId','after') AND j.value<>'null'::jsonb AND (jsonb_typeof(j.value)<>'string' OR (j.value#>>'{}')!~*pat)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF act='workspaces' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'name',f."displayName",'role',fm.role,'state',fm.status,'invitationId',CASE WHEN fm.status='PENDING' THEN fm."invitationId" END,'expiresAt',fm."invitationExpiresAt") ORDER BY f."displayName",f.id),'[]'::jsonb) INTO items
  FROM scc."FleetMembership" fm JOIN scc."FleetOrganization" f ON f."garageId"=fm."garageId" AND f.status='ACTIVE' WHERE fm."userId"=u AND (fm.status='ACTIVE' OR (fm.status='PENDING' AND fm."invitationExpiresAt">t));
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',ga.id,'name',ga.name) ORDER BY ga.name,ga.id),'[]'::jsonb) INTO eligible FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE ga.kind='ORGANIZATION' AND ga."createdById"=u AND NOT EXISTS(SELECT 1 FROM scc."FleetOrganization" f WHERE f."garageId"=ga.id);
  RETURN jsonb_build_object('status','ready','accountCode',u,'workspaces',items,'eligibleGarages',eligible);
 END IF;
 IF coalesce(p->>'organizationId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
 org:=(p->>'organizationId')::uuid;
 IF act='register' THEN
  IF jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(btrim(p->>'name')) NOT BETWEEN 1 AND 120 OR p->>'name'~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  n:=btrim(p->>'name');chosen:=(p->>'existingGarageId')::uuid;
  SELECT f."garageId" INTO g FROM scc."FleetOrganization" f JOIN scc."FleetMembership" fm ON fm."garageId"=f."garageId" AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' WHERE f.id=org AND f."displayName"=n AND f.status='ACTIVE' AND f."garageId"=coalesce(chosen,org);
  IF FOUND THEN RETURN jsonb_build_object('status','ready','organizationId',org); END IF;
  IF EXISTS(SELECT 1 FROM scc."FleetOrganization" WHERE id=org) THEN RETURN jsonb_build_object('status','conflict');END IF;
  BEGIN
   IF chosen IS NULL THEN
    g:=org;
    INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION',n,u,t);
   ELSE
    SELECT ga.id INTO g FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE ga.id=chosen AND ga.kind='ORGANIZATION' AND ga."createdById"=u FOR UPDATE OF ga;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
   END IF;
   INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(org,g,n,'ACTIVE',t);
   INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t,u,t);
  EXCEPTION WHEN unique_violation THEN
   IF EXISTS(SELECT 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" fm ON fm."garageId"=f."garageId" AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL WHERE f.id=org AND f."displayName"=n AND f.status='ACTIVE' AND f."garageId"=coalesce(chosen,org)) THEN RETURN jsonb_build_object('status','ready','organizationId',org); END IF;
   RETURN jsonb_build_object('status','conflict');
  END;
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'A17_REGISTER','FleetOrganization',org::text,t,t);
  RETURN jsonb_build_object('status','ready','organizationId',org);
 END IF;
 -- Serialize organization role/assignment mutations on the canonical fleet row.
 SELECT f."garageId" INTO g FROM scc."FleetOrganization" f WHERE f.id=org AND f.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO m FROM scc."FleetMembership" WHERE "garageId"=g AND "userId"=u FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 IF act IN ('accept','decline') THEN
  invite:=(p->>'invitationId')::uuid;
  IF invite IS NULL OR m."invitationId" IS DISTINCT FROM invite THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='accept' AND m.status='ACTIVE' THEN RETURN jsonb_build_object('status','ready','membershipId',m.id); END IF;
  IF act='decline' AND m.status='REVOKED' THEN RETURN jsonb_build_object('status','ready','membershipId',m.id); END IF;
  IF m.status<>'PENDING' OR m."invitationExpiresAt"<=t THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."FleetMembership" SET status=CASE WHEN act='accept' THEN 'ACTIVE'::scc."MembershipStatus" ELSE 'REVOKED'::scc."MembershipStatus" END,"joinedAt"=CASE WHEN act='accept' THEN t ELSE "joinedAt" END,"revokedAt"=CASE WHEN act='decline' THEN t END,"updatedAt"=t WHERE id=m.id;
  result_id:=m.id;
 ELSE
  IF m.status<>'ACTIVE' OR m."revokedAt" IS NOT NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
  role_now:=m.role;
  IF act='vehicles' THEN
   after_id:=(p->>'after')::uuid;
   SELECT coalesce(jsonb_agg(x.payload ORDER BY x.id),'[]'::jsonb),(array_agg(x.id ORDER BY x.id DESC))[1] INTO items,next_id FROM (
    SELECT v.id,jsonb_build_object('id',v.id,'periodId',op.id,'nickname',v.nickname,'make',v."enteredMake",'model',v."enteredModel") payload FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL
    WHERE v."garageId"=g AND v.status='ACTIVE' AND (after_id IS NULL OR v.id>after_id) AND (role_now<>'DRIVER' OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" d WHERE d."membershipId"=m.id AND d."vehicleId"=v.id AND d."periodId"=op.id AND d."revokedAt" IS NULL AND d."startsAt"<=t AND (d."endsAt" IS NULL OR d."endsAt">t))) ORDER BY v.id LIMIT 100) x;
   RETURN jsonb_build_object('status','ready','role',role_now,'vehicles',items,'next',CASE WHEN jsonb_array_length(items)=100 THEN next_id END);
  END IF;
  IF role_now NOT IN ('OWNER','FLEET_MANAGER') THEN RETURN jsonb_build_object('status','denied');END IF;
  IF act IN ('members','assignments') THEN
   after_id:=(p->>'after')::uuid;
   IF act='members' THEN
    SELECT coalesce(jsonb_agg(x.payload ORDER BY x.id),'[]'::jsonb),(array_agg(x.id ORDER BY x.id DESC))[1] INTO items,next_id FROM (
     SELECT fm.id,jsonb_build_object('id',fm.id,'role',fm.role,'state',CASE WHEN fm.status='PENDING' AND fm."invitationExpiresAt"<=t THEN 'EXPIRED' ELSE fm.status::text END,'accountCode',fm."userId",'name',au."displayName") payload FROM scc."FleetMembership" fm JOIN scc."AppUser" au ON au.id=fm."userId" WHERE fm."garageId"=g AND (role_now='OWNER' OR fm.role='DRIVER') AND (after_id IS NULL OR fm.id>after_id) ORDER BY fm.id LIMIT 100) x;
   ELSE
    SELECT coalesce(jsonb_agg(x.payload ORDER BY x.id),'[]'::jsonb),(array_agg(x.id ORDER BY x.id DESC))[1] INTO items,next_id FROM (
     SELECT d.id,jsonb_build_object('id',d.id,'membershipId',d."membershipId",'vehicleId',d."vehicleId",'startsAt',d."startsAt",'endsAt',d."endsAt",'revokedAt',d."revokedAt") payload FROM scc."FleetDriverAssignment" d WHERE d."garageId"=g AND (after_id IS NULL OR d.id>after_id) ORDER BY d.id LIMIT 100) x;
   END IF;
   RETURN jsonb_build_object('status','ready','items',items,'next',CASE WHEN jsonb_array_length(items)=100 THEN next_id END);
  END IF;
  IF act='invite' THEN
   IF p->>'role' IS NULL OR p->>'role' NOT IN ('FLEET_MANAGER','FINANCE','DRIVER') OR (role_now='FLEET_MANAGER' AND p->>'role'<>'DRIVER') THEN RETURN jsonb_build_object('status','denied'); END IF;
   target_role:=(p->>'role')::scc."FleetRole";target:=(p->>'recipientCode')::uuid;invite:=(p->>'invitationId')::uuid;
   IF target IS NULL OR invite IS NULL OR target=u OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=target AND status='ACTIVE' AND "authSubject" IS NOT NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
   SELECT * INTO m FROM scc."FleetMembership" WHERE "garageId"=g AND "userId"=target FOR UPDATE;
   IF FOUND THEN
    IF m."invitationId"=invite AND m.role=target_role AND m."grantedById"=u AND (m.status='ACTIVE' OR (m.status='PENDING' AND m."invitationExpiresAt">t)) THEN RETURN jsonb_build_object('status','ready','membershipId',m.id); END IF;
    IF m.role='OWNER' OR (role_now='FLEET_MANAGER' AND m.role<>'DRIVER') OR m.status='ACTIVE' OR (m.status='PENDING' AND m."invitationExpiresAt">t) OR m."invitationId"=invite THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."FleetMembership" SET role=target_role,status='PENDING',"joinedAt"=t,"revokedAt"=NULL,"grantedById"=u,"invitationId"=invite,"invitationExpiresAt"=t+interval '48 hours',"updatedAt"=t WHERE id=m.id;
    result_id:=m.id;
   ELSE
    result_id:=gen_random_uuid();
    INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,status,"joinedAt","grantedById","invitationId","invitationExpiresAt","updatedAt") VALUES(result_id,g,target,target_role,'PENDING',t,u,invite,t+interval '48 hours',t);
   END IF;
  ELSIF act='revoke' THEN
   mid:=(p->>'membershipId')::uuid;
   SELECT * INTO m FROM scc."FleetMembership" WHERE id=mid AND "garageId"=g FOR UPDATE;
   IF NOT FOUND OR m.role='OWNER' OR (role_now='FLEET_MANAGER' AND m.role<>'DRIVER') THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF m.status='REVOKED' THEN RETURN jsonb_build_object('status','ready','membershipId',mid);END IF;
   UPDATE scc."FleetDriverAssignment" SET "revokedAt"=t,"updatedAt"=t WHERE "membershipId"=mid AND "revokedAt" IS NULL;
   UPDATE scc."FleetMembership" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t WHERE id=mid;
   result_id:=mid;
  ELSIF act='addVehicle' THEN
   vid:=(p->>'vehicleId')::uuid;
   IF vid IS NULL OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('make','model','nickname') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120 OR (j.value#>>'{}')~'[[:cntrl:]]')) THEN RETURN jsonb_build_object('status','invalid');END IF;
   mk:=nullif(btrim(p->>'make'),'');md:=nullif(btrim(p->>'model'),'');n:=nullif(btrim(p->>'nickname'),'');
   IF mk IS NULL AND md IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=vid AND "garageId"=g AND status='ACTIVE' AND "enteredMake" IS NOT DISTINCT FROM mk AND "enteredModel" IS NOT DISTINCT FROM md AND nickname IS NOT DISTINCT FROM n) THEN RETURN jsonb_build_object('status','ready','vehicleId',vid);END IF;
   BEGIN
    INSERT INTO scc."Vehicle"(id,"garageId","enteredMake","enteredModel",nickname,"updatedAt") VALUES(vid,g,mk,md,n,t);
    INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(gen_random_uuid(),vid,g,t,t);
   EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');END;
   result_id:=vid;
  ELSIF act='assign' THEN
   mid:=(p->>'membershipId')::uuid;vid:=(p->>'vehicleId')::uuid;aid:=(p->>'assignmentId')::uuid;
   IF mid IS NULL OR vid IS NULL OR aid IS NULL THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF p ? 'endsAt' AND p->'endsAt'<>'null'::jsonb THEN
    IF jsonb_typeof(p->'endsAt') IS DISTINCT FROM 'string' OR coalesce(p->>'endsAt','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    BEGIN assignment_end:=(p->>'endsAt')::timestamptz; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN jsonb_build_object('status','invalid'); END;
   END IF;
   SELECT fm."userId" INTO target FROM scc."FleetMembership" fm JOIN scc."AppUser" au ON au.id=fm."userId" AND au.status='ACTIVE' WHERE fm.id=mid AND fm."garageId"=g AND fm.role='DRIVER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL FOR SHARE OF fm;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
   SELECT op.id INTO pid FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v.id=vid AND v."garageId"=g AND v.status='ACTIVE' FOR UPDATE OF v;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
   SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=aid;
   IF FOUND THEN
    IF a."membershipId"=mid AND a."vehicleId"=vid AND a."periodId"=pid AND a."assignedById"=u AND a."revokedAt" IS NULL AND a."endsAt" IS NOT DISTINCT FROM assignment_end AND (a."endsAt" IS NULL OR a."endsAt">t) THEN RETURN jsonb_build_object('status','ready','assignmentId',aid);END IF;
    RETURN jsonb_build_object('status','conflict');
   END IF;
   IF assignment_end IS NOT NULL AND assignment_end<=t THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" WHERE "membershipId"=mid AND "vehicleId"=vid AND "periodId"=pid AND "revokedAt" IS NULL AND ("endsAt" IS NULL OR "endsAt">t)) THEN RETURN jsonb_build_object('status','conflict');END IF;
   INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","endsAt","updatedAt") VALUES(aid,mid,g,target,vid,pid,u,t,assignment_end,t);
   result_id:=aid;
  ELSIF act='endAssignment' THEN
   aid:=(p->>'assignmentId')::uuid;
   SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=aid AND "garageId"=g FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
   IF a."revokedAt" IS NULL THEN UPDATE scc."FleetDriverAssignment" SET "revokedAt"=t,"updatedAt"=t WHERE id=aid;END IF;
   result_id:=aid;
  ELSE RETURN jsonb_build_object('status','invalid');
  END IF;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'A17_'||upper(act),'FleetOperation',result_id::text,t,t);
 RETURN jsonb_build_object('status','ready','id',result_id);
END $fleet$;
REVOKE ALL ON FUNCTION scc.a17_fleet(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a17_fleet(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
