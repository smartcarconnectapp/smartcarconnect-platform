-- M53: independent company staff capabilities and vehicle-specific driving grants.
BEGIN;
CREATE TABLE scc.company_staff_capability (
 membership_id uuid PRIMARY KEY REFERENCES scc."FleetMembership"(id) ON DELETE RESTRICT,
 membership_invitation_id uuid,
 membership_joined_at timestamptz(3) NOT NULL,
 capabilities text[] NOT NULL,
 updated_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 updated_at timestamptz(3) NOT NULL DEFAULT statement_timestamp(),
 CONSTRAINT company_staff_capability_allowed CHECK (
  cardinality(capabilities)<=4 AND array_position(capabilities,NULL) IS NULL AND
  capabilities <@ ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_READ','EXPENSE_APPEND']::text[]
 )
);
CREATE TABLE scc.company_vehicle_driver_grant (
 id uuid PRIMARY KEY,
 organization_id uuid NOT NULL REFERENCES scc."FleetOrganization"(id) ON DELETE RESTRICT,
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE RESTRICT,
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE RESTRICT,
 recipient_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 issued_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 issued_at timestamptz(3) NOT NULL,
 invite_until timestamptz(3) NOT NULL,
 ends_at timestamptz(3),
 accepted_at timestamptz(3),
 closed_at timestamptz(3),
 CONSTRAINT company_driver_distinct_actor CHECK (recipient_id<>issued_by),
 CONSTRAINT company_driver_expiry CHECK (invite_until>issued_at AND (ends_at IS NULL OR ends_at>issued_at)),
 CONSTRAINT company_driver_accept_time CHECK (accepted_at IS NULL OR (accepted_at>=issued_at AND accepted_at<invite_until AND (ends_at IS NULL OR accepted_at<ends_at)))
);
CREATE INDEX company_driver_recipient_idx ON scc.company_vehicle_driver_grant(recipient_id,issued_at DESC,id);
CREATE INDEX company_driver_scope_idx ON scc.company_vehicle_driver_grant(organization_id,vehicle_id,period_id,recipient_id) WHERE closed_at IS NULL;
ALTER TABLE scc.company_staff_capability ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.company_vehicle_driver_grant ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE scc.company_staff_capability,scc.company_vehicle_driver_grant FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_access_action(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $access$
DECLARE op text; allowed text[]; caps text[]; actor uuid; org uuid; garage uuid; v uuid; period uuid;
 target uuid; ref uuid; until_at timestamptz(3); t timestamptz(3); member scc."FleetMembership"%ROWTYPE;
 target_member scc."FleetMembership"%ROWTYPE; invite scc.company_vehicle_driver_grant%ROWTYPE; items jsonb; owner_ok boolean;
 deny constant jsonb:='{"status":"denied"}'; bad constant jsonb:='{"status":"invalid"}'; conflict constant jsonb:='{"status":"conflict"}';
 pat constant text:='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN deny;END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN deny;END IF;
 IF jsonb_typeof(p) IS DISTINCT FROM 'object' THEN RETURN bad;END IF;
 op:=p->>'action';
 allowed:=CASE op WHEN 'company-staff-set' THEN ARRAY['action','organizationId','membershipId','capabilities']
 WHEN 'company-staff-read' THEN ARRAY['action','organizationId','membershipId']
 WHEN 'company-staff-check' THEN ARRAY['action','organizationId','vehicleId','periodId','capability']
 WHEN 'company-driver-issue' THEN ARRAY['action','organizationId','vehicleId','periodId','recipientCode','invitationId','endsAt']
 WHEN 'company-driver-accept' THEN ARRAY['action','organizationId','invitationId']
 WHEN 'company-driver-close' THEN ARRAY['action','organizationId','invitationId']
 WHEN 'company-driver-mine' THEN ARRAY['action']
 WHEN 'company-driver-list' THEN ARRAY['action','organizationId','vehicleId','periodId']
 WHEN 'company-driver-check' THEN ARRAY['action','organizationId','vehicleId','periodId'] END;
 IF allowed IS NULL OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(allowed)) THEN RETURN bad;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('organizationId','membershipId','vehicleId','periodId','recipientCode','invitationId')
 AND (jsonb_typeof(j.value)<>'string' OR (j.value#>>'{}')!~*pat)) THEN RETURN bad;END IF;
 t:=clock_timestamp();
 IF op='company-driver-mine' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."issuedAt" DESC,q."invitationId"),'[]') INTO items FROM (
   SELECT d.id AS "invitationId",o.id AS "organizationId",o."displayName" AS "organizationName",d.vehicle_id AS "vehicleId",
   d.period_id AS "periodId",coalesce(nullif(c.nickname,''),nullif(concat_ws(' ',c."enteredMake",c."enteredModel"),''),'รถบริษัท') AS "vehicleName",
   d.issued_at AS "issuedAt",d.ends_at AS "endsAt",CASE WHEN d.accepted_at IS NULL THEN 'PENDING' ELSE 'ACTIVE' END AS state
   FROM scc.company_vehicle_driver_grant d JOIN scc."FleetOrganization" o ON o.id=d.organization_id AND o.status='ACTIVE'
   JOIN scc."Vehicle" c ON c.id=d.vehicle_id AND c."garageId"=o."garageId" AND c.status='ACTIVE'
   JOIN scc."VehicleOwnershipPeriod" h ON h.id=d.period_id AND h."vehicleId"=c.id AND h."garageId"=o."garageId" AND h."endedAt" IS NULL
   WHERE d.recipient_id=actor AND d.closed_at IS NULL AND (d.ends_at IS NULL OR d.ends_at>t)
   AND (d.accepted_at IS NOT NULL OR d.invite_until>t) ORDER BY d.issued_at DESC,d.id LIMIT 100
  ) q;
  RETURN jsonb_build_object('status','ready','items',items);
 END IF;
 org:=(p->>'organizationId')::uuid;
 IF org IS NULL THEN RETURN bad;END IF;
 SELECT "garageId" INTO garage FROM scc."FleetOrganization" WHERE id=org AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN deny;END IF;
 t:=clock_timestamp();
 SELECT * INTO member FROM scc."FleetMembership" WHERE "garageId"=garage AND "userId"=actor
 AND status='ACTIVE' AND "revokedAt" IS NULL FOR SHARE;
 owner_ok:=coalesce(member.role='OWNER',false);
 IF op IN ('company-staff-set','company-staff-read') THEN
  IF NOT owner_ok THEN RETURN deny;END IF;
  ref:=(p->>'membershipId')::uuid;
  SELECT * INTO target_member FROM scc."FleetMembership" WHERE id=ref AND "garageId"=garage AND role IN ('FINANCE','FLEET_MANAGER')
  AND status='ACTIVE' AND "revokedAt" IS NULL FOR SHARE;
  IF NOT FOUND THEN RETURN deny;END IF;
  IF op='company-staff-set' THEN
   IF jsonb_typeof(p->'capabilities') IS DISTINCT FROM 'array' THEN RETURN bad;END IF;
   IF jsonb_array_length(p->'capabilities')>4 THEN RETURN bad;END IF;
   IF EXISTS(SELECT 1 FROM jsonb_array_elements(p->'capabilities') x WHERE jsonb_typeof(x)<>'string') THEN RETURN bad;END IF;
   SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::text[]) INTO caps FROM jsonb_array_elements_text(p->'capabilities') x;
   IF cardinality(caps)<>jsonb_array_length(p->'capabilities') OR NOT caps <@ ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_READ','EXPENSE_APPEND'] THEN RETURN bad;END IF;
   INSERT INTO scc.company_staff_capability(membership_id,membership_invitation_id,membership_joined_at,capabilities,updated_by,updated_at)
    VALUES(ref,target_member."invitationId",target_member."joinedAt",caps,actor,t)
    ON CONFLICT (membership_id) DO UPDATE SET membership_invitation_id=excluded.membership_invitation_id,membership_joined_at=excluded.membership_joined_at,capabilities=excluded.capabilities,updated_by=excluded.updated_by,updated_at=excluded.updated_at
    WHERE (scc.company_staff_capability.membership_invitation_id,scc.company_staff_capability.membership_joined_at,scc.company_staff_capability.capabilities)
     IS DISTINCT FROM (excluded.membership_invitation_id,excluded.membership_joined_at,excluded.capabilities);
   IF FOUND THEN
    INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
     VALUES(gen_random_uuid(),actor,'COMPANY_STAFF_CAPABILITIES_SET','FleetMembership',ref::text,t,t);
   END IF;
  ELSE
   SELECT capabilities INTO caps FROM scc.company_staff_capability WHERE membership_id=ref AND membership_invitation_id IS NOT DISTINCT FROM target_member."invitationId" AND membership_joined_at=target_member."joinedAt";
  END IF;
  RETURN jsonb_build_object('status','ready','capabilities',coalesce(caps,ARRAY[]::text[]));
 END IF;
 v:=(p->>'vehicleId')::uuid;period:=(p->>'periodId')::uuid;ref:=(p->>'invitationId')::uuid;
 IF op IN ('company-driver-accept','company-driver-close') THEN
  IF ref IS NULL THEN RETURN bad;END IF;
  SELECT * INTO invite FROM scc.company_vehicle_driver_grant WHERE id=ref AND organization_id=org FOR UPDATE;
  IF NOT FOUND OR (op='company-driver-accept' AND invite.recipient_id<>actor)
  OR (op='company-driver-close' AND NOT owner_ok AND invite.recipient_id<>actor) THEN RETURN deny;END IF;
  IF op='company-driver-close' THEN
   IF invite.closed_at IS NOT NULL THEN RETURN jsonb_build_object('status','ready','invitationId',ref,'state','CLOSED');END IF;
   UPDATE scc.company_vehicle_driver_grant SET closed_at=t WHERE id=ref;
  ELSE
   v:=invite.vehicle_id;period:=invite.period_id;
  END IF;
 END IF;
 IF op<>'company-driver-close' THEN
  IF v IS NULL OR period IS NULL THEN RETURN bad;END IF;
  PERFORM 1 FROM scc."Vehicle" c JOIN scc."VehicleOwnershipPeriod" h ON h.id=period AND h."vehicleId"=c.id
   AND h."garageId"=garage AND h."endedAt" IS NULL WHERE c.id=v AND c."garageId"=garage AND c.status='ACTIVE' FOR SHARE OF c,h;
  IF NOT FOUND THEN RETURN deny;END IF;
  t:=clock_timestamp();
 END IF;
 IF op='company-staff-check' THEN
  IF coalesce(p->>'capability','') NOT IN ('CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_READ','EXPENSE_APPEND') THEN RETURN bad;END IF;
  IF NOT owner_ok AND (member.role IS NULL OR member.role NOT IN ('FINANCE','FLEET_MANAGER') OR NOT EXISTS(
   SELECT 1 FROM scc.company_staff_capability WHERE membership_id=member.id AND membership_invitation_id IS NOT DISTINCT FROM member."invitationId" AND membership_joined_at=member."joinedAt" AND (p->>'capability')=ANY(capabilities)
  )) THEN RETURN deny;END IF;
  RETURN '{"status":"ready"}';
 END IF;
 IF op='company-driver-list' THEN
  IF NOT owner_ok THEN RETURN deny;END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."issuedAt" DESC,q."invitationId"),'[]') INTO items FROM (
   SELECT d.id AS "invitationId",ppl."displayName" AS "recipientName",right(d.recipient_id::text,8) AS "accountSuffix",
    d.issued_at AS "issuedAt",d.ends_at AS "endsAt",CASE WHEN d.accepted_at IS NULL THEN 'PENDING' ELSE 'ACTIVE' END AS state
   FROM scc.company_vehicle_driver_grant d JOIN scc."AppUser" ppl ON ppl.id=d.recipient_id AND ppl.status='ACTIVE'
   WHERE d.organization_id=org AND d.vehicle_id=v AND d.period_id=period AND d.closed_at IS NULL
   AND (d.ends_at IS NULL OR d.ends_at>t) AND (d.accepted_at IS NOT NULL OR d.invite_until>t)
   ORDER BY d.issued_at DESC,d.id LIMIT 100
  ) q;
  RETURN jsonb_build_object('status','ready','items',items);
 END IF;
 IF op='company-driver-check' THEN
  IF NOT EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant d WHERE d.organization_id=org AND d.vehicle_id=v
   AND d.period_id=period AND d.recipient_id=actor AND d.accepted_at IS NOT NULL AND d.closed_at IS NULL
   AND (d.ends_at IS NULL OR d.ends_at>t)) THEN RETURN deny;END IF;
  RETURN '{"status":"ready"}';
 END IF;
 IF op='company-driver-issue' THEN
  IF NOT owner_ok THEN RETURN deny;END IF;
  target:=(p->>'recipientCode')::uuid;
  IF target IS NULL OR ref IS NULL OR (p?'endsAt' AND p->'endsAt'<>'null'::jsonb AND (jsonb_typeof(p->'endsAt')<>'string'
   OR p->>'endsAt' !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{1,3})?Z$')) THEN RETURN bad;END IF;
  IF target=actor OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=target AND status='ACTIVE' AND "authSubject" IS NOT NULL) THEN RETURN deny;END IF;
  BEGIN until_at:=(p->>'endsAt')::timestamptz; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN bad;END;
  SELECT * INTO invite FROM scc.company_vehicle_driver_grant WHERE id=ref;
  IF FOUND THEN
   IF invite.organization_id=org AND invite.vehicle_id=v AND invite.period_id=period AND invite.recipient_id=target
    AND invite.issued_by=actor AND invite.ends_at IS NOT DISTINCT FROM until_at AND invite.closed_at IS NULL
    AND (invite.ends_at IS NULL OR invite.ends_at>t) AND (invite.accepted_at IS NOT NULL OR invite.invite_until>t)
    THEN RETURN jsonb_build_object('status','ready','invitationId',ref,'state',CASE WHEN invite.accepted_at IS NULL THEN 'PENDING' ELSE 'ACTIVE' END);END IF;
   RETURN conflict;
  END IF;
  IF until_at IS NOT NULL AND until_at<=t THEN RETURN bad;END IF;
  IF EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant d WHERE d.organization_id=org AND d.vehicle_id=v
   AND d.period_id=period AND d.recipient_id=target AND d.closed_at IS NULL AND (d.ends_at IS NULL OR d.ends_at>t)
   AND (d.accepted_at IS NOT NULL OR d.invite_until>t)) THEN RETURN conflict;END IF;
  INSERT INTO scc.company_vehicle_driver_grant(id,organization_id,vehicle_id,period_id,recipient_id,issued_by,issued_at,invite_until,ends_at)
  VALUES(ref,org,v,period,target,actor,t,t+interval '48 hours',until_at) ON CONFLICT (id) DO NOTHING;
  IF NOT FOUND THEN RETURN conflict;END IF;
 ELSIF op='company-driver-accept' THEN
  IF invite.closed_at IS NOT NULL OR (invite.ends_at IS NOT NULL AND invite.ends_at<=t) THEN RETURN conflict;END IF;
  IF invite.accepted_at IS NOT NULL THEN RETURN jsonb_build_object('status','ready','invitationId',ref,'state','ACTIVE');END IF;
  IF invite.invite_until<=t THEN RETURN conflict;END IF;
  UPDATE scc.company_vehicle_driver_grant SET accepted_at=t WHERE id=ref;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
 VALUES(gen_random_uuid(),actor,upper(replace(op,'-','_')),'CompanyVehicleDriver',ref::text,t,t);
 RETURN jsonb_build_object('status','ready','invitationId',ref,'state',CASE op WHEN 'company-driver-issue' THEN 'PENDING' WHEN 'company-driver-accept' THEN 'ACTIVE' ELSE 'CLOSED' END);
END $access$;
REVOKE ALL ON FUNCTION scc.company_access_action(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.company_access_action(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
