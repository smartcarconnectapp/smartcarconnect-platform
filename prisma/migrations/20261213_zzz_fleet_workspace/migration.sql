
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

-- Fleet admission shares the workspace mutation lock order: actor, organization, membership, vehicle, assignment.
-- Private helper, no direct app execution or client-supplied assignment/role.
CREATE FUNCTION scc.a17_record_scope(p_user uuid,p_vehicle uuid)
RETURNS TABLE(garage_id uuid,period_id uuid,started_at timestamptz,fleet_role text,assignment_id uuid,assignment_end timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $scope$
DECLARE g uuid; pid uuid; began timestamptz; m scc."FleetMembership"%ROWTYPE; a scc."FleetDriverAssignment"%ROWTYPE; t timestamptz;
BEGIN
 SELECT v."garageId" INTO g FROM scc."Vehicle" v JOIN scc."FleetOrganization" f ON f."garageId"=v."garageId" WHERE v.id=p_vehicle AND v.status='ACTIVE' AND f.status='ACTIVE' FOR UPDATE OF f;
 IF NOT FOUND THEN RETURN; END IF;
 SELECT * INTO m FROM scc."FleetMembership" WHERE "garageId"=g AND "userId"=p_user AND status='ACTIVE' AND "revokedAt" IS NULL FOR SHARE;
 IF NOT FOUND THEN RETURN;END IF;
 SELECT op.id,op."startedAt" INTO pid,began FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v.id=p_vehicle AND v."garageId"=g AND v.status='ACTIVE' FOR SHARE OF op FOR UPDATE OF v;
 IF NOT FOUND THEN RETURN;END IF;
 t:=clock_timestamp();
 IF m.role='DRIVER' THEN
  SELECT * INTO a FROM scc."FleetDriverAssignment" d WHERE d."membershipId"=m.id AND d."garageId"=g AND d."userId"=p_user AND d."vehicleId"=p_vehicle AND d."periodId"=pid AND d."revokedAt" IS NULL AND d."startsAt"<=t AND (d."endsAt" IS NULL OR d."endsAt">t) ORDER BY d."startsAt" DESC,d.id LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN RETURN;END IF;
  RETURN QUERY SELECT g,pid,greatest(began,a."startsAt"),'DRIVER'::text,a.id,a."endsAt";
 ELSE
  RETURN QUERY SELECT g,pid,began,('FLEET_'||m.role::text),NULL::uuid,NULL::timestamptz;
 END IF;
END $scope$;
REVOKE ALL ON FUNCTION scc.a17_record_scope(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.personal_usage(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE driver_assignment uuid; assignment_end timestamptz; scope_role text:='OWNER'; u uuid; g uuid; pid uuid; started timestamptz; op text; event_id uuid; when_at timestamptz; n integer; amt numeric; qty numeric; price numeric; fuel_type text; full_tank boolean; station text; note text; reset_reason text; target uuid; baseline uuid; baseline_km integer; original_time timestamptz; original_reset text; cat uuid; event_kind scc."ExpenseKind"; idem text; has_expense boolean; has_odo boolean; has_estimate boolean; is_retry boolean:=false; quantity_source scc."ObservationSource"; fields text[]; odo_id uuid; history jsonb; estimates jsonb; energy jsonb; latest_actual jsonb; latest_estimate jsonb; metrics jsonb;
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,opd FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.share_role INTO g,pid,started,scope_role FROM scc.a13_shared_scope(u,p_vehicle) s;
  IF NOT FOUND THEN
   SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role,s.assignment_id,s.assignment_end INTO g,pid,started,scope_role,driver_assignment,assignment_end FROM scc.a17_record_scope(u,p_vehicle) s;
   IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  END IF;
 END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF scope_role='VIEWER' AND p_payload->>'action' IS DISTINCT FROM 'list' THEN RETURN jsonb_build_object('status','denied'); END IF;
 op:=p_payload->>'action';
 IF scope_role='DRIVER' AND op IS DISTINCT FROM 'odometer' AND op IS DISTINCT FROM 'fuel' AND op IS DISTINCT FROM 'charging' THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role LIKE 'FLEET_%' AND (scope_role<>'FLEET_OWNER' OR op IS DISTINCT FROM 'list') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role<>'OWNER' AND op IN ('correction','reset','estimate') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','odometer','correction','reset','estimate','fuel','charging') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 fields:=CASE op WHEN 'list' THEN ARRAY['action']
 WHEN 'odometer' THEN ARRAY['action','requestId','occurredAt','odometerKm']
 WHEN 'correction' THEN ARRAY['action','requestId','correctionOfId','odometerKm']
 WHEN 'reset' THEN ARRAY['action','requestId','occurredAt','odometerKm','resetReason']
 WHEN 'estimate' THEN ARRAY['action','requestId','occurredAt','odometerKm']
 WHEN 'fuel' THEN ARRAY['action','requestId','occurredAt','amount','quantity','unitPrice','odometerKm','fuelType','fullTank','station','note']
 ELSE ARRAY['action','requestId','occurredAt','amount','quantity','unitPrice','odometerKm','station','note','chargingMode'] END;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE NOT(j.key=ANY(fields)) OR
  (j.key='fullTank' AND jsonb_typeof(j.value) NOT IN ('boolean','null')) OR
  (j.key<>'fullTank' AND jsonb_typeof(j.value) NOT IN ('string','null')) OR
  (jsonb_typeof(j.value)='string' AND (length(j.value#>>'{}')>240 OR (j.value#>>'{}')~'[[:cntrl:]]'))) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF op<>'list' THEN
  IF coalesce(p_payload->>'requestId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  idem:='a03:'||event_id::text||':'||encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  IF p_payload->>'odometerKm' IS NOT NULL THEN
   IF (p_payload->>'odometerKm') !~ '^[0-9]{1,9}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   n:=(p_payload->>'odometerKm')::integer;
  END IF;
  IF op IN ('odometer','correction','reset','estimate') AND n IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF op='correction' THEN
   IF coalesce(p_payload->>'correctionOfId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   target:=(p_payload->>'correctionOfId')::uuid;
  ELSE
   IF coalesce(p_payload->>'occurredAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   BEGIN when_at:=(p_payload->>'occurredAt')::timestamptz;
   EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid'); END;
   IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz THEN RETURN jsonb_build_object('status','invalid'); END IF;
   -- A02 starts its first recorded ownership period at registration in the app.
   -- The sole initial owner can enter earlier personal observations; never attribute
   -- earlier records to a later ownership period after transfer.
   IF scope_role='DRIVER' AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF op='reset' THEN
   reset_reason:=nullif(btrim(p_payload->>'resetReason'),'');
   IF reset_reason IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF op IN ('fuel','charging') THEN
   IF coalesce(p_payload->>'amount','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   amt:=(p_payload->>'amount')::numeric;
   IF amt<=0 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF p_payload->>'quantity' IS NOT NULL THEN
    IF (p_payload->>'quantity') !~ '^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    qty:=(p_payload->>'quantity')::numeric;
    IF qty<=0 THEN RETURN jsonb_build_object('status','invalid'); END IF;
    quantity_source:='MANUAL';
   END IF;
   IF p_payload->>'unitPrice' IS NOT NULL THEN
    IF (p_payload->>'unitPrice') !~ '^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    price:=(p_payload->>'unitPrice')::numeric;
    IF price<=0 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   END IF;
   fuel_type:=nullif(btrim(p_payload->>'fuelType'),'');
   IF fuel_type IS NOT NULL AND fuel_type NOT IN ('DIESEL','GASOLINE','GASOHOL','LPG','CNG','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   -- CNG mass units are not litres. Until a kg contract is adopted, monetary-only CNG is valid.
   IF fuel_type='CNG' AND (qty IS NOT NULL OR price IS NOT NULL) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF qty IS NULL AND price IS NOT NULL THEN qty:=round(amt/price,4);quantity_source:='CALCULATED';END IF;
   IF qty IS NOT NULL AND (qty<=0 OR qty>=100000000) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF qty IS NOT NULL AND price IS NOT NULL AND quantity_source='MANUAL' AND abs(round(qty*price,2)-amt)>0.05 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   full_tank:=(p_payload->>'fullTank')::boolean;
   station:=nullif(btrim(p_payload->>'station'),'');note:=nullif(btrim(p_payload->>'note'),'');
   IF op='charging' AND p_payload->>'chargingMode' IS NOT NULL AND p_payload->>'chargingMode' NOT IN ('AC','DC','HOME','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   event_kind:=CASE WHEN op='fuel' THEN 'FUEL'::scc."ExpenseKind" ELSE 'CHARGING'::scc."ExpenseKind" END;
  END IF;
  SELECT EXISTS(SELECT 1 FROM scc."Expense" WHERE id=event_id),
         EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE id=event_id),
         EXISTS(SELECT 1 FROM scc."UsageEstimate" WHERE id=event_id) INTO has_expense,has_odo,has_estimate;
  IF has_expense OR has_odo OR has_estimate THEN
   IF op IN ('fuel','charging') AND has_expense AND NOT has_estimate AND EXISTS(
    SELECT 1 FROM scc."Expense" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "recordedById"=u AND "driverAssignmentId" IS NOT DISTINCT FROM driver_assignment AND "idempotencyKey"=idem AND "kind"=event_kind AND status='ACTIVE')
    AND (n IS NULL OR EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "idempotencyKey"=idem)) THEN is_retry:=true;
   ELSIF op IN ('odometer','reset','correction') AND has_odo AND NOT has_expense AND NOT has_estimate AND EXISTS(
    SELECT 1 FROM scc."OdometerRecord" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "recordedById"=u AND "driverAssignmentId" IS NOT DISTINCT FROM driver_assignment AND "idempotencyKey"=idem) THEN is_retry:=true;
   ELSIF op='estimate' AND has_estimate AND NOT has_odo AND NOT has_expense AND EXISTS(
    SELECT 1 FROM scc."UsageEstimate" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "estimatedAt"=when_at AND "estimatedKm"=n AND method='OWNER_ESTIMATE') THEN is_retry:=true;
   ELSE RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF NOT is_retry THEN
   IF op='correction' THEN
    SELECT o."occurredAt",o."resetReason" INTO original_time,original_reset FROM scc."OdometerRecord" o WHERE o.id=target AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id);
    IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid'); END IF;
    when_at:=original_time;reset_reason:=original_reset;
   END IF;
   IF op='estimate' THEN
    SELECT o.id,o."valueKm" INTO baseline,baseline_km FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt"<=when_at AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id) ORDER BY o."occurredAt" DESC,o."createdAt" DESC,o.id DESC LIMIT 1;
    IF baseline IS NULL OR n<baseline_km THEN RETURN jsonb_build_object('status','invalid'); END IF;
    INSERT INTO scc."UsageEstimate"(id,"vehicleId","periodId","baselineRecordId","estimatedAt","estimatedKm",method,"methodVersion","updatedAt")
    VALUES(event_id,p_vehicle,pid,baseline,when_at,n,'OWNER_ESTIMATE','1',statement_timestamp());
   ELSE
    IF n IS NOT NULL THEN
     INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","correctionOfId","idempotencyKey","resetReason","updatedAt","driverAssignmentId")
     VALUES(event_id,p_vehicle,pid,when_at,n,'MANUAL',u,target,idem,reset_reason,statement_timestamp(),driver_assignment);
     odo_id:=event_id;
    END IF;
    IF op IN ('fuel','charging') THEN
     SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=event_kind::text AND status='ACTIVE';
     IF cat IS NULL THEN RAISE EXCEPTION 'energy category unavailable'; END IF;
     INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt","driverAssignmentId")
     VALUES(event_id,p_vehicle,pid,cat,when_at,amt,'THB',event_kind,note,u,idem,statement_timestamp(),driver_assignment);
     IF op='fuel' THEN
      INSERT INTO scc."FuelRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","fuelType",litres,"unitPrice","fullTank",station,"quantitySource","updatedAt")
      VALUES(gen_random_uuid(),p_vehicle,pid,event_id,odo_id,fuel_type,qty,price,full_tank,station,quantity_source,statement_timestamp());
     ELSE
      INSERT INTO scc."ChargingRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","kWh","unitPrice",station,"chargingMode","quantitySource","updatedAt")
      VALUES(gen_random_uuid(),p_vehicle,pid,event_id,odo_id,qty,price,station,p_payload->>'chargingMode',quantity_source,statement_timestamp());
     END IF;
     -- Fire existing deferred parent integrity check while still in the restricted owner context.
     SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
     SET CONSTRAINTS scc.expense_detail_required DEFERRED;
    END IF;
   END IF;
  END IF;
 END IF;
 IF scope_role='DRIVER' THEN
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'latestActual',NULL,'latestEstimate',NULL,'odometer','[]'::jsonb,'estimates','[]'::jsonb,'energy','[]'::jsonb,'metrics',NULL,'replayed',is_retry,'historyLimit',0);
 END IF;
 -- Keep corrections as append-only history. Follow each chain to its latest valid leaf.
 WITH RECURSIVE chain AS (
  SELECT o.id root_id,o.id,o."occurredAt",o."createdAt",o."valueKm",o.source,o."verificationStatus",o."resetReason" FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."correctionOfId" IS NULL
  UNION ALL
  SELECT c.root_id,o.id,o."occurredAt",o."createdAt",o."valueKm",o.source,o."verificationStatus",o."resetReason" FROM chain c JOIN scc."OdometerRecord" o ON o."correctionOfId"=c.id AND o."vehicleId"=p_vehicle AND o."periodId"=pid
 ), effective AS (
  SELECT c.* FROM chain c WHERE c.source<>'CALCULATED' AND c."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."correctionOfId"=c.id)
 ), fuel_events AS (
  SELECT e.id,e."occurredAt",e.amount,f."fuelType",f.litres,f."fullTank",f."quantitySource",o."valueKm" km
  FROM scc."Expense" e JOIN scc."FuelRecord" f ON f."expenseId"=e.id LEFT JOIN effective o ON o.root_id=f."odometerRecordId"
  WHERE e."vehicleId"=p_vehicle AND e."periodId"=pid AND e.status='ACTIVE' AND e.currency='THB'
 ), fulls AS (
  SELECT *,row_number() OVER(ORDER BY "occurredAt" DESC,id DESC) rn FROM fuel_events WHERE "fullTank" IS TRUE
 ), span AS (
  SELECT a."occurredAt" start_at,b."occurredAt" end_at,a.km start_km,b.km end_km,a."fuelType" fuel_type
  FROM fulls a CROSS JOIN fulls b WHERE a.rn=2 AND b.rn=1 AND a."occurredAt"<b."occurredAt" AND b.km>a.km AND a."fuelType" IS NOT NULL AND a."fuelType"=b."fuelType" AND a."fuelType" IN ('DIESEL','GASOLINE','GASOHOL','LPG')
 ), monotone AS (
  SELECT ef."occurredAt",ef."valueKm",ef."resetReason",lag(ef."valueKm") OVER(ORDER BY ef."occurredAt",ef.id) prev
  FROM effective ef CROSS JOIN span s WHERE ef."occurredAt">=s.start_at AND ef."occurredAt"<=s.end_at
 ), totals AS (
  SELECT s.*,sum(f.litres) litres,sum(f.amount) cost,bool_or(f."quantitySource"='CALCULATED') derived,
   count(*) FILTER(WHERE f.litres IS NULL OR f."fuelType" IS DISTINCT FROM s.fuel_type) missing
  FROM span s JOIN fuel_events f ON f."occurredAt">s.start_at AND f."occurredAt"<=s.end_at
  GROUP BY s.start_at,s.end_at,s.start_km,s.end_km,s.fuel_type
 )
 SELECT
  (SELECT jsonb_build_object('id',id,'occurredAt',"occurredAt",'valueKm',"valueKm",'resetReason',"resetReason") FROM effective ORDER BY "occurredAt" DESC,"createdAt" DESC,id DESC LIMIT 1),
  (SELECT jsonb_build_object('from',t.start_at,'to',t.end_at,'distanceKm',t.end_km-t.start_km,'litres',t.litres,'kmPerL',round((t.end_km-t.start_km)::numeric/t.litres,2),'lPer100Km',round(100*t.litres/(t.end_km-t.start_km),2),'fuelCostPerKm',round(t.cost/(t.end_km-t.start_km),2),'derivedQuantity',coalesce(t.derived,false)) FROM totals t
   WHERE t.missing=0 AND t.litres>0 AND NOT EXISTS(SELECT 1 FROM monotone WHERE ("occurredAt">t.start_at AND "resetReason" IS NOT NULL) OR "valueKm"<prev)
   AND NOT EXISTS(SELECT 1 FROM effective ef WHERE ef."occurredAt" BETWEEN t.start_at AND t.end_at GROUP BY ef."occurredAt" HAVING min(ef."valueKm")<>max(ef."valueKm"))
   AND (SELECT count(*) FROM fuel_events f WHERE f."occurredAt"=t.start_at)=1 AND (SELECT count(*) FROM fuel_events f WHERE f."occurredAt"=t.end_at)=1
   AND NOT EXISTS(SELECT 1 FROM scc."Expense" e WHERE e."vehicleId"=p_vehicle AND e."periodId"=pid AND (e.kind='CHARGING' OR (e.kind='FUEL' AND e.currency<>'THB')) AND e.status='ACTIVE' AND e."occurredAt">t.start_at AND e."occurredAt"<=t.end_at))
 INTO latest_actual,metrics;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."occurredAt" DESC,x."createdAt" DESC,x.id DESC),'[]'::jsonb) INTO history FROM (
  SELECT o.id,o."occurredAt",o."createdAt",o."valueKm",o."correctionOfId",o."resetReason",o.source,o."verificationStatus",
  EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id) superseded
  FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid ORDER BY o."occurredAt" DESC,o."createdAt" DESC,o.id DESC LIMIT 100
 ) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."estimatedAt" DESC,x.id DESC),'[]'::jsonb) INTO estimates FROM (
  SELECT id,"estimatedAt","estimatedKm","baselineRecordId",method FROM scc."UsageEstimate" WHERE "vehicleId"=p_vehicle AND "periodId"=pid ORDER BY "estimatedAt" DESC,id DESC LIMIT 100
 ) x;
 latest_estimate:=estimates->0;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."occurredAt" DESC,x.id DESC),'[]'::jsonb) INTO energy FROM (
  SELECT e.id,e."occurredAt",e.amount,e.currency,e.kind,e.note,coalesce(f.litres,c."kWh") quantity,coalesce(f."unitPrice",c."unitPrice") "unitPrice",f."fuelType",f."fullTank",coalesce(f.station,c.station) station,coalesce(f."quantitySource",c."quantitySource") "quantitySource",c."chargingMode",coalesce(f."odometerRecordId",c."odometerRecordId") "odometerRecordId"
  FROM scc."Expense" e LEFT JOIN scc."FuelRecord" f ON f."expenseId"=e.id LEFT JOIN scc."ChargingRecord" c ON c."expenseId"=e.id
  WHERE e."vehicleId"=p_vehicle AND e."periodId"=pid AND e.status='ACTIVE' AND e.kind IN ('FUEL','CHARGING') ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 100
 ) x;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'latestActual',latest_actual,'latestEstimate',latest_estimate,'odometer',history,'estimates',estimates,'energy',energy,'metrics',metrics,'replayed',is_retry,'historyLimit',100);
