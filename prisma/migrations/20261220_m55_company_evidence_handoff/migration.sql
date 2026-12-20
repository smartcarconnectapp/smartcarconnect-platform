BEGIN;
-- New grants do not acquire photo/record authority by accepting a drive invitation.
ALTER TABLE scc.company_vehicle_driver_grant ADD COLUMN evidence_capabilities text[] NOT NULL DEFAULT '{}',
 ADD CONSTRAINT company_driver_evidence_capabilities CHECK (cardinality(evidence_capabilities)<=6 AND array_position(evidence_capabilities,NULL) IS NULL
 AND evidence_capabilities <@ ARRAY['CAPTURE_SUBMIT','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND']);
ALTER TABLE scc.company_staff_capability DROP CONSTRAINT company_staff_capability_allowed,
 ADD CONSTRAINT company_staff_capability_allowed CHECK (cardinality(capabilities)<=8 AND array_position(capabilities,NULL) IS NULL
 AND capabilities <@ ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_READ','EXPENSE_APPEND','ODOMETER_APPEND','ENERGY_APPEND','SERVICE_APPEND','DOCUMENT_APPEND']);
ALTER TABLE scc.vehicle_evidence_handoff ADD COLUMN company_organization_id uuid REFERENCES scc."FleetOrganization"(id) ON DELETE RESTRICT;

CREATE FUNCTION scc.company_handoff_lock(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid)
RETURNS TABLE(actor_id uuid,company_id uuid,garage_id uuid,period_id uuid)
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $lock$
DECLARE actor uuid; org uuid; g uuid;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN;END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN;END IF;
 SELECT o.id,o."garageId" INTO org,g FROM scc."FleetOrganization" o JOIN scc."Vehicle" v ON v."garageId"=o."garageId"
 WHERE v.id=p_vehicle AND v.status='ACTIVE' AND o.status='ACTIVE' FOR UPDATE OF o;
 IF NOT FOUND THEN RETURN;END IF;
 PERFORM 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" h ON h.id=p_period AND h."vehicleId"=v.id AND h."garageId"=g
 WHERE v.id=p_vehicle AND v."garageId"=g AND v.status='ACTIVE' AND h."endedAt" IS NULL AND h."startedAt"<=clock_timestamp() FOR UPDATE OF v FOR SHARE OF h;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN;END IF;
 RETURN QUERY SELECT actor,org,g,p_period;
END $lock$;
REVOKE ALL ON FUNCTION scc.company_handoff_lock(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_scope(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_capability text)
RETURNS TABLE(actor_id uuid,grant_id uuid,garage_id uuid,period_id uuid)
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $scope$
DECLARE x record; ref uuid;
BEGIN
 SELECT * INTO x FROM scc.company_handoff_lock(p_subject,p_session,p_vehicle,p_period);
 IF NOT FOUND THEN RETURN;END IF;
 SELECT c.membership_id INTO ref FROM scc.company_staff_capability c JOIN scc."FleetMembership" m ON m.id=c.membership_id
 WHERE m."garageId"=x.garage_id AND m."userId"=x.actor_id AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 AND m.role IN ('FINANCE','FLEET_MANAGER') AND c.membership_joined_at=m."joinedAt" AND c.membership_invitation_id IS NOT DISTINCT FROM m."invitationId"
 AND p_capability=ANY(c.capabilities);
 IF ref IS NULL THEN
  SELECT id INTO ref FROM scc.company_vehicle_driver_grant d WHERE d.organization_id=x.company_id AND d.vehicle_id=p_vehicle AND d.period_id=p_period
  AND d.recipient_id=x.actor_id AND d.accepted_at IS NOT NULL AND d.closed_at IS NULL AND (d.ends_at IS NULL OR d.ends_at>clock_timestamp())
  AND (p_capability='DRIVE' OR p_capability=ANY(d.evidence_capabilities)) ORDER BY d.accepted_at DESC,d.id LIMIT 1;
 END IF;
 IF ref IS NOT NULL THEN RETURN QUERY SELECT x.actor_id,ref,x.garage_id,p_period;END IF;
END $scope$;
REVOKE ALL ON FUNCTION scc.company_handoff_scope(uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_policy_owner(p_actor uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $owner$
 SELECT EXISTS(SELECT 1 FROM scc."FleetMembership" m JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId" AND o.status='ACTIVE'
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=o."garageId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" h ON h.id=p_period AND h."vehicleId"=v.id AND h."garageId"=o."garageId" AND h."endedAt" IS NULL
 JOIN scc."AppUser" u ON u.id=m."userId" AND u.status='ACTIVE'
 WHERE m."garageId"=p_garage AND m."userId"=p_actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL);
$owner$;
REVOKE ALL ON FUNCTION scc.company_handoff_policy_owner(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_has_accountant(p_vehicle uuid,p_period uuid)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $account$
 SELECT EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" h ON h.id=p_period AND h."vehicleId"=v.id AND h."garageId"=v."garageId" AND h."endedAt" IS NULL
 JOIN scc."FleetOrganization" o ON o."garageId"=v."garageId" AND o.status='ACTIVE'
 JOIN scc."FleetMembership" m ON m."garageId"=o."garageId" AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m.role IN ('FINANCE','FLEET_MANAGER')
 JOIN scc."AppUser" u ON u.id=m."userId" AND u.status='ACTIVE'
 JOIN scc.company_staff_capability c ON c.membership_id=m.id AND c.membership_joined_at=m."joinedAt" AND c.membership_invitation_id IS NOT DISTINCT FROM m."invitationId"
 WHERE v.id=p_vehicle AND v.status='ACTIVE' AND c.capabilities @> ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']);
$account$;
REVOKE ALL ON FUNCTION scc.company_handoff_has_accountant(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_sole_driver(p_vehicle uuid,p_period uuid,p_actor uuid)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $sole$
 SELECT count(*)=1 AND coalesce(bool_and(k=p_actor),false) FROM (
  SELECT d.recipient_id k FROM scc.company_vehicle_driver_grant d JOIN scc."AppUser" u ON u.id=d.recipient_id AND u.status='ACTIVE'
  JOIN scc."FleetOrganization" o ON o.id=d.organization_id AND o.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=d.vehicle_id AND v."garageId"=o."garageId" AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" h ON h.id=d.period_id AND h."vehicleId"=v.id AND h."garageId"=o."garageId" AND h."endedAt" IS NULL
  WHERE d.vehicle_id=p_vehicle AND d.period_id=p_period AND d.accepted_at IS NOT NULL AND d.closed_at IS NULL AND (d.ends_at IS NULL OR d.ends_at>clock_timestamp())
  UNION SELECT f.user_id FROM scc.vehicle_handoff_current_fleet_drivers(p_vehicle,p_period) f
 ) actors;
$sole$;
REVOKE ALL ON FUNCTION scc.company_handoff_sole_driver(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_owner_action(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_action text,p_request uuid,p_caps text[],p_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $admin$
DECLARE x record; caps text[]; mode_now text; t timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('policy-read','policy-set','member-read','member-set')
 OR (p_action LIKE 'policy-%' AND p_request IS NOT NULL) OR (p_action LIKE 'member-%' AND p_request IS NULL)
 OR (p_action<>'member-set' AND p_caps IS NOT NULL) OR (p_action<>'policy-set' AND p_mode IS NOT NULL)
 THEN RETURN '{"status":"invalid"}';END IF;
 SELECT * INTO x FROM scc.company_handoff_lock(p_subject,p_session,p_vehicle,p_period);
 IF NOT FOUND OR NOT scc.company_handoff_policy_owner(x.actor_id,p_vehicle,p_period,x.garage_id) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action='policy-read' THEN
  SELECT mode INTO mode_now FROM scc.vehicle_handoff_policy WHERE vehicle_id=p_vehicle AND period_id=p_period AND garage_id=x.garage_id;
  RETURN jsonb_build_object('status','ready','mode',mode_now,'accountantAssigned',scc.company_handoff_has_accountant(p_vehicle,p_period));
 ELSIF p_action='policy-set' THEN
  IF p_mode IS NULL OR p_mode NOT IN ('SELF','ACCOUNTING') THEN RETURN '{"status":"invalid"}';END IF;
  INSERT INTO scc.vehicle_handoff_policy(vehicle_id,period_id,garage_id,manager_id,mode) VALUES(p_vehicle,p_period,x.garage_id,x.actor_id,p_mode)
  ON CONFLICT(vehicle_id,period_id) DO UPDATE SET mode=excluded.mode,manager_id=excluded.manager_id,updated_at=clock_timestamp();
  IF p_mode='ACCOUNTING' THEN UPDATE scc.vehicle_evidence_handoff SET requires_accounting=true WHERE vehicle_id=p_vehicle AND period_id=p_period AND company_organization_id=x.company_id AND state='PENDING';END IF;
 ELSE
  t:=clock_timestamp();
  SELECT evidence_capabilities INTO caps FROM scc.company_vehicle_driver_grant WHERE id=p_request AND organization_id=x.company_id AND vehicle_id=p_vehicle
   AND period_id=p_period AND accepted_at IS NOT NULL AND closed_at IS NULL AND (ends_at IS NULL OR ends_at>t) FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
  IF p_action='member-read' THEN RETURN jsonb_build_object('status','ready','capabilities',caps);END IF;
  IF p_caps IS NULL OR array_position(p_caps,NULL) IS NOT NULL OR cardinality(p_caps)>6
  OR NOT p_caps <@ ARRAY['CAPTURE_SUBMIT','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND']
  OR cardinality(p_caps)<>(SELECT count(DISTINCT c) FROM unnest(p_caps) c) THEN RETURN '{"status":"invalid"}';END IF;
  UPDATE scc.company_vehicle_driver_grant SET evidence_capabilities=p_caps WHERE id=p_request;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
 VALUES(gen_random_uuid(),x.actor_id,'COMPANY_HANDOFF_'||upper(replace(p_action,'-','_')),'CompanyVehicleEvidence',coalesce(p_request,p_vehicle)::text,clock_timestamp(),clock_timestamp());
 RETURN '{"status":"ready"}';
END $admin$;
REVOKE ALL ON FUNCTION scc.company_handoff_owner_action(uuid,uuid,uuid,uuid,text,uuid,text[],text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.company_handoff_owner_action(uuid,uuid,uuid,uuid,text,uuid,text[],text) TO scc_app_login;

CREATE OR REPLACE FUNCTION scc.company_access_action(p_subject uuid,p_session uuid,p jsonb)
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
   IF jsonb_array_length(p->'capabilities')>8 THEN RETURN bad;END IF;
   IF EXISTS(SELECT 1 FROM jsonb_array_elements(p->'capabilities') x WHERE jsonb_typeof(x)<>'string') THEN RETURN bad;END IF;
   SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::text[]) INTO caps FROM jsonb_array_elements_text(p->'capabilities') x;
   IF cardinality(caps)<>jsonb_array_length(p->'capabilities') OR NOT caps <@ ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_READ','EXPENSE_APPEND','ODOMETER_APPEND','ENERGY_APPEND','SERVICE_APPEND','DOCUMENT_APPEND'] THEN RETURN bad;END IF;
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
  IF coalesce(p->>'capability','') NOT IN ('CAPTURE_REVIEW','ACCOUNTING_CONFIRM','EXPENSE_READ','EXPENSE_APPEND','ODOMETER_APPEND','ENERGY_APPEND','SERVICE_APPEND','DOCUMENT_APPEND') THEN RETURN bad;END IF;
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

CREATE FUNCTION scc.company_handoff_open(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_type text,p_with_photo boolean)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE g record; pol scc.vehicle_handoff_policy%ROWTYPE; existing scc.vehicle_evidence_handoff%ROWTYPE; cap text;
BEGIN
 IF p_job IS NULL OR p_type IS NULL OR p_type NOT IN ('ODOMETER','FUEL','CHARGING','EXPENSE','OIL_CHANGE','TIMING_BELT','TIRES','BRAKES','SERVICE','TAX','INSURANCE') OR p_with_photo IS NULL
 THEN RETURN 'invalid'; END IF;
 cap:=CASE WHEN p_with_photo THEN 'CAPTURE_SUBMIT'
  WHEN p_type='ODOMETER' THEN 'ODOMETER_APPEND' WHEN p_type IN ('FUEL','CHARGING') THEN 'ENERGY_APPEND'
  WHEN p_type='EXPENSE' THEN 'EXPENSE_APPEND' WHEN p_type IN ('TAX','INSURANCE') THEN 'DOCUMENT_APPEND' ELSE 'SERVICE_APPEND' END;
 SELECT * INTO g FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,cap);
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO pol FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.garage_id=g.garage_id FOR SHARE;
 IF NOT FOUND OR NOT scc.company_handoff_policy_owner(pol.manager_id,p_vehicle,p_period,pol.garage_id) THEN RETURN 'denied'; END IF;
 IF NOT p_with_photo AND (pol.mode<>'SELF' OR scc.company_handoff_has_accountant(p_vehicle,p_period) OR NOT scc.company_handoff_sole_driver(p_vehicle,p_period,g.actor_id)
 OR NOT EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant d JOIN scc."FleetOrganization" o ON o.id=d.organization_id AND o."garageId"=g.garage_id
 WHERE d.vehicle_id=p_vehicle AND d.period_id=p_period AND d.recipient_id=g.actor_id AND d.accepted_at IS NOT NULL
 AND d.closed_at IS NULL AND (d.ends_at IS NULL OR d.ends_at>clock_timestamp()) AND cap=ANY(d.evidence_capabilities)))
 THEN RETURN 'denied'; END IF;
 SELECT * INTO existing FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NOT NULL AND w.id=p_job;
 IF FOUND THEN
  IF existing.vehicle_id=p_vehicle AND existing.period_id=p_period AND existing.submitted_by=g.actor_id AND existing.event_type=p_type THEN
   RETURN CASE WHEN existing.state='PENDING' THEN 'ready' ELSE 'conflict' END;
  END IF;
  RETURN 'conflict';
 END IF;
 INSERT INTO scc.vehicle_evidence_handoff(id,vehicle_id,period_id,garage_id,submitted_by,event_type,requires_accounting,company_organization_id)
 VALUES(p_job,p_vehicle,p_period,g.garage_id,g.actor_id,p_type,pol.mode='ACCOUNTING' OR scc.company_handoff_has_accountant(p_vehicle,p_period),(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=g.garage_id));
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;
REVOKE ALL ON FUNCTION scc.company_handoff_open(uuid,uuid,uuid,uuid,uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_reserve_photo(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_photo uuid,p_kind text,p_size integer,p_digest text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; photo scc.vehicle_evidence_photo%ROWTYPE;
BEGIN
 IF p_photo IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ODOMETER','BILL') OR p_size IS NULL OR p_size NOT BETWEEN 16 AND 524288 OR p_digest IS NULL OR p_digest!~'^[0-9a-f]{64}$'
 THEN RETURN 'invalid'; END IF;
 SELECT s.actor_id INTO who FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT') s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NOT NULL AND id=p_job AND vehicle_id=p_vehicle AND period_id=p_period AND submitted_by=who FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.state<>'PENDING' THEN RETURN 'conflict'; END IF;
 SELECT * INTO photo FROM scc.vehicle_evidence_photo WHERE id=p_photo;
 IF FOUND THEN RETURN CASE WHEN photo.job_id=p_job AND photo.kind=p_kind AND photo.size_bytes=p_size AND photo.checksum=p_digest THEN 'ready' ELSE 'conflict' END; END IF;
 IF p_kind='BILL' AND (SELECT count(*) FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND kind='BILL')>=8 THEN RETURN 'limit'; END IF;
 INSERT INTO scc.vehicle_evidence_photo(id,job_id,kind,object_key,size_bytes,checksum)
 VALUES(p_photo,p_job,p_kind,'vehicle-handoff/'||p_job::text||'/'||p_photo::text||'.jpg',p_size,p_digest);
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;
REVOKE ALL ON FUNCTION scc.company_handoff_reserve_photo(uuid,uuid,uuid,uuid,uuid,uuid,text,integer,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_finish(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_record uuid)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; policy scc.vehicle_handoff_policy%ROWTYPE;
 needed text; target_kind text;
BEGIN
 SELECT * INTO policy FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 -- Resolve capabilities (locks the car and the grant) before locking the work item.
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NOT NULL AND id=p_job AND vehicle_id=p_vehicle AND period_id=p_period;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 target_kind:=CASE item.event_type WHEN 'ODOMETER' THEN 'odometer' WHEN 'FUEL' THEN 'expense' WHEN 'CHARGING' THEN 'expense'
  WHEN 'EXPENSE' THEN 'expense' WHEN 'TAX' THEN 'document' WHEN 'INSURANCE' THEN 'document' ELSE 'service' END;
 needed:=CASE WHEN item.event_type IN ('FUEL','CHARGING') THEN 'ENERGY_APPEND' WHEN target_kind='odometer' THEN 'ODOMETER_APPEND'
  WHEN target_kind='service' THEN 'SERVICE_APPEND' WHEN target_kind='document' THEN 'DOCUMENT_APPEND' ELSE 'EXPENSE_APPEND' END;
 SELECT s.actor_id INTO who FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,needed) s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO policy FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period FOR SHARE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NOT NULL AND id=p_job AND vehicle_id=p_vehicle AND period_id=p_period FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.requires_accounting OR policy.mode='ACCOUNTING' OR scc.company_handoff_has_accountant(p_vehicle,p_period) THEN
  IF who=item.submitted_by OR NOT EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
   OR NOT EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
  THEN RETURN 'denied'; END IF;
 ELSE
  IF who<>item.submitted_by OR NOT scc.company_handoff_sole_driver(p_vehicle,p_period,who) THEN RETURN 'denied'; END IF;
 END IF;
 IF item.state<>'PENDING' THEN
  RETURN CASE WHEN item.recorded_by=who AND p_record=coalesce(item.odometer_id,item.expense_id,item.service_id,item.document_id) THEN 'ready' ELSE 'conflict' END;
 END IF;
 IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND received_at IS NULL) THEN RETURN 'conflict'; END IF;
 IF (item.requires_accounting OR policy.mode='ACCOUNTING' OR scc.company_handoff_has_accountant(p_vehicle,p_period)) AND NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job)
 THEN RETURN 'conflict'; END IF;
 IF target_kind='odometer' THEN
  PERFORM 1 FROM scc."OdometerRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r."correctionOfId" IS NULL AND r."resetReason" IS NULL;
 ELSIF target_kind='expense' THEN
  PERFORM 1 FROM scc."Expense" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE'
   AND r.kind::text=CASE WHEN item.event_type='EXPENSE' THEN 'GENERAL' ELSE item.event_type END;
 ELSIF target_kind='service' THEN
  PERFORM 1 FROM scc."ServiceRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE';
 ELSE
  PERFORM 1 FROM scc."VehicleDocumentExpiry" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE'
   AND ((item.event_type='TAX' AND r.type IN ('ROAD_TAX','INSPECTION')) OR (item.event_type='INSURANCE' AND r.type IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')));
 END IF;
 IF NOT FOUND THEN RETURN 'conflict'; END IF;
 UPDATE scc.vehicle_evidence_handoff SET
  state=CASE WHEN EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job) THEN 'CONFIRMED_PENDING_DELETE' ELSE 'CLEARED' END,
  recorded_at=clock_timestamp(),recorded_by=who,
  cleared_at=CASE WHEN NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job) THEN clock_timestamp() END,
  odometer_id=CASE WHEN target_kind='odometer' THEN p_record END,expense_id=CASE WHEN target_kind='expense' THEN p_record END,
  service_id=CASE WHEN target_kind='service' THEN p_record END,document_id=CASE WHEN target_kind='document' THEN p_record END
 WHERE id=p_job;
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;
REVOKE ALL ON FUNCTION scc.company_handoff_finish(uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.company_handoff_photo_action(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,
 p_action text,p_event text,p_photo uuid,p_kind text,p_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $photos$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; dig text; sz integer; result text; response jsonb; added boolean;
BEGIN
 IF p_vehicle IS NULL OR p_period IS NULL OR p_job IS NULL OR p_action IS NULL
  OR p_action NOT IN ('upload','list','view')
  OR (p_action='upload' AND (p_event IS NULL OR p_photo IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ODOMETER','BILL') OR p_bytes IS NULL))
  OR (p_action<>'upload' AND (p_event IS NOT NULL OR p_kind IS NOT NULL OR p_bytes IS NOT NULL))
  OR (p_action='list' AND p_photo IS NOT NULL) OR (p_action='view' AND p_photo IS NULL)
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='upload' THEN
  SELECT actor_id INTO who FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT');
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  sz:=octet_length(p_bytes);
  IF sz NOT BETWEEN 16 AND 524288 THEN RETURN '{"status":"invalid"}'; END IF;
  IF substring(p_bytes FROM 1 FOR 2)<>decode('ffd8','hex') OR substring(p_bytes FROM sz-1 FOR 2)<>decode('ffd9','hex')
  THEN RETURN '{"status":"invalid"}'; END IF;
  dig:=encode(sha256(p_bytes),'hex');
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-vehicle-evidence-photo:'||p_vehicle::text,0));
  SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NOT NULL AND id=p_job;
  IF FOUND THEN
   IF item.vehicle_id<>p_vehicle OR item.period_id<>p_period OR item.submitted_by<>who THEN RETURN '{"status":"denied"}'; END IF;
   IF item.event_type<>p_event OR item.state<>'PENDING' THEN RETURN '{"status":"conflict"}'; END IF;
   IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
    WHERE p.id=p_photo AND p.job_id=p_job AND p.kind=p_kind AND p.checksum=dig AND p.received_at IS NOT NULL)
   THEN RETURN '{"status":"ready"}'; END IF;
  END IF;
  IF (SELECT coalesce(sum(p.size_bytes),0) FROM scc.vehicle_evidence_handoff w JOIN scc.vehicle_evidence_photo p ON p.job_id=w.id
      JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE w.vehicle_id=p_vehicle)+sz>8388608
  THEN RETURN '{"status":"limit"}'; END IF;
  result:=scc.company_handoff_open(p_subject,p_session,p_vehicle,p_period,p_job,p_event,true);
  IF result<>'ready' THEN RETURN jsonb_build_object('status',result); END IF;
  -- If this is a new job, never keep the draft when reservation fails.
  added:=item.id IS NULL;
  result:=scc.company_handoff_reserve_photo(p_subject,p_session,p_vehicle,p_period,p_job,p_photo,p_kind,sz,dig);
  IF result<>'ready' THEN
   IF added THEN DELETE FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NOT NULL AND id=p_job; END IF;
   RETURN jsonb_build_object('status',result);
  END IF;
  INSERT INTO scc.vehicle_evidence_blob(photo_id,content) VALUES(p_photo,p_bytes) ON CONFLICT DO NOTHING;
  IF NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob WHERE photo_id=p_photo AND content=p_bytes) THEN RAISE EXCEPTION 'photo consistency'; END IF;
  UPDATE scc.vehicle_evidence_photo SET received_at=coalesce(received_at,clock_timestamp()) WHERE id=p_photo AND job_id=p_job;
  RETURN '{"status":"ready"}';
 END IF;
 SELECT actor_id INTO who FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW');
 IF NOT FOUND THEN
  SELECT actor_id INTO who FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT');
  IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NOT NULL AND w.id=p_job AND w.vehicle_id=p_vehicle
   AND w.period_id=p_period AND w.submitted_by=who) THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NOT NULL AND w.id=p_job AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR SHARE;
 IF NOT FOUND OR item.state<>'PENDING' OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='list' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('photoId',p.id,'kind',p.kind) ORDER BY p.kind DESC,p.created_at,p.id),'[]'::jsonb) INTO response
   FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
   WHERE p.job_id=p_job AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
  RETURN jsonb_build_object('status','ready','photos',response,
   'canOdometer',EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'ODOMETER_APPEND')),
   'canConfirm', EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,
   CASE item.event_type WHEN 'ODOMETER' THEN 'ODOMETER_APPEND' WHEN 'FUEL' THEN 'ENERGY_APPEND' WHEN 'CHARGING' THEN 'ENERGY_APPEND'
    WHEN 'EXPENSE' THEN 'EXPENSE_APPEND' WHEN 'TAX' THEN 'DOCUMENT_APPEND' WHEN 'INSURANCE' THEN 'DOCUMENT_APPEND' ELSE 'SERVICE_APPEND' END))
   AND CASE WHEN item.requires_accounting OR scc.company_handoff_has_accountant(p_vehicle,p_period)
    OR EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='ACCOUNTING')
    THEN item.submitted_by<>who AND EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
     AND EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
    ELSE item.submitted_by=who AND scc.company_handoff_sole_driver(p_vehicle,p_period,who) END);

 END IF;
 SELECT jsonb_build_object('status','ready','image',replace(encode(b.content,'base64'),chr(10),''))
 INTO response FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
 WHERE p.job_id=p_job AND p.id=p_photo AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
 RETURN coalesce(response,'{"status":"denied"}'::jsonb);
