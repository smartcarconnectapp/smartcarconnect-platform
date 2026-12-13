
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
 IF scope_role LIKE 'FLEET_%' AND NOT (scope_role='FLEET_OWNER' AND op IN ('list','odometer','fuel','charging') OR scope_role='FLEET_FLEET_MANAGER' AND op='odometer') THEN RETURN jsonb_build_object('status','denied'); END IF;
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
   IF (scope_role='DRIVER' OR scope_role LIKE 'FLEET_%') AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
 IF scope_role IN ('DRIVER','FLEET_FLEET_MANAGER') THEN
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
 IF scope_role LIKE 'FLEET_%' AND NOT (scope_role='FLEET_OWNER' AND (op='list' OR (op='record' AND scope_text='vehicle')) OR scope_role='FLEET_FINANCE' AND op='list') THEN RETURN jsonb_build_object('status','denied'); END IF;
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
  IF scope_role='FLEET_OWNER' AND when_at<started THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
 IF scope_role='DRIVER' AND op NOT IN ('record','eligiblePayments') THEN RETURN jsonb_build_object('status','denied'); END IF;
 -- A driver may select only their own unlinked repair payments in this live assignment.
 IF op='eligiblePayments' THEN
  IF scope_role<>'DRIVER' OR p_payload IS DISTINCT FROM '{"action":"eligiblePayments"}'::jsonb THEN RETURN jsonb_build_object('status','denied'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'category',e.name,'paidAt',e."occurredAt") ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible
  FROM (SELECT ex.*,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId"
   WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex."driverAssignmentId"=driver_assignment AND ex."occurredAt">=started AND (assignment_end IS NULL OR ex."occurredAt"<assignment_end)
   AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR')
   ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'entries','[]'::jsonb,'eligible',eligible,'tasks','[]'::jsonb,'historyLimit',0);
 END IF;
 IF scope_role LIKE 'FLEET_%' AND NOT (scope_role='FLEET_OWNER' AND op IN ('list','record') OR scope_role='FLEET_FLEET_MANAGER' AND op='record') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role='FLEET_FLEET_MANAGER' AND (coalesce(p_payload->'payments','[]'::jsonb)<>'[]'::jsonb OR p_payload ? 'noPayment' OR p_payload ? 'warranties') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','FLEET_OWNER') AND op='record' AND coalesce(p_payload->'warranties','[]'::jsonb)<>'[]'::jsonb THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','record') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action'] ELSE ARRAY['action','requestId','performedAt','workType','provider','summary','odometerKm','lines','payments','warranties','tasks','noPayment'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='record' THEN
  IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key NOT IN ('lines','payments','warranties','tasks') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'performedAt','')!~time_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  work_text:=nullif(btrim(p_payload->>'workType'),'');shop:=CASE WHEN p_link IS NOT NULL THEN provider_name ELSE nullif(btrim(p_payload->>'provider'),'') END;summary_text:=nullif(btrim(p_payload->>'summary'),'');
  IF work_text IS NULL OR length(work_text)>240 OR length(shop)>240 THEN RETURN jsonb_build_object('status','invalid');END IF;
  BEGIN when_at:=(p_payload->>'performedAt')::timestamptz;EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid');END;
  IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF (scope_role='DRIVER' OR scope_role LIKE 'FLEET_%') AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
     IF line->>'unitCost' IS NOT NULL AND scope_role='FLEET_FLEET_MANAGER' THEN RAISE EXCEPTION 'manager financial write denied' USING ERRCODE='22023';END IF;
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
      IF (scope_role='DRIVER' OR scope_role LIKE 'FLEET_%') AND (paid_at<started OR (assignment_end IS NOT NULL AND paid_at>=assignment_end)) THEN RAISE EXCEPTION 'payment outside assignment' USING ERRCODE='22023';END IF;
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
 IF scope_role IN ('DRIVER','FLEET_FLEET_MANAGER') THEN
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