END $fn$;
CREATE OR REPLACE FUNCTION scc.personal_expenses(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE driver_assignment uuid; assignment_end timestamptz; scope_role text:='OWNER'; u uuid; g uuid; pid uuid; started timestamptz; op text; period_text text; scope_text text; first_at timestamptz; end_at timestamptz; when_at timestamptz; event_id uuid; idem text; amt numeric; cat uuid; note_text text; category_code text; old_exp scc."Expense"%ROWTYPE; replayed boolean:=false; result jsonb; categories jsonb;
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,opd FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.share_role INTO g,pid,started,scope_role FROM scc.a13_shared_scope(u,p_vehicle) s;
  IF NOT FOUND THEN
   SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role,s.assignment_id,s.assignment_end INTO g,pid,started,scope_role,driver_assignment,assignment_end FROM scc.a17_record_scope(u,p_vehicle) s;
   IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  END IF;
 END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF scope_role='VIEWER' AND p_payload->>'action' IS DISTINCT FROM 'list' THEN RETURN jsonb_build_object('status','denied'); END IF;
 op:=p_payload->>'action'; period_text:=p_payload->>'period';scope_text:=p_payload->>'scope';
 IF scope_role='DRIVER' AND (op IS DISTINCT FROM 'record' OR scope_text IS DISTINCT FROM 'vehicle') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role LIKE 'FLEET_%' AND (scope_role NOT IN ('FLEET_OWNER','FLEET_FINANCE') OR op IS DISTINCT FROM 'list') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','FLEET_OWNER','FLEET_FINANCE') AND scope_text IS DISTINCT FROM 'vehicle' THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','record') OR period_text IS NULL OR period_text!~'^(19[0-9]{2}|20[0-9]{2}|21[0-9]{2})(-(0[1-9]|1[0-2]))?$' OR scope_text IS NULL OR scope_text NOT IN ('vehicle','all') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action','period','scope'] ELSE ARRAY['action','period','scope','requestId','occurredAt','amount','category','note'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 first_at:=make_date(left(period_text,4)::int,CASE WHEN length(period_text)=7 THEN right(period_text,2)::int ELSE 1 END,1)::timestamp AT TIME ZONE 'Asia/Bangkok';
 end_at:=CASE WHEN length(period_text)=7 THEN ((first_at AT TIME ZONE 'Asia/Bangkok')+interval '1 month') AT TIME ZONE 'Asia/Bangkok' ELSE ((first_at AT TIME ZONE 'Asia/Bangkok')+interval '1 year') AT TIME ZONE 'Asia/Bangkok' END;
 IF op='record' THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p_payload->'amount') IS DISTINCT FROM 'string' OR (p_payload->>'amount')!~'^[0-9]{1,16}(\.[0-9]{1,2})?$' OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt')!~'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$' OR (p_payload?'note' AND jsonb_typeof(p_payload->'note') NOT IN ('string','null')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  event_id:=(p_payload->>'requestId')::uuid; amt:=(p_payload->>'amount')::numeric;
  BEGIN when_at:=(p_payload->>'occurredAt')::timestamptz; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid'); END;
  note_text:=nullif(btrim(p_payload->>'note'),'');category_code:=p_payload->>'category';
  IF amt<=0 OR when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR length(coalesce(note_text,''))>240 OR category_code IS NULL OR category_code NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','CAR_WASH','FINANCING_PAYMENT','FINANCING_INTEREST','ACCESSORIES','OTHER') OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF scope_role='DRIVER' AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end) OR category_code NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','CAR_WASH','ACCESSORIES','OTHER')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=category_code AND status='ACTIVE';
  IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid'); END IF;
  idem:='a04:'||event_id::text||':'||encode(sha256(convert_to(jsonb_build_object('vehicle',p_vehicle,'period',pid,'at',when_at,'amount',amt,'category',category_code,'note',note_text)::text,'UTF8')),'hex');
  SELECT * INTO old_exp FROM scc."Expense" WHERE id=event_id;
  IF FOUND THEN
   IF old_exp."vehicleId"<>p_vehicle OR old_exp."periodId"<>pid OR old_exp."recordedById"<>u OR old_exp."driverAssignmentId" IS DISTINCT FROM driver_assignment OR old_exp."idempotencyKey" IS DISTINCT FROM idem OR old_exp.kind<>'GENERAL' OR old_exp.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   replayed:=true;
  ELSE
   BEGIN
    INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt","driverAssignmentId") VALUES(event_id,p_vehicle,pid,cat,when_at,amt,'THB','GENERAL',note_text,u,idem,statement_timestamp(),driver_assignment);
    SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
    SET CONSTRAINTS scc.expense_detail_required DEFERRED;
   EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','invalid'); END;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO categories FROM scc."ExpenseCategory" WHERE status='ACTIVE' AND code IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','CAR_WASH','FINANCING_PAYMENT','FINANCING_INTEREST','ACCESSORIES','OTHER');
 IF scope_role='DRIVER' THEN
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'period',period_text,'scope','vehicle','replayed',replayed,'categories','[]'::jsonb,'count',0,'truncated',false,'entries','[]'::jsonb,'totals','[]'::jsonb,'byCategory','[]'::jsonb,'byVehicle','[]'::jsonb,'cashPerKm',NULL,'economicTco',NULL);
 END IF;
 -- Scope through original ownership periods, never through current vehicle assignment alone.
 WITH eligible AS MATERIALIZED (
  SELECT e.id,e."vehicleId" AS vehicle_id,e."periodId" AS period_id,e."occurredAt" AS at,e.amount,e.currency,e.kind,e.note,c.code,c.name,
   CASE WHEN v."garageId"=g THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'รถยนต์') ELSE 'รถในประวัติการครอบครอง' END AS vehicle_name
  FROM scc."Expense" e JOIN scc."VehicleOwnershipPeriod" p ON p.id=e."periodId" AND p."vehicleId"=e."vehicleId"
  JOIN scc."Vehicle" v ON v.id=e."vehicleId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
  WHERE p."garageId"=g AND (scope_role IN ('OWNER','FLEET_OWNER','FLEET_FINANCE') OR p.id=pid) AND (scope_text='all' OR e."vehicleId"=p_vehicle) AND e.status='ACTIVE' AND e."occurredAt">=first_at AND e."occurredAt"<end_at
 ), ledger AS (SELECT * FROM eligible ORDER BY at DESC,id DESC LIMIT 2000),
 by_cat AS (SELECT code,name,currency,sum(amount) AS amount,count(*) AS n FROM eligible GROUP BY code,name,currency),
 by_car AS (SELECT vehicle_id,vehicle_name,currency,sum(amount) AS amount,count(*) AS n FROM eligible GROUP BY vehicle_id,vehicle_name,currency),
 by_currency AS (SELECT currency,sum(amount) AS amount,count(*) AS n FROM eligible GROUP BY currency),
 actual AS (
 SELECT o."occurredAt" AS at,o."valueKm" AS km,o."resetReason" AS reset_reason
 FROM scc."OdometerRecord" o
 WHERE scope_text='vehicle' AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt">=first_at AND o."occurredAt"<end_at AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
 ), bounds AS (SELECT (SELECT at FROM actual ORDER BY at,km LIMIT 1) AS lo,(SELECT at FROM actual ORDER BY at DESC,km DESC LIMIT 1) AS hi,(SELECT km FROM actual ORDER BY at,km LIMIT 1) AS lo_km,(SELECT km FROM actual ORDER BY at DESC,km DESC LIMIT 1) AS hi_km),
 metric AS (
 SELECT CASE WHEN b.hi>b.lo AND b.hi_km>b.lo_km AND NOT EXISTS(SELECT 1 FROM actual WHERE at>b.lo AND at<=b.hi AND reset_reason IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM actual GROUP BY at HAVING count(DISTINCT km)>1)
 AND NOT EXISTS(SELECT 1 FROM (SELECT km,lag(km) OVER(ORDER BY at,km) previous_km FROM actual) readings WHERE km<previous_km)
 AND NOT EXISTS(SELECT 1 FROM eligible WHERE period_id=pid AND at>b.lo AND at<=b.hi AND currency<>'THB')
 THEN jsonb_build_object('from',b.lo,'to',b.hi,'distanceKm',b.hi_km-b.lo_km,'cashPerKm',round(coalesce((SELECT sum(amount) FROM eligible WHERE period_id=pid AND at>b.lo AND at<=b.hi AND currency='THB'),0)/(b.hi_km-b.lo_km),2)::text) ELSE NULL END AS value FROM bounds b
 )
 SELECT jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'period',period_text,'scope',scope_text,'replayed',replayed,'categories',categories,
 'count',(SELECT count(*) FROM eligible),'truncated',(SELECT count(*)>2000 FROM eligible),
 'entries',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'vehicleId',vehicle_id,'vehicleName',vehicle_name,'occurredAt',at,'amount',amount::text,'currency',currency,'kind',kind,'category',code,'categoryName',name,'note',note) ORDER BY at DESC,id DESC) FROM ledger),'[]'::jsonb),
 'totals',coalesce((SELECT jsonb_agg(jsonb_build_object('currency',currency,'amount',amount::text,'count',n) ORDER BY currency) FROM by_currency),'[]'::jsonb),
 'byCategory',coalesce((SELECT jsonb_agg(jsonb_build_object('code',code,'name',name,'currency',currency,'amount',amount::text,'count',n) ORDER BY currency,amount DESC,code) FROM by_cat),'[]'::jsonb),
 'byVehicle',coalesce((SELECT jsonb_agg(jsonb_build_object('vehicleId',vehicle_id,'vehicleName',vehicle_name,'currency',currency,'amount',amount::text,'count',n) ORDER BY currency,amount DESC,vehicle_id) FROM by_car),'[]'::jsonb),
 'cashPerKm',(SELECT value FROM metric),'economicTco',NULL) INTO result;
 RETURN result;