END $photos$;
REVOKE ALL ON FUNCTION scc.company_handoff_photo_action(uuid,uuid,uuid,uuid,uuid,text,text,uuid,text,bytea) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.company_handoff_photo_action(uuid,uuid,uuid,uuid,uuid,text,text,uuid,text,bytea) TO scc_app_login;

CREATE FUNCTION scc.company_handoff_confirm(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $confirm$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; cap text; ev text; dig text; supplied uuid[]; actual uuid[];
 when_at timestamptz; started timestamptz; km integer; odo uuid; writer record; category uuid;
 money numeric; qty numeric; exp_kind scc."ExpenseKind"; note text; work_label text; prior_km integer; following_km integer;
 answer text; direct boolean; doc_type scc."VehicleComplianceType"; effective date; expiry date; event_day date;
 previous uuid; previous_expiry date; previous_effective date; active_docs integer;
BEGIN
 IF p_vehicle IS NULL OR p_period IS NULL OR p_job IS NULL OR p_data IS NULL OR jsonb_typeof(p_data)<>'object'
  OR pg_column_size(p_data)>6144 THEN RETURN '{"status":"invalid"}'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_data) AS j(key,value)
   WHERE (key='photos' AND jsonb_typeof(value)<>'array') OR (key<>'photos' AND
    (key NOT IN ('occurredAt','odometerKm','amount','quantity','note','category','directEvent','documentType','effectiveFrom','expiresOn','renewCurrent') OR jsonb_typeof(value)<>'string'
      OR length(value#>>'{}')>300 OR (value#>>'{}')~'[[:cntrl:]]')))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF coalesce(p_data->>'occurredAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$'
  OR NOT (p_data ? 'photos') OR jsonb_array_length(p_data->'photos')>9
  OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_data->'photos') AS j(value)
    WHERE jsonb_typeof(value)<>'string' OR (value#>>'{}')!~'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
 THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT coalesce(array_agg(v::uuid ORDER BY v::uuid),'{}'::uuid[]) INTO supplied FROM jsonb_array_elements_text(p_data->'photos') v;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO who FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.company_handoff_lock(p_subject,p_session,p_vehicle,p_period)) THEN RETURN '{"status":"denied"}';END IF;
 -- Serialize with the existing personal/fleet canonical writers (vehicle lock first).
 SELECT p."startedAt" INTO started FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p
   ON p."vehicleId"=v.id AND p."garageId"=v."garageId"
   WHERE v.id=p_vehicle AND v.status='ACTIVE' AND p.id=p_period AND p."endedAt" IS NULL
   FOR UPDATE OF v FOR SHARE OF p;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NOT NULL AND w.id=p_job AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR UPDATE;
 direct:=p_data ? 'directEvent';
 IF item.id IS NULL AND NOT direct THEN RETURN '{"status":"denied"}'; END IF;
 ev:=coalesce(item.event_type,p_data->>'directEvent');
 IF direct AND (ev IS DISTINCT FROM p_data->>'directEvent' OR cardinality(supplied)<>0) THEN RETURN '{"status":"invalid"}'; END IF;
 cap:=CASE ev WHEN 'ODOMETER' THEN 'ODOMETER_APPEND' WHEN 'FUEL' THEN 'ENERGY_APPEND' WHEN 'CHARGING' THEN 'ENERGY_APPEND'
  WHEN 'EXPENSE' THEN 'EXPENSE_APPEND' WHEN 'TAX' THEN 'DOCUMENT_APPEND' WHEN 'INSURANCE' THEN 'DOCUMENT_APPEND' WHEN 'OIL_CHANGE' THEN 'SERVICE_APPEND' WHEN 'TIMING_BELT' THEN 'SERVICE_APPEND'
  WHEN 'TIRES' THEN 'SERVICE_APPEND' WHEN 'BRAKES' THEN 'SERVICE_APPEND' WHEN 'SERVICE' THEN 'SERVICE_APPEND' END;
 IF cap IS NULL THEN RETURN '{"status":"unsupported"}'; END IF;
 SELECT * INTO writer FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,cap);
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF item.id IS NOT NULL AND (item.requires_accounting OR scc.company_handoff_has_accountant(p_vehicle,p_period)
  OR EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='ACCOUNTING')) THEN
  IF direct OR item.submitted_by=who OR NOT EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
   OR NOT EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
  THEN RETURN '{"status":"denied"}'; END IF;
 ELSE
  IF (item.id IS NOT NULL AND item.submitted_by<>who) OR NOT scc.company_handoff_sole_driver(p_vehicle,p_period,who)
  THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 dig:=encode(sha256(convert_to(((p_data-'photos')||jsonb_build_object('photos',supplied))::text,'UTF8')),'hex');
 IF item.id IS NOT NULL AND item.state<>'PENDING' THEN
  IF item.state='CLEARED' AND item.recorded_by=who AND item.confirmation_digest=dig THEN
   RETURN jsonb_build_object('status','ready','recordId',coalesce(item.odometer_id,item.expense_id,item.service_id,item.document_id),'replayed',true);
  END IF;
  RETURN '{"status":"conflict"}';
 END IF;
 IF item.id IS NOT NULL AND direct THEN RETURN '{"status":"conflict"}'; END IF;
 SELECT coalesce(array_agg(p.id ORDER BY p.id),'{}'::uuid[]) INTO actual FROM scc.vehicle_evidence_photo p
  JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE p.job_id=p_job AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
 IF actual IS DISTINCT FROM supplied OR (NOT direct AND cardinality(actual)=0)
  OR (SELECT count(*) FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job)<>cardinality(actual)
 THEN RETURN '{"status":"conflict"}'; END IF;
 when_at:=(p_data->>'occurredAt')::timestamptz;
 IF when_at<started OR when_at>clock_timestamp()+interval '1 minute' THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_data ? 'odometerKm' THEN
  IF (p_data->>'odometerKm')!~'^[0-9]{1,9}$' THEN RETURN '{"status":"invalid"}'; END IF;
  IF cap<>'ODOMETER_APPEND' AND NOT EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,'ODOMETER_APPEND'))
  THEN RETURN '{"status":"denied"}'; END IF;
  km:=(p_data->>'odometerKm')::integer;
  -- Respect the actual chronology, including meter resets and approved corrections.
  SELECT o."valueKm" INTO prior_km FROM scc."OdometerRecord" o
   WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt"<=when_at
    AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
   ORDER BY o."occurredAt" DESC,o.id DESC LIMIT 1;
  SELECT CASE WHEN o."resetReason" IS NULL THEN o."valueKm" END INTO following_km FROM scc."OdometerRecord" o
   WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt">=when_at
    AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
   ORDER BY o."occurredAt",o.id LIMIT 1;
  IF km<prior_km OR km>following_km THEN RETURN '{"status":"odometer_conflict"}'; END IF;
 ELSIF ev='ODOMETER' OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job AND p.kind='ODOMETER')
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF cap='DOCUMENT_APPEND' THEN
  IF coalesce(p_data->>'documentType','') NOT IN (CASE WHEN ev='TAX' THEN 'ROAD_TAX' ELSE 'COMPULSORY_INSURANCE' END,
     CASE WHEN ev='TAX' THEN 'INSPECTION' ELSE 'VOLUNTARY_INSURANCE' END)
   OR coalesce(p_data->>'effectiveFrom','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR coalesce(p_data->>'expiresOn','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR p_data->>'renewCurrent' IS DISTINCT FROM 'yes' THEN RETURN '{"status":"invalid"}'; END IF;
  doc_type:=(p_data->>'documentType')::scc."VehicleComplianceType";
  effective:=(p_data->>'effectiveFrom')::date; expiry:=(p_data->>'expiresOn')::date;
  event_day:=(when_at AT TIME ZONE 'Asia/Bangkok')::date;
  IF effective<(started AT TIME ZONE 'Asia/Bangkok')::date OR expiry<effective OR expiry>date '2200-01-01' THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT count(*) INTO active_docs FROM scc."VehicleDocumentExpiry" d
   WHERE d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d.type=doc_type AND d.status='ACTIVE'
   AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id);
  IF active_docs>1 THEN RETURN '{"status":"document_conflict"}'; END IF;
  SELECT d.id,d."expiresOn",d."effectiveFrom" INTO previous,previous_expiry,previous_effective FROM scc."VehicleDocumentExpiry" d
   WHERE d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d.type=doc_type AND d.status='ACTIVE'
   AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id)
   FOR UPDATE;
  IF previous IS NOT NULL AND ((previous_expiry IS NOT NULL AND expiry<=previous_expiry)
    OR (previous_effective IS NOT NULL AND effective<previous_effective)) THEN RETURN '{"status":"document_conflict"}'; END IF;
 ELSIF p_data ?| ARRAY['documentType','effectiveFrom','expiresOn','renewCurrent'] THEN RETURN '{"status":"invalid"}'; END IF;
 note:=nullif(btrim(p_data->>'note'),'');
 IF cap IN ('ENERGY_APPEND','EXPENSE_APPEND') THEN
  IF coalesce(p_data->>'amount','')!~'^[0-9]{1,10}([.][0-9]{1,2})?$' THEN RETURN '{"status":"invalid"}'; END IF;
  money:=(p_data->>'amount')::numeric;
  IF money<=0 OR (cap<>'ENERGY_APPEND' AND p_data ? 'quantity') OR (cap='ENERGY_APPEND' AND p_data ? 'category')
  THEN RETURN '{"status":"invalid"}'; END IF;
  IF p_data ? 'quantity' THEN
   IF (p_data->>'quantity')!~'^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN '{"status":"invalid"}'; END IF;
   qty:=(p_data->>'quantity')::numeric; IF qty<=0 THEN RETURN '{"status":"invalid"}'; END IF;
  END IF;
  IF cap='EXPENSE_APPEND' AND coalesce(p_data->>'category','') NOT IN
   ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','CAR_WASH','ACCESSORIES','OTHER')
  THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT id INTO category FROM scc."ExpenseCategory" WHERE code=CASE WHEN ev='EXPENSE' THEN p_data->>'category' ELSE ev END AND status='ACTIVE';
  IF NOT FOUND THEN RETURN '{"status":"unavailable"}'; END IF;
  exp_kind:=(CASE WHEN ev='EXPENSE' THEN 'GENERAL' ELSE ev END)::scc."ExpenseKind";
 ELSIF p_data ?| ARRAY['amount','quantity','category'] OR (ev='ODOMETER' AND note IS NOT NULL) THEN RETURN '{"status":"invalid"}'; END IF;
 IF direct THEN
  answer:=scc.company_handoff_open(p_subject,p_session,p_vehicle,p_period,p_job,ev,false);
  IF answer<>'ready' THEN RETURN jsonb_build_object('status',answer); END IF;
 END IF;
 IF km IS NOT NULL THEN
  odo:=p_job;
  INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","idempotencyKey","updatedAt")
   VALUES(odo,p_vehicle,p_period,when_at,km,'MANUAL',who,'m51:'||p_job::text,clock_timestamp());
 END IF;
 IF cap='SERVICE_APPEND' THEN
  work_label:=CASE ev WHEN 'OIL_CHANGE' THEN 'เปลี่ยนถ่ายน้ำมันเครื่อง' WHEN 'TIMING_BELT' THEN 'เปลี่ยนสายพานไทม์มิง'
   WHEN 'TIRES' THEN 'เปลี่ยนยาง' WHEN 'BRAKES' THEN 'งานเบรก' ELSE 'ซ่อมบำรุง' END;
  INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","odometerRecordId",summary,"recordedById","idempotencyKey","updatedAt")
   VALUES(p_job,p_vehicle,p_period,when_at,work_label,odo,note,who,'m51:'||p_job::text,clock_timestamp());
 ELSIF cap='DOCUMENT_APPEND' THEN
  INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","effectiveFrom","recordedById","supersedesId",
    note,"requestDigest","odometerRecordId","updatedAt")
   VALUES(p_job,p_vehicle,p_period,doc_type,expiry,effective,who,previous,note,dig,odo,clock_timestamp());
  IF doc_type='ROAD_TAX' THEN
   INSERT INTO scc."VehicleTaxRecord"(id,"vehicleId","periodId","expiryId","paidOn","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,event_day,clock_timestamp());
  ELSIF doc_type='INSPECTION' THEN
   INSERT INTO scc."VehicleInspectionRecord"(id,"vehicleId","periodId","expiryId","inspectedOn","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,event_day,clock_timestamp());
  ELSE
   INSERT INTO scc."VehicleInsurancePolicy"(id,"vehicleId","periodId","expiryId",type,"updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,doc_type,clock_timestamp());
  END IF;
 ELSIF cap IN ('EXPENSE_APPEND','ENERGY_APPEND') THEN
  INSERT INTO scc."Expense"(id,"vehicleId","periodId","occurredAt","categoryId",amount,currency,kind,note,"recordedById","odometerRecordId","idempotencyKey","updatedAt")
   VALUES(p_job,p_vehicle,p_period,when_at,category,money,'THB',exp_kind,note,who,odo,'m51:'||p_job::text,clock_timestamp());
  IF ev='FUEL' THEN INSERT INTO scc."FuelRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId",litres,"quantitySource","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,odo,qty,CASE WHEN qty IS NOT NULL THEN 'MANUAL'::scc."ObservationSource" END,clock_timestamp());
  ELSIF ev='CHARGING' THEN INSERT INTO scc."ChargingRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","kWh","quantitySource","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,odo,qty,CASE WHEN qty IS NOT NULL THEN 'MANUAL'::scc."ObservationSource" END,clock_timestamp());
  END IF;
  SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
  SET CONSTRAINTS scc.expense_detail_required DEFERRED;
 END IF;
 answer:=scc.company_handoff_finish(p_subject,p_session,p_vehicle,p_period,p_job,p_job);
 IF answer IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'handoff write rejected' USING ERRCODE='P5101'; END IF;
 DELETE FROM scc.vehicle_evidence_blob b WHERE b.photo_id=ANY(actual);
 DELETE FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job;
 UPDATE scc.vehicle_evidence_handoff SET state='CLEARED',cleared_at=coalesce(cleared_at,clock_timestamp()),confirmation_digest=dig
  WHERE id=p_job AND state IN ('CONFIRMED_PENDING_DELETE','CLEARED');
 IF NOT FOUND THEN RAISE EXCEPTION 'handoff close rejected' USING ERRCODE='P5101'; END IF;
 RETURN jsonb_build_object('status','ready','recordId',p_job,'replayed',false);
EXCEPTION
 WHEN SQLSTATE 'P5101' OR unique_violation THEN RETURN '{"status":"conflict"}';
 WHEN invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range OR check_violation OR foreign_key_violation THEN RETURN '{"status":"invalid"}';
END $confirm$;
REVOKE ALL ON FUNCTION scc.company_handoff_confirm(uuid,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.company_handoff_confirm(uuid,uuid,uuid,uuid,uuid,jsonb) TO scc_app_login;

CREATE FUNCTION scc.company_handoff_direct_types(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_actor uuid)
RETURNS text[] LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $direct$
DECLARE types text[];
BEGIN
 IF NOT EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='SELF'
    AND scc.company_handoff_policy_owner(p.manager_id,p_vehicle,p_period,p.garage_id))
  OR scc.company_handoff_has_accountant(p_vehicle,p_period) OR NOT scc.company_handoff_sole_driver(p_vehicle,p_period,p_actor)
 THEN RETURN '{}'::text[]; END IF;
 SELECT coalesce(array_agg(x.ev ORDER BY x.n),'{}'::text[]) INTO types
 FROM (VALUES
  (1,'ODOMETER','ODOMETER_APPEND'),(2,'FUEL','ENERGY_APPEND'),(3,'CHARGING','ENERGY_APPEND'),(4,'EXPENSE','EXPENSE_APPEND'),
  (5,'OIL_CHANGE','SERVICE_APPEND'),(6,'TIMING_BELT','SERVICE_APPEND'),(7,'TIRES','SERVICE_APPEND'),(8,'BRAKES','SERVICE_APPEND'),
  (9,'SERVICE','SERVICE_APPEND'),(10,'TAX','DOCUMENT_APPEND'),(11,'INSURANCE','DOCUMENT_APPEND')
 ) AS x(n,ev,cap)
 WHERE EXISTS(SELECT 1 FROM scc.company_handoff_scope(p_subject,p_session,p_vehicle,p_period,x.cap) g WHERE g.actor_id=p_actor);
 RETURN types;
END $direct$;
REVOKE ALL ON FUNCTION scc.company_handoff_direct_types(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.company_handoff_queue(p_subject uuid,p_session uuid,p_after uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $companyqueue$
DECLARE actor uuid; vehicle_list jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 WITH staff AS MATERIALIZED (
  SELECT m."garageId",c.capabilities FROM scc."FleetMembership" m JOIN scc.company_staff_capability c ON c.membership_id=m.id
  AND c.membership_joined_at=m."joinedAt" AND c.membership_invitation_id IS NOT DISTINCT FROM m."invitationId"
  WHERE m."userId"=actor AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m.role IN ('FINANCE','FLEET_MANAGER')
  AND 'CAPTURE_REVIEW'=ANY(c.capabilities)
 ), driver AS MATERIALIZED (
  SELECT DISTINCT ON (d.vehicle_id,d.period_id,d.organization_id) d.vehicle_id,d.period_id,d.organization_id,d.evidence_capabilities FROM scc.company_vehicle_driver_grant d
  WHERE d.recipient_id=actor AND d.accepted_at IS NOT NULL AND d.closed_at IS NULL AND (d.ends_at IS NULL OR d.ends_at>clock_timestamp())
  ORDER BY d.vehicle_id,d.period_id,d.organization_id,d.accepted_at DESC,d.id
 ), fleet AS MATERIALIZED (
  SELECT v.id AS vehicle_id,h.id AS period_id,o.id AS company_id,o."garageId" AS garage_id,
   s.capabilities IS NOT NULL AS can_review,coalesce('CAPTURE_SUBMIT'=ANY(d.evidence_capabilities),false) AS can_submit,
   coalesce(CASE WHEN p.mode='SELF' AND NOT scc.company_handoff_has_accountant(v.id,h.id) AND scc.company_handoff_sole_driver(v.id,h.id,actor)
    THEN ARRAY(SELECT t.ev FROM (VALUES('ODOMETER','ODOMETER_APPEND'),('FUEL','ENERGY_APPEND'),('CHARGING','ENERGY_APPEND'),
     ('EXPENSE','EXPENSE_APPEND'),('OIL_CHANGE','SERVICE_APPEND'),('TIMING_BELT','SERVICE_APPEND'),('TIRES','SERVICE_APPEND'),('BRAKES','SERVICE_APPEND'),
     ('SERVICE','SERVICE_APPEND'),('TAX','DOCUMENT_APPEND'),('INSURANCE','DOCUMENT_APPEND')) t(ev,cap)
     WHERE t.cap=ANY(d.evidence_capabilities)) END,'{}'::text[]) AS direct_types,
   left(coalesce(nullif(btrim(v.nickname),''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'รถบริษัท'),120) AS label
  FROM scc."Vehicle" v JOIN scc."FleetOrganization" o ON o."garageId"=v."garageId" AND o.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" h ON h."vehicleId"=v.id AND h."garageId"=o."garageId" AND h."endedAt" IS NULL
  JOIN scc.vehicle_handoff_policy p ON p.vehicle_id=v.id AND p.period_id=h.id AND p.garage_id=o."garageId"
  LEFT JOIN staff s ON s."garageId"=o."garageId"
  LEFT JOIN driver d ON d.vehicle_id=v.id AND d.period_id=h.id AND d.organization_id=o.id
  WHERE v.status='ACTIVE' AND (p_after IS NULL OR v.id>p_after) AND (s.capabilities IS NOT NULL OR d.evidence_capabilities IS NOT NULL)
   AND scc.company_handoff_policy_owner(p.manager_id,v.id,h.id,o."garageId")
 ), page AS (SELECT * FROM fleet WHERE can_review OR can_submit OR cardinality(direct_types)>0 ORDER BY vehicle_id LIMIT 51)
 SELECT coalesce(jsonb_agg(jsonb_build_object('vehicleId',x.vehicle_id,'periodId',x.period_id,'label',x.label,
 'canReview',x.can_review,'canSubmit',x.can_submit,'directTypes',x.direct_types,'jobs',f.jobs) ORDER BY x.vehicle_id),'[]'::jsonb)
 INTO vehicle_list FROM page x CROSS JOIN LATERAL (
  SELECT coalesce(jsonb_agg(jsonb_build_object('jobId',j.id,'eventType',j.event_type,'state',j.state,'createdAt',j.created_at,
    'odometerPhotos',n.o,'billPhotos',n.b) ORDER BY j.created_at,j.id),'[]') jobs
  FROM scc.vehicle_evidence_handoff j CROSS JOIN LATERAL (
   SELECT count(*) FILTER(WHERE p.kind='ODOMETER') o,count(*) FILTER(WHERE p.kind='BILL') b
   FROM scc.vehicle_evidence_photo p WHERE p.job_id=j.id AND j.state='PENDING' AND p.received_at IS NOT NULL AND p.deleted_at IS NULL
  ) n
  WHERE j.vehicle_id=x.vehicle_id AND j.period_id=x.period_id AND j.company_organization_id=x.company_id AND j.state<>'CLEARED'
   AND ((x.can_submit AND j.submitted_by=actor) OR (x.can_review AND (n.o+n.b>0 OR j.state='CONFIRMED_PENDING_DELETE')))
 ) f;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 RETURN jsonb_build_object('status','ready','vehicles',vehicle_list);
END $companyqueue$;
REVOKE ALL ON FUNCTION scc.company_handoff_queue(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.company_handoff_queue(uuid,uuid,uuid) TO scc_app_login;


CREATE OR REPLACE FUNCTION scc.vehicle_handoff_open(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_type text,p_with_photo boolean)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE g record; pol scc.vehicle_handoff_policy%ROWTYPE; existing scc.vehicle_evidence_handoff%ROWTYPE; cap text;
BEGIN
 IF p_job IS NULL OR p_type IS NULL OR p_type NOT IN ('ODOMETER','FUEL','CHARGING','EXPENSE','OIL_CHANGE','TIMING_BELT','TIRES','BRAKES','SERVICE','TAX','INSURANCE') OR p_with_photo IS NULL
 THEN RETURN 'invalid'; END IF;
 cap:=CASE WHEN p_with_photo THEN 'CAPTURE_SUBMIT'
  WHEN p_type='ODOMETER' THEN 'ODOMETER_APPEND' WHEN p_type IN ('FUEL','CHARGING') THEN 'ENERGY_APPEND'
  WHEN p_type='EXPENSE' THEN 'EXPENSE_APPEND' WHEN p_type IN ('TAX','INSURANCE') THEN 'DOCUMENT_APPEND' ELSE 'SERVICE_APPEND' END;
 SELECT * INTO g FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,cap);
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO pol FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.garage_id=g.garage_id FOR SHARE;
 IF NOT FOUND OR NOT scc.driver_invitation_link_owner(pol.manager_id,p_vehicle,p_period,pol.garage_id) THEN RETURN 'denied'; END IF;
 IF NOT p_with_photo AND (pol.mode<>'SELF' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period) OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,g.actor_id))
 THEN RETURN 'denied'; END IF;
 SELECT * INTO existing FROM scc.vehicle_evidence_handoff w WHERE w.id=p_job;
 IF FOUND THEN
  IF existing.company_organization_id IS NOT NULL THEN RETURN 'denied';END IF;
  IF existing.vehicle_id=p_vehicle AND existing.period_id=p_period AND existing.submitted_by=g.actor_id AND existing.event_type=p_type THEN
   RETURN CASE WHEN existing.state='PENDING' THEN 'ready' ELSE 'conflict' END;
  END IF;
  RETURN 'conflict';
 END IF;
 INSERT INTO scc.vehicle_evidence_handoff(id,vehicle_id,period_id,garage_id,submitted_by,event_type,requires_accounting)
 VALUES(p_job,p_vehicle,p_period,g.garage_id,g.actor_id,p_type,pol.mode='ACCOUNTING' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period));
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;

CREATE OR REPLACE FUNCTION scc.vehicle_handoff_reserve_photo(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_photo uuid,p_kind text,p_size integer,p_digest text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; photo scc.vehicle_evidence_photo%ROWTYPE;
BEGIN
 IF p_photo IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ODOMETER','BILL') OR p_size IS NULL OR p_size NOT BETWEEN 16 AND 524288 OR p_digest IS NULL OR p_digest!~'^[0-9a-f]{64}$'
 THEN RETURN 'invalid'; END IF;
 SELECT s.actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT') s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NULL AND id=p_job AND vehicle_id=p_vehicle AND period_id=p_period AND submitted_by=who FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.state<>'PENDING' THEN RETURN 'conflict'; END IF;
 SELECT * INTO photo FROM scc.vehicle_evidence_photo WHERE id=p_photo;
 IF FOUND THEN RETURN CASE WHEN photo.job_id=p_job AND photo.kind=p_kind AND photo.size_bytes=p_size AND photo.checksum=p_digest THEN 'ready' ELSE 'conflict' END; END IF;
 IF p_kind='BILL' AND (SELECT count(*) FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND kind='BILL')>=8 THEN RETURN 'limit'; END IF;
 INSERT INTO scc.vehicle_evidence_photo(id,job_id,kind,object_key,size_bytes,checksum)
 VALUES(p_photo,p_job,p_kind,'vehicle-handoff/'||p_job::text||'/'||p_photo::text||'.jpg',p_size,p_digest);
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;

CREATE OR REPLACE FUNCTION scc.vehicle_handoff_finish(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_record uuid)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; policy scc.vehicle_handoff_policy%ROWTYPE;
 needed text; target_kind text;
BEGIN
 SELECT * INTO policy FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 -- Resolve capabilities (locks the car and the grant) before locking the work item.
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NULL AND id=p_job AND vehicle_id=p_vehicle AND period_id=p_period;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 target_kind:=CASE item.event_type WHEN 'ODOMETER' THEN 'odometer' WHEN 'FUEL' THEN 'expense' WHEN 'CHARGING' THEN 'expense'
  WHEN 'EXPENSE' THEN 'expense' WHEN 'TAX' THEN 'document' WHEN 'INSURANCE' THEN 'document' ELSE 'service' END;
 needed:=CASE WHEN item.event_type IN ('FUEL','CHARGING') THEN 'ENERGY_APPEND' WHEN target_kind='odometer' THEN 'ODOMETER_APPEND'
  WHEN target_kind='service' THEN 'SERVICE_APPEND' WHEN target_kind='document' THEN 'DOCUMENT_APPEND' ELSE 'EXPENSE_APPEND' END;
 SELECT s.actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,needed) s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO policy FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period FOR SHARE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE company_organization_id IS NULL AND id=p_job AND vehicle_id=p_vehicle AND period_id=p_period FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.requires_accounting OR policy.mode='ACCOUNTING' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period) THEN
  IF NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
   OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
  THEN RETURN 'denied'; END IF;
 ELSE
  IF who<>item.submitted_by OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,who) THEN RETURN 'denied'; END IF;
 END IF;
 IF item.state<>'PENDING' THEN
  RETURN CASE WHEN item.recorded_by=who AND p_record=coalesce(item.odometer_id,item.expense_id,item.service_id,item.document_id) THEN 'ready' ELSE 'conflict' END;
 END IF;
 IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND received_at IS NULL) THEN RETURN 'conflict'; END IF;
 IF (item.requires_accounting OR policy.mode='ACCOUNTING' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period)) AND NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job)
 THEN RETURN 'conflict'; END IF;
 IF target_kind='odometer' THEN
  PERFORM 1 FROM scc."OdometerRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r."correctionOfId" IS NULL AND r."resetReason" IS NULL;
 ELSIF target_kind='expense' THEN
  PERFORM 1 FROM scc."Expense" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE'
   AND r.kind::text=CASE WHEN item.event_type='EXPENSE' THEN 'GENERAL' ELSE item.event_type END;
 ELSIF target_kind='service' THEN
  PERFORM 1 FROM scc."ServiceRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE';
 ELSE
  PERFORM 1 FROM scc."VehicleDocumentExpiry" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE'
   AND ((item.event_type='TAX' AND r.type IN ('ROAD_TAX','INSPECTION')) OR (item.event_type='INSURANCE' AND r.type IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')));
 END IF;
 IF NOT FOUND THEN RETURN 'conflict'; END IF;
 UPDATE scc.vehicle_evidence_handoff SET
  state=CASE WHEN EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job) THEN 'CONFIRMED_PENDING_DELETE' ELSE 'CLEARED' END,
  recorded_at=clock_timestamp(),recorded_by=who,
  cleared_at=CASE WHEN NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job) THEN clock_timestamp() END,
  odometer_id=CASE WHEN target_kind='odometer' THEN p_record END,expense_id=CASE WHEN target_kind='expense' THEN p_record END,
  service_id=CASE WHEN target_kind='service' THEN p_record END,document_id=CASE WHEN target_kind='document' THEN p_record END
 WHERE id=p_job;
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;