-- A17 company care and explicit owner-controlled A16 relationship reuse.
CREATE OR REPLACE FUNCTION scc.a16_maintenance_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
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
  IF NOT FOUND THEN
   SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role INTO g,pid,started,scope_role FROM scc.a17_record_scope(u,p_vehicle) s;
   IF NOT FOUND OR scope_role NOT IN ('FLEET_OWNER','FLEET_FLEET_MANAGER') OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  END IF;
 END IF;
 END IF;
 IF p_link IS NOT NULL AND (p_payload->>'action' IS DISTINCT FROM 'record' OR jsonb_typeof(p_payload)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(ARRAY['action','requestId','type','expiresOn','effectiveFrom','eventDate','supersedesId'])) OR p_payload->>'type' NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') OR p_payload->>'expiresOn' IS NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','PROVIDER','FLEET_OWNER') AND (p_payload IS DISTINCT FROM '{"action":"list"}'::jsonb) THEN RETURN jsonb_build_object('status','denied'); END IF;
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
    IF (scope_role='FLEET_OWNER' OR EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) AND (effective<(started AT TIME ZONE 'Asia/Bangkok')::date OR event_date<(started AT TIME ZONE 'Asia/Bangkok')::date) THEN RAISE EXCEPTION 'prior period' USING ERRCODE='22023';END IF;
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
  IF scope_role IN ('OWNER','FLEET_OWNER') THEN
  INSERT INTO scc."VehicleMaintenanceSchedule"(id,"vehicleId","periodId","taskId","ruleId","lastServiceRecordId","lastOdometerRecordId","dueDate","dueKm",state,"calculationVersion","computedAt","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,task_row.id,CASE WHEN personal_mode='NONE' THEN rule_row.id ELSE NULL END,CASE WHEN personal_mode='TARGET' THEN NULL ELSE last_service.id END,CASE WHEN safe_km IS NOT NULL THEN latest_odo.id ELSE NULL END,(assessment->>'dueDate')::date,(assessment->>'dueKm')::int,(assessment->>'state')::scc."MaintenanceState",'a06-v2',statement_timestamp(),statement_timestamp())
  ON CONFLICT("vehicleId","periodId","taskId") DO UPDATE SET "ruleId"=excluded."ruleId","lastServiceRecordId"=excluded."lastServiceRecordId","lastOdometerRecordId"=excluded."lastOdometerRecordId","dueDate"=excluded."dueDate","dueKm"=excluded."dueKm",state=excluded.state,"calculationVersion"=excluded."calculationVersion","computedAt"=excluded."computedAt","updatedAt"=excluded."updatedAt";
  END IF;
  items:=items||jsonb_build_array(assessment||jsonb_build_object('code',task_row.code,'name',task_row.name,'reason',reason,'lastServiceAt',last_service."performedAt",'actualKm',safe_km,'actualAt',CASE WHEN safe_km IS NOT NULL THEN latest_odo."occurredAt" ELSE NULL END,'planMode',personal_mode,'planRevision',coalesce(personal."personalPlanRevision",0),'personalKmInterval',personal."personalKmInterval",'personalMonthInterval',personal."personalMonthInterval",'personalNextKm',personal."personalNextKm",'personalNextDate',personal."personalNextDate",'ruleRevision',rule_row.revision,'trigger',rule_row."triggerType",'conditionNotes',rule_row."conditionNotes",'evidence',(SELECT jsonb_build_object('title',e.title,'publisher',e.publisher,'reference',e.reference,'version',e.version) FROM scc."EvidenceSource" e WHERE e.id=rule_row."evidenceId")));
 END LOOP;
 IF scope_role NOT IN ('OWNER','FLEET_OWNER') THEN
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
CREATE FUNCTION scc.a17_vehicle_owner_admission(p_garage uuid,p_user uuid) RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $owner$
DECLARE k text;
BEGIN
 SELECT ga.kind::text INTO k FROM scc."Garage" ga WHERE ga.id=p_garage AND ga."createdById"=p_user;
 IF NOT FOUND THEN RETURN false; END IF;
 IF k='PERSONAL' THEN
  PERFORM 1 FROM scc."GarageMembership" m JOIN scc."Garage" ga ON ga.id=m."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=p_user
  WHERE m."garageId"=p_garage AND m."userId"=p_user AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL FOR SHARE OF m,ga;
  RETURN FOUND;
 ELSIF k='ORGANIZATION' THEN
  -- Fleet is the canonical company authority, including a new fleet that has no generic GarageMembership.
  PERFORM 1 FROM scc."FleetOrganization" f WHERE f."garageId"=p_garage AND f.status='ACTIVE' FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;
  PERFORM 1 FROM scc."FleetMembership" m JOIN scc."Garage" ga ON ga.id=m."garageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=p_user
  WHERE m."garageId"=p_garage AND m."userId"=p_user AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL FOR SHARE OF m,ga;
  RETURN FOUND;
 END IF;
 RETURN false;
END $owner$;
REVOKE ALL ON FUNCTION scc.a17_vehicle_owner_admission(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.a16_provider_link(p_subject uuid,p_session uuid,p jsonb)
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
 -- Fleet writers serialize on organization then vehicle; do the same before relationship mutation.
 PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."Vehicle" cv ON cv."garageId"=f."garageId" WHERE cv.id=v FOR UPDATE OF f;
 SELECT ve."garageId",op.id,ga."createdById" INTO g,pid,own FROM scc."Vehicle" ve
 JOIN scc."Garage" ga ON ga.id=ve."garageId" AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById")
 JOIN scc."AppUser" a ON a.id=ga."createdById" AND a.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ve.id=v AND ve.status='ACTIVE' FOR UPDATE OF ve FOR SHARE OF op,ga,a;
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
CREATE OR REPLACE FUNCTION scc.a16_partner_workspace(p_subject uuid,p_session uuid,p jsonb)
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
  WHERE l.id=lid AND l."providerId"=pr AND l.status='ACTIVE' AND EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL JOIN scc."Garage" ga ON ga.id=v."garageId" JOIN scc."AppUser" au ON au.id=ga."createdById" AND au.status='ACTIVE' WHERE v.id=l."vehicleId" AND op.id=l."periodId" AND v.status='ACTIVE' AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById"));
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
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE'
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 WHERE l."providerId"=pr AND (cursor_id IS NULL OR l.id>cursor_id) AND (l.status='ACTIVE' OR (l.status='PENDING' AND l."expiresAt">clock_timestamp()))
 AND (state_filter='ALL' OR l.status::text=state_filter)
 AND (group_text IS NULL OR l."customerGroup"=group_text)
 AND (query_text IS NULL OR strpos(lower(coalesce(l."customerGroup",'')),query_text)>0 OR (l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") AND strpos(lower(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text)),query_text)>0))
 AND (due_filter='ALL' OR (l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") AND (
  (due_filter IN ('OVERDUE','DUE30') AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND (due_type='ALL' OR e.type::text=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE') AND (CASE WHEN due_filter='OVERDUE' THEN e."expiresOn"<today ELSE e."expiresOn" BETWEEN today AND today+30 END)))
  OR (due_filter='UNKNOWN' AND EXISTS(SELECT 1 FROM unnest(ARRAY['ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION']) dt WHERE (due_type='ALL' OR dt=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type::text=dt AND e."expiresOn" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE'))))
 )))
 ORDER BY l.id LIMIT 100 FOR SHARE OF l,v,op,og,ou
 ) q;
 RETURN jsonb_build_object('status','ready','links',records_out,'next',CASE WHEN jsonb_array_length(records_out)=100 THEN next_id END);
END $fn$;
CREATE OR REPLACE FUNCTION scc.a16_write_scope(p_user uuid,p_vehicle uuid,p_link uuid,p_category scc."ProviderReadCategory")
RETURNS TABLE(garage_id uuid,period_id uuid,started_at timestamptz,location_id uuid,provider_name text)
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $scope$
BEGIN
 PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."Vehicle" cv ON cv."garageId"=f."garageId" WHERE cv.id=p_vehicle FOR UPDATE OF f;
 RETURN QUERY SELECT v."garageId",op.id,op."startedAt",sl.id,sp.name
 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE' AND ou."authSubject" IS NOT NULL
 JOIN scc."ProviderVehicleLink" l ON l.id=p_link AND l."vehicleId"=v.id AND l."periodId"=op.id AND l.status='ACTIVE' AND l."revokedAt" IS NULL AND p_category=ANY(l."writeCategories") AND p_category=ANY(l."readCategories")
 JOIN scc."ServiceProvider" sp ON sp.id=l."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED'
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' AND pg."createdById"=p_user
 JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=p_user AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL
 JOIN LATERAL (SELECT s.id FROM scc."ServiceLocation" s WHERE s."providerId"=sp.id AND s.status<>'RETIRED' ORDER BY s.id LIMIT 1) sl ON true
 WHERE v.id=p_vehicle AND v.status='ACTIVE' FOR UPDATE OF v FOR SHARE OF op,l,ou,og,sp,pg,pm;
END $scope$;
REVOKE ALL ON FUNCTION scc.a16_maintenance_core(uuid,uuid,uuid,jsonb,uuid),scc.a16_write_scope(uuid,uuid,uuid,scc."ProviderReadCategory") FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- A17 driver capture provenance and explicit OWNER/FINANCE review, on the existing private A14 inbox.
ALTER TABLE scc."Attachment" ADD COLUMN "driverAssignmentId" uuid;
ALTER TABLE scc."Attachment" ADD CONSTRAINT "Attachment_driverAssignmentId_fkey" FOREIGN KEY ("driverAssignmentId") REFERENCES scc."FleetDriverAssignment"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE scc."Attachment" ADD CONSTRAINT "fk_Attachment_driver_scope" FOREIGN KEY ("driverAssignmentId","vehicleId","periodId","ownerUserId") REFERENCES scc."FleetDriverAssignment"(id,"vehicleId","periodId","userId") ON DELETE RESTRICT;
ALTER TABLE scc."Attachment" ADD CONSTRAINT a17_attachment_driver_capture CHECK ("driverAssignmentId" IS NULL OR ("vehicleId" IS NOT NULL AND "periodId" IS NOT NULL AND "retentionClass"='CAPTURE_VERIFICATION_TEMP'));
CREATE FUNCTION scc.a17_capture_targets(p_actor uuid,p_vehicle uuid,p_period uuid,p_assignment uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $target$
 SELECT coalesce(jsonb_agg(f ORDER BY f->>'when' DESC,f->>'id'),'[]'::jsonb)
 FROM jsonb_array_elements(scc.a14_capture_targets(p_actor,p_vehicle,p_period)) f
 WHERE p_assignment IS NOT NULL AND (
 (f->>'kind'='odometer' AND EXISTS(SELECT 1 FROM scc."OdometerRecord" x WHERE x.id=(f->>'id')::uuid AND x."driverAssignmentId"=p_assignment AND x."recordedById"=p_actor AND x."vehicleId"=p_vehicle AND x."periodId"=p_period))
 OR (f->>'kind'='expense' AND EXISTS(SELECT 1 FROM scc."Expense" x WHERE x.id=(f->>'id')::uuid AND x."driverAssignmentId"=p_assignment AND x."recordedById"=p_actor AND x."vehicleId"=p_vehicle AND x."periodId"=p_period))
 OR (f->>'kind'='service' AND EXISTS(SELECT 1 FROM scc."ServiceRecord" x WHERE x.id=(f->>'id')::uuid AND x."driverAssignmentId"=p_assignment AND x."recordedById"=p_actor AND x."vehicleId"=p_vehicle AND x."periodId"=p_period)))
$target$;
REVOKE ALL ON FUNCTION scc.a17_capture_targets(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE OR REPLACE FUNCTION scc.a14_pending_capture(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pid uuid; act text; scope_role text:='PERSONAL'; driver_assignment uuid; aid uuid; a scc."Attachment"%ROWTYPE; fact jsonb; expected jsonb; tid uuid; k text; sz bigint; digest text;
 now_at timestamptz:=date_trunc('milliseconds',clock_timestamp());
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p_payload->>'action';
 IF act IS NULL OR act NOT IN ('list','targets','get','reserve','markReady','confirm','remove','markCleared') OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key<>ALL(CASE act WHEN 'list' THEN ARRAY['action'] WHEN 'targets' THEN ARRAY['action','attachmentId'] WHEN 'reserve' THEN ARRAY['action','attachmentId','sizeBytes','checksum'] WHEN 'confirm' THEN ARRAY['action','attachmentId','fact'] ELSE ARRAY['action','attachmentId'] END) OR jsonb_typeof(j.value)<>'string') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 SELECT op.id INTO pid FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 JOIN scc."Vehicle" ve ON ve."garageId"=ga.id JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle
 AND (ve.status='ACTIVE' OR (act IN ('list','get','remove','markCleared') AND ve.status='ARCHIVED'))
 FOR SHARE OF gm,op FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.period_id,s.fleet_role,s.assignment_id INTO pid,scope_role,driver_assignment FROM scc.a17_record_scope(u,p_vehicle) s;
  IF NOT FOUND OR scope_role NOT IN ('DRIVER','FLEET_OWNER','FLEET_FINANCE') THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role='DRIVER' AND act NOT IN ('list','get','reserve','markReady') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND act='reserve' THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='list' THEN
  RETURN jsonb_build_object('status','ready','items',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'state',"evidenceState",'capturedAt',"createdAt",'verifiedFact',"captureVerifiedFact",'reviewedAt',"evidenceReviewedAt",'clearedAt',"evidenceClearedAt") ORDER BY "createdAt" DESC,id) FROM (SELECT * FROM scc."Attachment" WHERE ((scope_role='PERSONAL' AND "ownerUserId"=u AND "driverAssignmentId" IS NULL) OR (scope_role='DRIVER' AND "ownerUserId"=u AND "driverAssignmentId"=driver_assignment) OR (scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND "driverAssignmentId" IS NOT NULL)) AND "vehicleId"=p_vehicle AND "periodId"=pid AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' AND (status='ACTIVE' OR "evidenceState"='CONFIRMED_CLEARED') ORDER BY (status='ACTIVE') DESC,"createdAt" DESC,id LIMIT 20) q),'[]'::jsonb));
 END IF;
 IF act='targets' AND scope_role='PERSONAL' THEN RETURN jsonb_build_object('status','ready','targets',scc.a14_capture_targets(u,p_vehicle,pid)); END IF;
 IF coalesce(p_payload->>'attachmentId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid'); END IF;
 aid:=(p_payload->>'attachmentId')::uuid;
 SELECT * INTO a FROM scc."Attachment" WHERE id=aid AND ((scope_role='PERSONAL' AND "ownerUserId"=u AND "driverAssignmentId" IS NULL) OR (scope_role='DRIVER' AND "ownerUserId"=u AND "driverAssignmentId"=driver_assignment) OR (scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND "driverAssignmentId" IS NOT NULL)) AND "vehicleId"=p_vehicle AND "periodId"=pid AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' FOR UPDATE;
 IF act='targets' THEN
  IF a.id IS NULL OR a."evidenceState"<>'READY' THEN RETURN jsonb_build_object('status','denied'); END IF;
  RETURN jsonb_build_object('status','ready','targets',scc.a17_capture_targets(a."ownerUserId",p_vehicle,pid,a."driverAssignmentId"));
 END IF;
 IF act='reserve' THEN
  IF coalesce(p_payload->>'sizeBytes','')!~'^[0-9]{1,6}$' OR coalesce(p_payload->>'checksum','')!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  sz:=(p_payload->>'sizeBytes')::bigint;digest:=p_payload->>'checksum';
  IF sz NOT BETWEEN 4 AND 524288 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF a.id IS NOT NULL THEN
   IF a."sizeBytes"<>sz OR a.checksum<>digest THEN RETURN jsonb_build_object('status','conflict'); END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM scc."Attachment" WHERE id=aid) THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF (SELECT count(*) FROM scc."Attachment" WHERE "ownerUserId"=u AND "retentionClass" IN ('ODOMETER_VERIFICATION_TEMP','CAPTURE_VERIFICATION_TEMP') AND status='ACTIVE')>=10 THEN RETURN jsonb_build_object('status','limit'); END IF;
   PERFORM pg_advisory_xact_lock(141400,1);
   IF (SELECT count(*) FROM scc."Attachment" WHERE "retentionClass" IN ('ODOMETER_VERIFICATION_TEMP','CAPTURE_VERIFICATION_TEMP') AND status='ACTIVE')>=256 THEN RETURN jsonb_build_object('status','limit'); END IF;
   INSERT INTO scc."Attachment"(id,"ownerUserId","vehicleId","periodId","storageObjectKey","contentType","sizeBytes",checksum,"retentionClass","evidenceState","updatedAt","driverAssignmentId","createdAt")
    VALUES(aid,u,p_vehicle,pid,'a14/'||u::text||'/'||aid::text||'.jpg','image/jpeg',sz,digest,'CAPTURE_VERIFICATION_TEMP','RESERVED',now_at,driver_assignment,now_at) RETURNING * INTO a;
  END IF;
 ELSE
  IF a.id IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='markReady' THEN
   IF a."evidenceState" NOT IN ('RESERVED','READY') THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF a."evidenceState"='RESERVED' THEN
    IF to_regprocedure('scc_auth_private.a14_object_state(text)') IS NULL THEN RETURN jsonb_build_object('status','unavailable'); END IF;
    IF scc_auth_private.a14_object_state(a."storageObjectKey") IS DISTINCT FROM 'PRESENT' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."Attachment" SET "evidenceState"='READY',"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
   END IF;
  ELSIF act='confirm' THEN
   BEGIN expected:=(p_payload->>'fact')::jsonb; EXCEPTION WHEN invalid_text_representation THEN RETURN jsonb_build_object('status','invalid'); END;
   IF expected IS NULL OR jsonb_typeof(expected)<>'object' OR coalesce(expected->>'id','')!~*uuid_pattern OR coalesce(expected->>'kind','') NOT IN ('odometer','expense','service','compliance') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF a."evidenceState" IN ('CONFIRMED_PENDING_DELETE','CONFIRMED_CLEARED') THEN
    IF a."captureVerifiedFact" IS DISTINCT FROM expected THEN RETURN jsonb_build_object('status','conflict'); END IF;
   ELSE
    IF a."evidenceState"<>'READY' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    SELECT x INTO fact FROM jsonb_array_elements(CASE WHEN scope_role='PERSONAL' THEN scc.a14_capture_targets(u,p_vehicle,pid) ELSE scc.a17_capture_targets(a."ownerUserId",p_vehicle,pid,a."driverAssignmentId") END) x WHERE x=expected;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
    k:=fact->>'kind';tid:=(fact->>'id')::uuid;
    -- Canonical writer scope and AppUser/Vehicle locks are held. Insert typed association once.
    IF k='expense' THEN INSERT INTO scc."ExpenseAttachment"(id,"vehicleId","periodId","expenseId","attachmentId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,tid,aid,now_at);
    ELSIF k='service' THEN INSERT INTO scc."ServiceAttachment"(id,"vehicleId","periodId","serviceRecordId","attachmentId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,tid,aid,now_at);
    ELSIF k='compliance' THEN INSERT INTO scc."VehicleComplianceAttachment"(id,"vehicleId","periodId","expiryId","attachmentId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,tid,aid,now_at); END IF;
    UPDATE scc."Attachment" SET "evidenceState"='CONFIRMED_PENDING_DELETE',"captureVerifiedFact"=fact,"odometerRecordId"=CASE WHEN k='odometer' THEN tid ELSE NULL END,
     "evidenceReviewedKm"=CASE WHEN k='odometer' THEN (fact->>'value')::int ELSE NULL END,"evidenceReviewerId"=u,"evidenceReviewedAt"=now_at,"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
    INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
     VALUES(gen_random_uuid(),u,'A14_CAPTURE_CONFIRMED','Attachment',aid::text,now_at,aid::text,jsonb_build_object('vehicleId',p_vehicle,'periodId',pid,'targetId',tid,'kind',k),now_at);
   END IF;
  ELSIF act='remove' THEN
   IF a."evidenceState" NOT IN ('RESERVED','READY','REMOVAL_PENDING_DELETE','REMOVED') THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF a."evidenceState" IN ('RESERVED','READY') THEN UPDATE scc."Attachment" SET "evidenceState"='REMOVAL_PENDING_DELETE',"updatedAt"=now_at WHERE id=aid RETURNING * INTO a; END IF;
  ELSIF act='markCleared' THEN
   IF a."evidenceState" NOT IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE','CONFIRMED_CLEARED','REMOVED') THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF a."evidenceState" IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE') THEN
    IF to_regprocedure('scc_auth_private.a14_object_state(text)') IS NULL THEN RETURN jsonb_build_object('status','unavailable'); END IF;
    IF scc_auth_private.a14_object_state(a."storageObjectKey") IS DISTINCT FROM 'ABSENT' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."Attachment" SET "evidenceState"=CASE a."evidenceState" WHEN 'CONFIRMED_PENDING_DELETE' THEN 'CONFIRMED_CLEARED' ELSE 'REMOVED' END,status='ARCHIVED',"evidenceClearedAt"=now_at,"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
   END IF;
  END IF;
 END IF;
 RETURN jsonb_build_object('status','ready','capture',jsonb_build_object('id',a.id,'state',a."evidenceState",'capturedAt',a."createdAt",'sizeBytes',a."sizeBytes",'checksum',a.checksum,'objectKey',a."storageObjectKey",'verifiedFact',a."captureVerifiedFact",'reviewedAt',a."evidenceReviewedAt",'clearedAt',a."evidenceClearedAt"));
END $fn$;
REVOKE ALL ON FUNCTION scc.a14_pending_capture(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.a14_pending_capture(uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