END $fn$;

-- A17 canonical service attribution; same actor, vehicle and ownership-period fence as Expense/OdometerRecord.
ALTER TABLE scc."ServiceRecord" ADD COLUMN "driverAssignmentId" uuid;
ALTER TABLE scc."ServiceRecord" ADD CONSTRAINT "ServiceRecord_driverAssignmentId_fkey" FOREIGN KEY ("driverAssignmentId") REFERENCES scc."FleetDriverAssignment"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE scc."ServiceRecord" ADD CONSTRAINT "fk_ServiceRecord_driver_scope" FOREIGN KEY ("driverAssignmentId","vehicleId","periodId","recordedById") REFERENCES scc."FleetDriverAssignment"(id,"vehicleId","periodId","userId") ON DELETE RESTRICT;
CREATE OR REPLACE FUNCTION scc.a16_services_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE driver_assignment uuid; assignment_end timestamptz; provider_location uuid; provider_name text; scope_role text:='OWNER'; u uuid;g uuid;pid uuid;started timestamptz;op text;event_id uuid;when_at timestamptz;idem text;work_text text;shop text;summary_text text;payment_state text;odo uuid;odoprobe jsonb;old_service scc."ServiceRecord"%ROWTYPE;replayed boolean:=false;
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
  IF NOT FOUND THEN
   SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role,s.assignment_id,s.assignment_end INTO g,pid,started,scope_role,driver_assignment,assignment_end FROM scc.a17_record_scope(u,p_vehicle) s;
   IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  END IF;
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
 IF scope_role='DRIVER' AND op IS DISTINCT FROM 'record' THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role LIKE 'FLEET_%' AND (scope_role<>'FLEET_OWNER' OR op IS DISTINCT FROM 'list') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role<>'OWNER' AND op='record' AND coalesce(p_payload->'warranties','[]'::jsonb)<>'[]'::jsonb THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','record') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action'] ELSE ARRAY['action','requestId','performedAt','workType','provider','summary','odometerKm','lines','payments','warranties','tasks','noPayment'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='record' THEN
  IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key NOT IN ('lines','payments','warranties','tasks') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'performedAt','')!~time_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  work_text:=nullif(btrim(p_payload->>'workType'),'');shop:=CASE WHEN p_link IS NOT NULL THEN provider_name ELSE nullif(btrim(p_payload->>'provider'),'') END;summary_text:=nullif(btrim(p_payload->>'summary'),'');
  IF work_text IS NULL OR length(work_text)>240 OR length(shop)>240 THEN RETURN jsonb_build_object('status','invalid');END IF;
  BEGIN when_at:=(p_payload->>'performedAt')::timestamptz;EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid');END;
  IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF scope_role='DRIVER' AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  lines:=coalesce(p_payload->'lines','[]'::jsonb);payments:=coalesce(p_payload->'payments','[]'::jsonb);warranties:=coalesce(p_payload->'warranties','[]'::jsonb);tasks:=coalesce(p_payload->'tasks','[]'::jsonb);
  IF jsonb_typeof(lines)<>'array' OR jsonb_typeof(payments)<>'array' OR jsonb_typeof(warranties)<>'array' OR jsonb_typeof(tasks)<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(lines)>30 OR jsonb_array_length(payments)>10 OR jsonb_array_length(warranties)>10 OR jsonb_array_length(tasks)>6 THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF coalesce(p_payload->>'noPayment','false') NOT IN ('true','false') OR (p_payload->>'noPayment'='true' AND jsonb_array_length(payments)>0) THEN RETURN jsonb_build_object('status','invalid');END IF;
  payment_state:=CASE WHEN jsonb_array_length(payments)>0 THEN 'RECORDED' WHEN p_payload->>'noPayment'='true' THEN 'NONE' ELSE 'UNKNOWN' END;
  idem:='a05:'||event_id::text||':'||CASE WHEN p_link IS NOT NULL THEN p_link::text||':' ELSE '' END||encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO old_service FROM scc."ServiceRecord" WHERE id=event_id;
  IF FOUND THEN
   IF old_service."vehicleId"<>p_vehicle OR old_service."periodId"<>pid OR old_service."recordedById"<>u OR old_service."driverAssignmentId" IS DISTINCT FROM driver_assignment OR old_service."idempotencyKey" IS DISTINCT FROM idem OR old_service.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','invalid');END IF;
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
    INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","providerSnapshot","providerLocationId","paymentState",summary,"odometerRecordId","recordedById","idempotencyKey","updatedAt","driverAssignmentId")
    VALUES(event_id,p_vehicle,pid,when_at,work_text,shop,provider_location,payment_state,summary_text,odo,u,idem,statement_timestamp(),driver_assignment);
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
      WHERE e.id=expense_id AND e."vehicleId"=p_vehicle AND e."periodId"=pid AND e."recordedById"=u AND (scope_role<>'DRIVER' OR (e."driverAssignmentId"=driver_assignment AND e."occurredAt">=started AND (assignment_end IS NULL OR e."occurredAt"<assignment_end))) AND e.kind='GENERAL' AND e.status='ACTIVE' AND e.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') FOR UPDATE OF e;
      IF NOT FOUND THEN RAISE EXCEPTION 'payment ineligible' USING ERRCODE='22023';END IF;
      -- Explicit selection only. Retain identity, date, category, money and original provenance.
      UPDATE scc."Expense" SET kind='SERVICE',"updatedAt"=statement_timestamp() WHERE id=expense_id;
     ELSIF payment->>'mode'='new' THEN
      IF coalesce(payment->>'amount','')!~'^[0-9]{1,16}([.][0-9]{1,2})?$' OR coalesce(payment->>'category','') NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR') OR coalesce(payment->>'paidAt','')!~time_pattern THEN RAISE EXCEPTION 'invalid new payment' USING ERRCODE='22023';END IF;
      amount:=(payment->>'amount')::numeric;paid_at:=(payment->>'paidAt')::timestamptz;
      IF amount<=0 OR paid_at>statement_timestamp()+interval '1 minute' OR paid_at<'1900-01-01'::timestamptz OR (paid_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RAISE EXCEPTION 'invalid payment date or amount' USING ERRCODE='22023';END IF;
      IF scope_role='DRIVER' AND (paid_at<started OR (assignment_end IS NOT NULL AND paid_at>=assignment_end)) THEN RAISE EXCEPTION 'payment outside assignment' USING ERRCODE='22023';END IF;
      SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=payment->>'category' AND status='ACTIVE';
      IF NOT FOUND THEN RAISE EXCEPTION 'category missing' USING ERRCODE='22023';END IF;
      INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt","driverAssignmentId")
      VALUES(expense_id,p_vehicle,pid,cat,paid_at,amount,'THB','SERVICE',work_text,u,'a05:payment:'||expense_id::text,statement_timestamp(),driver_assignment);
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
 IF scope_role='DRIVER' THEN
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'recordId',event_id,'entries','[]'::jsonb,'eligible','[]'::jsonb,'tasks','[]'::jsonb,'replayed',replayed,'historyLimit',0);
 END IF;
 IF p_link IS NOT NULL THEN
  IF NOT replayed THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_SERVICE','ServiceRecord',event_id::text,statement_timestamp(),statement_timestamp(),jsonb_build_object('linkId',p_link)); END IF;
  RETURN jsonb_build_object('status','ready','recordId',event_id,'replayed',replayed);
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'performedAt',s."performedAt",'workType',s."workType",'provider',s."providerSnapshot",'paymentState',s."paymentState",'summary',s.summary,
 'odometerKm',(SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o.id=s."odometerRecordId" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'),
 'lines',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id,'type',l."lineType",'description',l.description,'brand',l."brandSnapshot",'code',l."codeSnapshot",'quantity',l.quantity::text,'unitCost',l."unitCost"::text) ORDER BY l."createdAt",l.id) FROM scc."ServiceLine" l WHERE l."serviceRecordId"=s.id),'[]'::jsonb),
 'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'currency',e.currency,'paidAt',e."occurredAt",'category',c.name) ORDER BY e."occurredAt",e.id) FROM scc."ServiceExpenseLink" x JOIN scc."Expense" e ON e.id=x."expenseId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId" WHERE x."serviceRecordId"=s.id AND e.status='ACTIVE'),'[]'::jsonb),
 'warranties',CASE WHEN scope_role NOT IN ('OWNER','FLEET_OWNER') THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'lineId',w."serviceLineId",'startsOn',w."startsOn",'endsOn',w."endsOn",'terms',w.terms,'providerRef',w."providerRef") ORDER BY w.id) FROM scc."Warranty" w WHERE w."serviceRecordId"=s.id OR EXISTS(SELECT 1 FROM scc."ServiceLine" l WHERE l.id=w."serviceLineId" AND l."serviceRecordId"=s.id)),'[]'::jsonb) END,
 'tasks',coalesce((SELECT jsonb_agg(t.name ORDER BY t.code) FROM scc."ServiceTaskCompletion" x JOIN scc."MaintenanceTask" t ON t.id=x."taskId" WHERE x."serviceRecordId"=s.id),'[]'::jsonb)) ORDER BY s."performedAt" DESC,s.id DESC),'[]'::jsonb)
 INTO entries FROM (SELECT sr.* FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=p_vehicle AND sr."periodId"=pid AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id DESC LIMIT 100) s;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'category',e.name,'paidAt',e."occurredAt",'note',e.note) ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible
 FROM (SELECT ex.*,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId" WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO task_list FROM scc."MaintenanceTask" WHERE status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT');
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'entries',entries,'eligible',eligible,'tasks',task_list,'replayed',replayed,'historyLimit',100);
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_services_core(uuid,uuid,uuid,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