CREATE OR REPLACE FUNCTION scc.vehicle_handoff_photo_action(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,
 p_action text,p_event text,p_photo uuid,p_kind text,p_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $photos$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; dig text; sz integer; result text; response jsonb; added boolean;
BEGIN
 IF p_vehicle IS NULL OR p_period IS NULL OR p_job IS NULL OR p_action IS NULL
  OR p_action NOT IN ('upload','list','view')
  OR (p_action='upload' AND (p_event IS NULL OR p_photo IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ODOMETER','BILL') OR p_bytes IS NULL))
  OR (p_action<>'upload' AND (p_event IS NOT NULL OR p_kind IS NOT NULL OR p_bytes IS NOT NULL))
  OR (p_action='list' AND p_photo IS NOT NULL) OR (p_action='view' AND p_photo IS NULL)
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='upload' THEN
  SELECT actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT');
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  sz:=octet_length(p_bytes);
  IF sz NOT BETWEEN 16 AND 524288 THEN RETURN '{"status":"invalid"}'; END IF;
  IF substring(p_bytes FROM 1 FOR 2)<>decode('ffd8','hex') OR substring(p_bytes FROM sz-1 FOR 2)<>decode('ffd9','hex')
  THEN RETURN '{"status":"invalid"}'; END IF;
  dig:=encode(sha256(p_bytes),'hex');
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-vehicle-evidence-photo:'||p_vehicle::text,0));
  SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE id=p_job;
  IF FOUND THEN
   IF item.company_organization_id IS NOT NULL THEN RETURN '{"status":"denied"}';END IF;
   IF item.vehicle_id<>p_vehicle OR item.period_id<>p_period OR item.submitted_by<>who THEN RETURN '{"status":"denied"}'; END IF;
   IF item.event_type<>p_event OR item.state<>'PENDING' THEN RETURN '{"status":"conflict"}'; END IF;
   IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
    WHERE p.id=p_photo AND p.job_id=p_job AND p.kind=p_kind AND p.checksum=dig AND p.received_at IS NOT NULL)
   THEN RETURN '{"status":"ready"}'; END IF;
  END IF;
  IF (SELECT coalesce(sum(p.size_bytes),0) FROM scc.vehicle_evidence_handoff w JOIN scc.vehicle_evidence_photo p ON p.job_id=w.id
      JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE w.vehicle_id=p_vehicle)+sz>8388608
  THEN RETURN '{"status":"limit"}'; END IF;
  result:=scc.vehicle_handoff_open(p_subject,p_session,p_vehicle,p_period,p_job,p_event,true);
  IF result<>'ready' THEN RETURN jsonb_build_object('status',result); END IF;
  -- If this is a new job, never keep the draft when reservation fails.
  added:=item.id IS NULL;
  result:=scc.vehicle_handoff_reserve_photo(p_subject,p_session,p_vehicle,p_period,p_job,p_photo,p_kind,sz,dig);
  IF result<>'ready' THEN
   IF added THEN DELETE FROM scc.vehicle_evidence_handoff WHERE id=p_job; END IF;
   RETURN jsonb_build_object('status',result);
  END IF;
  INSERT INTO scc.vehicle_evidence_blob(photo_id,content) VALUES(p_photo,p_bytes) ON CONFLICT DO NOTHING;
  IF NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob WHERE photo_id=p_photo AND content=p_bytes) THEN RAISE EXCEPTION 'photo consistency'; END IF;
  UPDATE scc.vehicle_evidence_photo SET received_at=coalesce(received_at,clock_timestamp()) WHERE id=p_photo AND job_id=p_job;
  RETURN '{"status":"ready"}';
 END IF;
 SELECT actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW');
 IF NOT FOUND THEN
  SELECT actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT');
  IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NULL AND w.id=p_job AND w.vehicle_id=p_vehicle
   AND w.period_id=p_period AND w.submitted_by=who) THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NULL AND w.id=p_job AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR SHARE;
 IF NOT FOUND OR item.state<>'PENDING' OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='list' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('photoId',p.id,'kind',p.kind) ORDER BY p.kind DESC,p.created_at,p.id),'[]'::jsonb) INTO response
   FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
   WHERE p.job_id=p_job AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
  RETURN jsonb_build_object('status','ready','photos',response,
   'canOdometer',EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ODOMETER_APPEND')),
   'canConfirm', EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,
   CASE item.event_type WHEN 'ODOMETER' THEN 'ODOMETER_APPEND' WHEN 'FUEL' THEN 'ENERGY_APPEND' WHEN 'CHARGING' THEN 'ENERGY_APPEND'
    WHEN 'EXPENSE' THEN 'EXPENSE_APPEND' WHEN 'TAX' THEN 'DOCUMENT_APPEND' WHEN 'INSURANCE' THEN 'DOCUMENT_APPEND' ELSE 'SERVICE_APPEND' END))
   AND CASE WHEN item.requires_accounting OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period)
    OR EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='ACCOUNTING')
    THEN EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
     AND EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
    ELSE item.submitted_by=who AND scc.vehicle_handoff_sole_driver(p_vehicle,p_period,who) END);

 END IF;
 SELECT jsonb_build_object('status','ready','image',replace(encode(b.content,'base64'),chr(10),''))
 INTO response FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
 WHERE p.job_id=p_job AND p.id=p_photo AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
 RETURN coalesce(response,'{"status":"denied"}'::jsonb);
END $photos$;

CREATE OR REPLACE FUNCTION scc.vehicle_handoff_confirm(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $confirm$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; cap text; ev text; dig text; supplied uuid[]; actual uuid[];
 when_at timestamptz; started timestamptz; km integer; odo uuid; writer record; category uuid;
 money numeric; qty numeric; exp_kind scc."ExpenseKind"; note text; work_label text; prior_km integer; following_km integer;
 answer text; direct boolean; doc_type scc."VehicleComplianceType"; effective date; expiry date; event_day date;
 previous uuid; previous_expiry date; previous_effective date; active_docs integer;
BEGIN
 IF p_vehicle IS NULL OR p_period IS NULL OR p_job IS NULL OR p_data IS NULL OR jsonb_typeof(p_data)<>'object'
  OR pg_column_size(p_data)>6144 THEN RETURN '{"status":"invalid"}'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_data) AS j(key,value)
   WHERE (key='photos' AND jsonb_typeof(value)<>'array') OR (key<>'photos' AND
    (key NOT IN ('occurredAt','odometerKm','amount','quantity','note','category','directEvent','documentType','effectiveFrom','expiresOn','renewCurrent') OR jsonb_typeof(value)<>'string'
      OR length(value#>>'{}')>300 OR (value#>>'{}')~'[[:cntrl:]]')))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF coalesce(p_data->>'occurredAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$'
  OR NOT (p_data ? 'photos') OR jsonb_array_length(p_data->'photos')>9
  OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_data->'photos') AS j(value)
    WHERE jsonb_typeof(value)<>'string' OR (value#>>'{}')!~'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
 THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT coalesce(array_agg(v::uuid ORDER BY v::uuid),'{}'::uuid[]) INTO supplied FROM jsonb_array_elements_text(p_data->'photos') v;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO who FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant g
   WHERE g.member_id=who AND g.vehicle_id=p_vehicle AND g.period_id=p_period AND g.revoked_at IS NULL)
 THEN RETURN '{"status":"denied"}'; END IF;
 -- Serialize with the existing personal/fleet canonical writers (vehicle lock first).
 SELECT p."startedAt" INTO started FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p
   ON p."vehicleId"=v.id AND p."garageId"=v."garageId"
   WHERE v.id=p_vehicle AND v.status='ACTIVE' AND p.id=p_period AND p."endedAt" IS NULL
   FOR UPDATE OF v FOR SHARE OF p;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.company_organization_id IS NULL AND w.id=p_job AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR UPDATE;
 direct:=p_data ? 'directEvent';
 IF item.id IS NULL AND NOT direct THEN RETURN '{"status":"denied"}'; END IF;
 ev:=coalesce(item.event_type,p_data->>'directEvent');
 IF direct AND (ev IS DISTINCT FROM p_data->>'directEvent' OR cardinality(supplied)<>0) THEN RETURN '{"status":"invalid"}'; END IF;
 cap:=CASE ev WHEN 'ODOMETER' THEN 'ODOMETER_APPEND' WHEN 'FUEL' THEN 'ENERGY_APPEND' WHEN 'CHARGING' THEN 'ENERGY_APPEND'
  WHEN 'EXPENSE' THEN 'EXPENSE_APPEND' WHEN 'TAX' THEN 'DOCUMENT_APPEND' WHEN 'INSURANCE' THEN 'DOCUMENT_APPEND' WHEN 'OIL_CHANGE' THEN 'SERVICE_APPEND' WHEN 'TIMING_BELT' THEN 'SERVICE_APPEND'
  WHEN 'TIRES' THEN 'SERVICE_APPEND' WHEN 'BRAKES' THEN 'SERVICE_APPEND' WHEN 'SERVICE' THEN 'SERVICE_APPEND' END;
 IF cap IS NULL THEN RETURN '{"status":"unsupported"}'; END IF;
 SELECT * INTO writer FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,cap);
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF item.id IS NOT NULL AND (item.requires_accounting OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period)
  OR EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='ACCOUNTING')) THEN
  IF direct OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
   OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
  THEN RETURN '{"status":"denied"}'; END IF;
 ELSE
  IF (item.id IS NOT NULL AND item.submitted_by<>who) OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,who)
  THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 dig:=encode(sha256(convert_to(((p_data-'photos')||jsonb_build_object('photos',supplied))::text,'UTF8')),'hex');
 IF item.id IS NOT NULL AND item.state<>'PENDING' THEN
  IF item.state='CLEARED' AND item.recorded_by=who AND item.confirmation_digest=dig THEN
   RETURN jsonb_build_object('status','ready','recordId',coalesce(item.odometer_id,item.expense_id,item.service_id,item.document_id),'replayed',true);
  END IF;
  RETURN '{"status":"conflict"}';
 END IF;
 IF item.id IS NOT NULL AND direct THEN RETURN '{"status":"conflict"}'; END IF;
 SELECT coalesce(array_agg(p.id ORDER BY p.id),'{}'::uuid[]) INTO actual FROM scc.vehicle_evidence_photo p
  JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE p.job_id=p_job AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
 IF actual IS DISTINCT FROM supplied OR (NOT direct AND cardinality(actual)=0)
  OR (SELECT count(*) FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job)<>cardinality(actual)
 THEN RETURN '{"status":"conflict"}'; END IF;
 when_at:=(p_data->>'occurredAt')::timestamptz;
 IF when_at<started OR when_at>clock_timestamp()+interval '1 minute' THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_data ? 'odometerKm' THEN
  IF (p_data->>'odometerKm')!~'^[0-9]{1,9}$' THEN RETURN '{"status":"invalid"}'; END IF;
  IF cap<>'ODOMETER_APPEND' AND NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ODOMETER_APPEND'))
  THEN RETURN '{"status":"denied"}'; END IF;
  km:=(p_data->>'odometerKm')::integer;
  -- Respect the actual chronology, including meter resets and approved corrections.
  SELECT o."valueKm" INTO prior_km FROM scc."OdometerRecord" o
   WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt"<=when_at
    AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
   ORDER BY o."occurredAt" DESC,o.id DESC LIMIT 1;
  SELECT CASE WHEN o."resetReason" IS NULL THEN o."valueKm" END INTO following_km FROM scc."OdometerRecord" o
   WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt">=when_at
    AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
   ORDER BY o."occurredAt",o.id LIMIT 1;
  IF km<prior_km OR km>following_km THEN RETURN '{"status":"odometer_conflict"}'; END IF;
 ELSIF ev='ODOMETER' OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job AND p.kind='ODOMETER')
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF cap='DOCUMENT_APPEND' THEN
  IF coalesce(p_data->>'documentType','') NOT IN (CASE WHEN ev='TAX' THEN 'ROAD_TAX' ELSE 'COMPULSORY_INSURANCE' END,
     CASE WHEN ev='TAX' THEN 'INSPECTION' ELSE 'VOLUNTARY_INSURANCE' END)
   OR coalesce(p_data->>'effectiveFrom','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR coalesce(p_data->>'expiresOn','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR p_data->>'renewCurrent' IS DISTINCT FROM 'yes' THEN RETURN '{"status":"invalid"}'; END IF;
  doc_type:=(p_data->>'documentType')::scc."VehicleComplianceType";
  effective:=(p_data->>'effectiveFrom')::date; expiry:=(p_data->>'expiresOn')::date;
  event_day:=(when_at AT TIME ZONE 'Asia/Bangkok')::date;
  IF effective<(started AT TIME ZONE 'Asia/Bangkok')::date OR expiry<effective OR expiry>date '2200-01-01' THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT count(*) INTO active_docs FROM scc."VehicleDocumentExpiry" d
   WHERE d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d.type=doc_type AND d.status='ACTIVE'
   AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id);
  IF active_docs>1 THEN RETURN '{"status":"document_conflict"}'; END IF;
  SELECT d.id,d."expiresOn",d."effectiveFrom" INTO previous,previous_expiry,previous_effective FROM scc."VehicleDocumentExpiry" d
   WHERE d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d.type=doc_type AND d.status='ACTIVE'
   AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id)
   FOR UPDATE;
  IF previous IS NOT NULL AND ((previous_expiry IS NOT NULL AND expiry<=previous_expiry)
    OR (previous_effective IS NOT NULL AND effective<previous_effective)) THEN RETURN '{"status":"document_conflict"}'; END IF;
 ELSIF p_data ?| ARRAY['documentType','effectiveFrom','expiresOn','renewCurrent'] THEN RETURN '{"status":"invalid"}'; END IF;
 note:=nullif(btrim(p_data->>'note'),'');
 IF cap IN ('ENERGY_APPEND','EXPENSE_APPEND') THEN
  IF coalesce(p_data->>'amount','')!~'^[0-9]{1,10}([.][0-9]{1,2})?$' THEN RETURN '{"status":"invalid"}'; END IF;
  money:=(p_data->>'amount')::numeric;
  IF money<=0 OR (cap<>'ENERGY_APPEND' AND p_data ? 'quantity') OR (cap='ENERGY_APPEND' AND p_data ? 'category')
  THEN RETURN '{"status":"invalid"}'; END IF;
  IF p_data ? 'quantity' THEN
   IF (p_data->>'quantity')!~'^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN '{"status":"invalid"}'; END IF;
   qty:=(p_data->>'quantity')::numeric; IF qty<=0 THEN RETURN '{"status":"invalid"}'; END IF;
  END IF;
  IF cap='EXPENSE_APPEND' AND coalesce(p_data->>'category','') NOT IN
   ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','CAR_WASH','ACCESSORIES','OTHER')
  THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT id INTO category FROM scc."ExpenseCategory" WHERE code=CASE WHEN ev='EXPENSE' THEN p_data->>'category' ELSE ev END AND status='ACTIVE';
  IF NOT FOUND THEN RETURN '{"status":"unavailable"}'; END IF;
  exp_kind:=(CASE WHEN ev='EXPENSE' THEN 'GENERAL' ELSE ev END)::scc."ExpenseKind";
 ELSIF p_data ?| ARRAY['amount','quantity','category'] OR (ev='ODOMETER' AND note IS NOT NULL) THEN RETURN '{"status":"invalid"}'; END IF;
 IF direct THEN
  answer:=scc.vehicle_handoff_open(p_subject,p_session,p_vehicle,p_period,p_job,ev,false);
  IF answer<>'ready' THEN RETURN jsonb_build_object('status',answer); END IF;
 END IF;
 IF km IS NOT NULL THEN
  odo:=p_job;
  INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","idempotencyKey","updatedAt")
   VALUES(odo,p_vehicle,p_period,when_at,km,'MANUAL',who,'m51:'||p_job::text,clock_timestamp());
 END IF;
 IF cap='SERVICE_APPEND' THEN
  work_label:=CASE ev WHEN 'OIL_CHANGE' THEN 'เปลี่ยนถ่ายน้ำมันเครื่อง' WHEN 'TIMING_BELT' THEN 'เปลี่ยนสายพานไทม์มิง'
   WHEN 'TIRES' THEN 'เปลี่ยนยาง' WHEN 'BRAKES' THEN 'งานเบรก' ELSE 'ซ่อมบำรุง' END;
  INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","odometerRecordId",summary,"recordedById","idempotencyKey","updatedAt")
   VALUES(p_job,p_vehicle,p_period,when_at,work_label,odo,note,who,'m51:'||p_job::text,clock_timestamp());
 ELSIF cap='DOCUMENT_APPEND' THEN
  INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","effectiveFrom","recordedById","supersedesId",
    note,"requestDigest","odometerRecordId","updatedAt")
   VALUES(p_job,p_vehicle,p_period,doc_type,expiry,effective,who,previous,note,dig,odo,clock_timestamp());
  IF doc_type='ROAD_TAX' THEN
   INSERT INTO scc."VehicleTaxRecord"(id,"vehicleId","periodId","expiryId","paidOn","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,event_day,clock_timestamp());
  ELSIF doc_type='INSPECTION' THEN
   INSERT INTO scc."VehicleInspectionRecord"(id,"vehicleId","periodId","expiryId","inspectedOn","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,event_day,clock_timestamp());
  ELSE
   INSERT INTO scc."VehicleInsurancePolicy"(id,"vehicleId","periodId","expiryId",type,"updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,doc_type,clock_timestamp());
  END IF;
 ELSIF cap IN ('EXPENSE_APPEND','ENERGY_APPEND') THEN
  INSERT INTO scc."Expense"(id,"vehicleId","periodId","occurredAt","categoryId",amount,currency,kind,note,"recordedById","odometerRecordId","idempotencyKey","updatedAt")
   VALUES(p_job,p_vehicle,p_period,when_at,category,money,'THB',exp_kind,note,who,odo,'m51:'||p_job::text,clock_timestamp());
  IF ev='FUEL' THEN INSERT INTO scc."FuelRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId",litres,"quantitySource","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,odo,qty,CASE WHEN qty IS NOT NULL THEN 'MANUAL'::scc."ObservationSource" END,clock_timestamp());
  ELSIF ev='CHARGING' THEN INSERT INTO scc."ChargingRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","kWh","quantitySource","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,odo,qty,CASE WHEN qty IS NOT NULL THEN 'MANUAL'::scc."ObservationSource" END,clock_timestamp());
  END IF;
  SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
  SET CONSTRAINTS scc.expense_detail_required DEFERRED;
 END IF;
 answer:=scc.vehicle_handoff_finish(p_subject,p_session,p_vehicle,p_period,p_job,p_job);
 IF answer IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'handoff write rejected' USING ERRCODE='P5101'; END IF;
 DELETE FROM scc.vehicle_evidence_blob b WHERE b.photo_id=ANY(actual);
 DELETE FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job;
 UPDATE scc.vehicle_evidence_handoff SET state='CLEARED',cleared_at=coalesce(cleared_at,clock_timestamp()),confirmation_digest=dig
  WHERE id=p_job AND state IN ('CONFIRMED_PENDING_DELETE','CLEARED');
 IF NOT FOUND THEN RAISE EXCEPTION 'handoff close rejected' USING ERRCODE='P5101'; END IF;
 RETURN jsonb_build_object('status','ready','recordId',p_job,'replayed',false);
EXCEPTION
 WHEN SQLSTATE 'P5101' OR unique_violation THEN RETURN '{"status":"conflict"}';
 WHEN invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range OR check_violation OR foreign_key_violation THEN RETURN '{"status":"invalid"}';
END $confirm$;

CREATE OR REPLACE FUNCTION scc.vehicle_handoff_queue(p_subject uuid,p_session uuid,p_after uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $queue$
DECLARE actor uuid; vehicles jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 WITH scoped AS MATERIALIZED (
  SELECT g.vehicle_id,g.period_id,g.garage_id,r.can_review,r.can_submit,r.direct_types
  FROM scc.vehicle_collaborator_grant g
  CROSS JOIN LATERAL (
   SELECT CASE WHEN 'CAPTURE_REVIEW'=ANY(g.capabilities) THEN EXISTS(
    SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,g.vehicle_id,g.period_id,'CAPTURE_REVIEW') s WHERE s.grant_id=g.id
   ) ELSE false END AS can_review,
   CASE WHEN 'CAPTURE_SUBMIT'=ANY(g.capabilities) THEN EXISTS(
    SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,g.vehicle_id,g.period_id,'CAPTURE_SUBMIT') s WHERE s.grant_id=g.id
   ) ELSE false END AS can_submit,
   CASE WHEN g.capabilities && ARRAY['ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND']
   THEN scc.vehicle_handoff_direct_types(p_subject,p_session,g.vehicle_id,g.period_id,actor) ELSE '{}'::text[] END AS direct_types
   OFFSET 0
  ) r
  WHERE g.member_id=actor AND g.revoked_at IS NULL AND (p_after IS NULL OR g.vehicle_id>p_after)
   AND (r.can_review OR r.can_submit OR cardinality(r.direct_types)>0)
  ORDER BY g.vehicle_id LIMIT 51
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'vehicleId',s.vehicle_id,'periodId',s.period_id,
  'label',left(coalesce(nullif(btrim(v.nickname),''),nullif(concat_ws(' ',
   coalesce(nullif(btrim(v."enteredMake"),''),mk.name),coalesce(nullif(btrim(v."enteredModel"),''),vm.name)),''),'รถ'),120),
  'canReview',s.can_review,'canSubmit',s.can_submit,'directTypes',s.direct_types,'jobs',q.jobs
 ) ORDER BY s.vehicle_id),'[]'::jsonb)
 INTO vehicles
 FROM scoped s
 JOIN scc."Vehicle" v ON v.id=s.vehicle_id
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId"
 LEFT JOIN scc."VehicleModel" vm ON vm.id=v."modelId"
 CROSS JOIN LATERAL (
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'jobId',w.id,'eventType',w.event_type,'state',w.state,'createdAt',w.created_at,
   'odometerPhotos',f.odometer,'billPhotos',f.bills
  ) ORDER BY w.created_at,w.id),'[]'::jsonb) AS jobs
  FROM scc.vehicle_evidence_handoff w
  CROSS JOIN LATERAL (
   SELECT count(*) FILTER (WHERE a.kind='ODOMETER') AS odometer,
          count(*) FILTER (WHERE a.kind='BILL') AS bills
   FROM scc.vehicle_evidence_photo a
   WHERE a.job_id=w.id AND w.state='PENDING' AND a.received_at IS NOT NULL AND a.deleted_at IS NULL
  ) f
  WHERE w.company_organization_id IS NULL AND w.vehicle_id=s.vehicle_id AND w.period_id=s.period_id AND w.garage_id=s.garage_id AND w.state<>'CLEARED'
   AND ((s.can_submit AND w.submitted_by=actor)
    OR (s.can_review AND (w.state='CONFIRMED_PENDING_DELETE' OR f.odometer+f.bills>0)))
 ) q;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 RETURN jsonb_build_object('status','ready','vehicles',vehicles);
END $queue$;
COMMIT;
