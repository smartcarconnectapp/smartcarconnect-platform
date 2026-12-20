-- M46 GPS schema only. No runtime grants, M45 or activation. Exact reviewed source: d6355c5e1bc5e13d66570ec0d666ce9e2700677a

BEGIN;

DO $preflight$
BEGIN
 IF current_user <> 'scc_migration_login' THEN
   RAISE EXCEPTION 'M46 requires restricted migration login';
 END IF;
 IF to_regprocedure('scc.b09_personal_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)') IS NULL
 OR to_regprocedure('scc.b09_owner_location_with_personal(uuid,uuid,uuid,uuid,uuid)') IS NULL
 OR to_regclass('scc.b09_personal_drive_invitation') IS NOT NULL
 OR to_regclass('scc."PersonalGuestAndroidChallenge"') IS NOT NULL THEN
   RAISE EXCEPTION 'M46 unexpected M44 baseline or overlapping GPS objects';
 END IF;
END $preflight$;

-- Source: qualification/b09/personal-drive-invitation-candidate.sql
-- Candidate only, after M43 and vehicle-drive-admission-candidate.sql.
-- Grant authorizes driving, never GPS. No runtime/browser privileges in this candidate.

CREATE TABLE scc.b09_personal_drive_invitation (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL,
 period_id uuid NOT NULL,
 garage_id uuid NOT NULL,
 owner_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 invitee_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 issued_at timestamptz NOT NULL,
 starts_at timestamptz NOT NULL,
 ends_at timestamptz NOT NULL,
 accepted_at timestamptz,
 revoked_at timestamptz,
 FOREIGN KEY (period_id,vehicle_id,garage_id)
   REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId") ON DELETE RESTRICT,
 CHECK (invitee_id <> owner_id),
 CHECK (isfinite(issued_at) AND isfinite(starts_at) AND isfinite(ends_at)
   AND starts_at >= issued_at AND ends_at > starts_at AND ends_at <= issued_at + interval '30 days'),
 CHECK (accepted_at IS NULL OR (accepted_at >= issued_at AND accepted_at < ends_at)),
 CHECK (revoked_at IS NULL OR revoked_at >= coalesce(accepted_at,issued_at))
);
ALTER TABLE scc.b09_personal_drive_invitation OWNER TO scc_migration_login;
ALTER TABLE scc.b09_personal_drive_invitation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.b09_personal_drive_invitation FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX b09_personal_invitee_vehicle ON scc.b09_personal_drive_invitation
 (invitee_id,vehicle_id,garage_id,period_id,ends_at) WHERE revoked_at IS NULL;

CREATE FUNCTION scc.b09_personal_drive_invitation_action(
 p_subject uuid,p_session uuid,p_action text,p_invite uuid,p_vehicle uuid,p_scope uuid,
 p_invitee uuid,p_starts timestamptz,p_ends timestamptz,p_expected_period uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $b09$
DECLARE
 t timestamptz; actor uuid; owning_period uuid; i scc.b09_personal_drive_invitation%ROWTYPE;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('issue','list','accept','revoke') THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
   THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action='list' THEN
  RETURN jsonb_build_object('status','ready','invitations',coalesce((
   SELECT jsonb_agg(to_jsonb(x) ORDER BY x."endsAt",x."invitationId") FROM (
    SELECT q.id AS "invitationId",q.vehicle_id AS "vehicleId",q.period_id AS "periodId",
     CASE WHEN q.invitee_id=actor THEN 'incoming' ELSE 'outgoing' END AS direction,
     CASE WHEN q.owner_id=actor THEN right(q.invitee_id::text,8) END AS "recipientSuffix",
     coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถส่วนตัว') AS vehicle,
     q.starts_at AS "startsAt",q.ends_at AS "endsAt",q.accepted_at IS NOT NULL AS accepted
    FROM scc.b09_personal_drive_invitation q JOIN scc."Vehicle" v ON v.id=q.vehicle_id
    WHERE (q.invitee_id=actor OR q.owner_id=actor) AND q.revoked_at IS NULL AND q.ends_at>t
     AND EXISTS (SELECT 1 FROM scc."AppUser" u WHERE u.id=q.invitee_id AND u.status='ACTIVE')
     AND EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(q.owner_id,q.vehicle_id,q.garage_id) d
      WHERE d.period_id=q.period_id AND d.access_basis='VEHICLE_OWNER')
    ORDER BY q.ends_at,q.id LIMIT 100
   ) x),'[]'::jsonb));
 END IF;
 IF p_action='issue' THEN
  IF p_invite IS NULL OR p_vehicle IS NULL OR p_scope IS NULL OR p_invitee IS NULL
   OR p_ends IS NULL OR (p_starts IS NOT NULL AND NOT isfinite(p_starts)) OR NOT isfinite(p_ends)
   OR p_invitee=actor THEN RETURN '{"status":"invalid"}'; END IF;
  -- All issuers for this vehicle serialize, but overlapping invitations to distinct people are allowed.
  PERFORM 1 FROM scc."Vehicle" WHERE id=p_vehicle AND "garageId"=p_scope FOR UPDATE;
  SELECT d.period_id INTO owning_period
   FROM scc.b09_vehicle_drive_admission(actor,p_vehicle,p_scope) d
   WHERE d.access_basis='VEHICLE_OWNER';

  IF NOT FOUND OR (p_expected_period IS NOT NULL AND p_expected_period<>owning_period)
   OR NOT EXISTS (SELECT 1 FROM scc."AppUser" WHERE id=p_invitee AND status='ACTIVE')
   THEN RETURN '{"status":"denied"}'; END IF;
  t:=clock_timestamp();
  SELECT * INTO i FROM scc.b09_personal_drive_invitation WHERE id=p_invite;
  IF FOUND THEN
   IF i.owner_id=actor AND i.invitee_id=p_invitee AND i.vehicle_id=p_vehicle AND i.garage_id=p_scope
    AND i.period_id=owning_period AND i.ends_at=p_ends AND i.revoked_at IS NULL AND i.ends_at>t
    AND (p_starts IS NULL OR i.starts_at=greatest(p_starts,i.issued_at))
   THEN RETURN jsonb_build_object('status','ready','invitationId',i.id); END IF;
   RETURN '{"status":"conflict"}';
  END IF;
  IF p_ends<=greatest(p_starts,t) OR p_ends>t+interval '30 days'
   OR (p_starts IS NOT NULL AND p_starts<t-interval '1 minute')
   THEN RETURN '{"status":"invalid"}'; END IF;
  IF EXISTS (SELECT 1 FROM scc.b09_personal_drive_invitation q WHERE q.vehicle_id=p_vehicle
   AND q.period_id=owning_period AND q.invitee_id=p_invitee AND q.revoked_at IS NULL
   AND q.starts_at<p_ends AND q.ends_at>greatest(p_starts,t))
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_personal_drive_invitation(id,vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at)
   VALUES(p_invite,p_vehicle,owning_period,p_scope,actor,p_invitee,t,greatest(p_starts,t),p_ends);
  RETURN jsonb_build_object('status','ready','invitationId',p_invite);
 END IF;
 SELECT * INTO i FROM scc.b09_personal_drive_invitation WHERE id=p_invite
  AND (CASE WHEN p_action='accept' THEN invitee_id=actor ELSE owner_id=actor OR invitee_id=actor END) FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action='accept' THEN
  IF i.revoked_at IS NOT NULL OR i.ends_at<=t OR NOT EXISTS (
    SELECT 1 FROM scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) d
    WHERE d.period_id=i.period_id AND d.access_basis='VEHICLE_OWNER')
   THEN RETURN '{"status":"denied"}'; END IF;
  UPDATE scc.b09_personal_drive_invitation SET accepted_at=t WHERE id=i.id AND accepted_at IS NULL;
 ELSE
  -- Either participant may close the grant, even after the vehicle changes hands.
  UPDATE scc.b09_personal_drive_invitation SET revoked_at=t WHERE id=i.id AND revoked_at IS NULL;
 END IF;
 RETURN jsonb_build_object('status','ready','invitationId',i.id);
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $b09$;

-- A future consent/session start must obtain this row lock in the same transaction;
-- a future writer must separately verify consent, device, scope, sample time and no stop.
CREATE FUNCTION scc.b09_lock_active_personal_invitation(
 p_invite uuid,p_reporter uuid,p_vehicle uuid,p_scope uuid,p_period uuid
) RETURNS timestamptz LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $b09$
DECLARE i scc.b09_personal_drive_invitation%ROWTYPE; t timestamptz;
BEGIN
 SELECT * INTO i FROM scc.b09_personal_drive_invitation
 WHERE id=p_invite AND invitee_id=p_reporter AND vehicle_id=p_vehicle
 AND garage_id=p_scope AND period_id=p_period FOR SHARE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 IF i.revoked_at IS NOT NULL OR i.accepted_at IS NULL OR i.starts_at>t OR i.ends_at<=t
   OR NOT EXISTS (SELECT 1 FROM scc."AppUser" WHERE id=p_reporter AND status='ACTIVE')
   OR NOT EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) d
     WHERE d.period_id=i.period_id AND d.access_basis='VEHICLE_OWNER')
 THEN RETURN NULL; END IF;
 RETURN i.ends_at;
END $b09$;

-- Authenticated account-native chooser. No assignment is fabricated for owners.
-- Cursor is the last returned (scope,vehicle); scope is part of the selection.
CREATE FUNCTION scc.b09_drive_vehicle_choices(
 p_subject uuid,p_session uuid,p_after_scope uuid,p_after_vehicle uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $b09$
DECLARE actor uuid; t timestamptz;
BEGIN
 IF (p_after_scope IS NULL) <> (p_after_vehicle IS NULL) THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
  THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 RETURN jsonb_build_object('status','ready','choices',coalesce((
  WITH candidates(scope_id,vehicle_id) AS (
   SELECT g.id,v.id FROM scc."Garage" g JOIN scc."Vehicle" v ON v."garageId"=g.id
   WHERE g.kind='PERSONAL' AND g."createdById"=actor AND v.status='ACTIVE'
   UNION
   SELECT m."garageId",v.id FROM scc."FleetMembership" m JOIN scc."Vehicle" v ON v."garageId"=m."garageId"
   WHERE m."userId"=actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND v.status='ACTIVE'
   UNION
   SELECT m."garageId",f."vehicleId" FROM scc."FleetMembership" m JOIN scc."FleetVehicleUse" f ON f."garageId"=m."garageId"
   WHERE m."userId"=actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND f."revokedAt" IS NULL
   UNION
   SELECT a."garageId",a."vehicleId" FROM scc."FleetDriverAssignment" a
   WHERE a."userId"=actor AND a."revokedAt" IS NULL
   UNION
   SELECT i.garage_id,i.vehicle_id FROM scc.b09_personal_drive_invitation i
   WHERE i.invitee_id=actor AND i.accepted_at IS NOT NULL AND i.revoked_at IS NULL
  ), eligible AS (
   SELECT c.scope_id,c.vehicle_id,vp.id period_id,
    d.scope_kind,d.access_basis,l.id invitation_id,
    coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถ') vehicle,
    coalesce(o."displayName",g.name) label
   FROM candidates c
   JOIN scc."Vehicle" v ON v.id=c.vehicle_id AND v.status='ACTIVE'
   JOIN scc."Garage" g ON g.id=c.scope_id
   JOIN scc."VehicleOwnershipPeriod" vp ON vp."vehicleId"=v.id AND vp."garageId"=v."garageId"
    AND vp."endedAt" IS NULL AND vp."startedAt"<=statement_timestamp()
   LEFT JOIN scc."FleetOrganization" o ON o."garageId"=c.scope_id
   LEFT JOIN LATERAL (
    SELECT a.scope_kind,a.access_basis FROM scc.b09_vehicle_drive_admission(actor,c.vehicle_id,c.scope_id) a
    WHERE a.period_id=vp.id ORDER BY a.access_basis LIMIT 1
   ) d ON true
   LEFT JOIN LATERAL (
    -- This is for display only. Start must recheck with b09_lock_active_personal_invitation.
    SELECT i.id FROM scc.b09_personal_drive_invitation i
    WHERE d.access_basis IS NULL AND g.kind='PERSONAL' AND i.invitee_id=actor AND i.vehicle_id=c.vehicle_id
     AND i.garage_id=c.scope_id AND i.period_id=vp.id AND i.revoked_at IS NULL AND i.accepted_at IS NOT NULL
     AND i.starts_at<=t AND i.ends_at>t
     AND EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) a
       WHERE a.period_id=i.period_id AND a.access_basis='VEHICLE_OWNER')
    ORDER BY i.ends_at DESC,i.id LIMIT 1
   ) l ON true
   WHERE (p_after_scope IS NULL OR (c.scope_id,c.vehicle_id)>(p_after_scope,p_after_vehicle))
    AND (d.access_basis IS NOT NULL OR l.id IS NOT NULL)
   ORDER BY c.scope_id,c.vehicle_id LIMIT 51
  )
  SELECT jsonb_agg(jsonb_build_object('scopeId',scope_id,'vehicleId',vehicle_id,'periodId',period_id,
   'scopeKind',coalesce(scope_kind,'PERSONAL'),'accessBasis',coalesce(access_basis,'INVITED_DRIVER'),
   'invitationId',invitation_id,'vehicle',vehicle,'scope',label) ORDER BY scope_id,vehicle_id) FROM eligible
 ),'[]'::jsonb));
END $b09$;
ALTER FUNCTION scc.b09_drive_vehicle_choices(uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_drive_vehicle_choices(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_lock_active_personal_invitation(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid),
 scc.b09_lock_active_personal_invitation(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/company-phone-location-candidate.sql
-- Isolated qualification candidate; do not apply to DEV or grant runtime execution.

ALTER TABLE scc."PersonalLocationShare" ADD COLUMN "companyDriverAssignmentId" uuid REFERENCES scc."FleetDriverAssignment"(id) ON DELETE RESTRICT,
 ADD COLUMN "companyOwnerMembershipId" uuid REFERENCES scc."FleetMembership"(id) ON DELETE RESTRICT,
 ADD CONSTRAINT company_location_one_authority CHECK (num_nonnulls("companyDriverAssignmentId","companyOwnerMembershipId")<=1);
CREATE FUNCTION scc.b09_company_phone_location_with_authority(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_garage uuid,p_assignment uuid,p_owner_membership uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz(3); d scc."DurableAndroidDevice"%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); expiry timestamptz; scope_expiry timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest') OR p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_garage IS NULL OR num_nonnulls(p_assignment,p_owner_membership)<>1
 OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 -- Write/Stop order is serialized on the same handset. Registry revocation takes this row lock too.
 SELECT * INTO d FROM scc."DurableAndroidDevice" WHERE id=p_device AND "credentialDigest"=p_digest FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF d."revokedAt" IS NOT NULL OR t<d."enrolledAt" OR t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 t:=clock_timestamp();
 IF t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO s FROM scc."PersonalLocationShare" WHERE id=p_share;
 IF FOUND AND (s."deviceId"<>p_device OR s."vehicleId"<>p_vehicle OR s."periodId"<>p_period OR s."garageId"<>p_garage OR s."userId"<>d."userId" OR s."companyDriverAssignmentId" IS DISTINCT FROM p_assignment OR s."companyOwnerMembershipId" IS DISTINCT FROM p_owner_membership) THEN
   RETURN '{"status":"denied"}';
 END IF;
 IF p_action='stop' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   IF s.id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=s.id AND "stoppedAt" IS NULL;
   RETURN '{"status":"ready","sharingState":"stopped"}';
 END IF;
 -- Fleet mutation order is organization before assignment/membership.
 PERFORM 1 FROM scc."FleetOrganization" f WHERE f."garageId"=p_garage AND f.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_assignment IS NOT NULL THEN
 SELECT a."endsAt" INTO scope_expiry
 FROM scc."FleetDriverAssignment" a
 JOIN scc."FleetOrganization" f ON f."garageId"=a."garageId" AND f.status='ACTIVE'
 JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId"
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=coalesce(s."startedAt",t)
 JOIN scc."AppUser" u ON u.id=a."userId" AND u.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=a."periodId" AND o."vehicleId"=a."vehicleId" AND o."garageId"=a."garageId"
   AND o."endedAt" IS NULL AND o."startedAt"<=t
 JOIN scc."Vehicle" v ON v.id=a."vehicleId" AND v."garageId"=a."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=a."garageId" AND g.kind='ORGANIZATION'
 WHERE a.id=p_assignment AND a."userId"=d."userId" AND a."garageId"=p_garage
   AND a."ownedPeriodGarageId"=p_garage AND a."fleetUseId" IS NULL AND a."vehicleId"=p_vehicle
   AND a."periodId"=p_period AND a."revokedAt" IS NULL AND a."startsAt"<=t
   AND (a."endsAt" IS NULL OR t<a."endsAt")
 FOR SHARE OF a,f,m,u,o,v,g;
 ELSE
  PERFORM 1 FROM scc."FleetMembership" m
  JOIN scc."AppUser" u ON u.id=m."userId" AND u.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=m."garageId" AND g.kind='ORGANIZATION'
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id AND o."endedAt" IS NULL AND o."startedAt"<=t
  WHERE m.id=p_owner_membership AND m."userId"=d."userId" AND m."garageId"=p_garage
  AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=coalesce(s."startedAt",t)
  FOR SHARE OF m,u,g,v,o;
 END IF;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF t>=d."expiresAt" OR (scope_expiry IS NOT NULL AND t>=scope_expiry) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='start' THEN
   IF p_payload<> '{"consent":true,"permission":true}'::jsonb THEN RETURN '{"status":"denied"}'; END IF;
   IF s.id IS NOT NULL THEN
      IF s."stoppedAt" IS NOT NULL OR s."endsAt"<=t THEN RETURN '{"status":"denied"}'; END IF;
      expiry:=least(s."endsAt",scope_expiry);
   ELSE
      UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE "stoppedAt" IS NULL AND "endsAt"<=t
       AND ("vehicleId"=p_vehicle OR "deviceId"=p_device);
      expiry:=least(d."expiresAt",scope_expiry,t+interval '8 hours');
      INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","companyDriverAssignmentId","companyOwnerMembershipId")
      VALUES(p_share,p_vehicle,p_period,p_garage,d."userId",p_device,t,expiry,p_assignment,p_owner_membership) ON CONFLICT DO NOTHING;
      IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
   END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing','endsAt',to_char(expiry AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF s.id IS NULL OR s."stoppedAt" IS NOT NULL OR t>=s."endsAt" THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='permit' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing',
     'endsAt',to_char(least(s."endsAt",d."expiresAt",scope_expiry) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
     'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_payload))<>5
 OR NOT p_payload ?& ARRAY['eventId','occurredAt','latitude','longitude','accuracyMeters']
 OR jsonb_typeof(p_payload->'eventId') IS DISTINCT FROM 'string' OR (p_payload->>'eventId') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
 OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
 OR jsonb_typeof(p_payload->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(p_payload->'longitude') IS DISTINCT FROM 'number'
 OR jsonb_typeof(p_payload->'accuracyMeters') IS DISTINCT FROM 'number'
 THEN RETURN '{"status":"invalid"}'; END IF;
 evt:=(p_payload->>'eventId')::uuid; occurred:=(p_payload->>'occurredAt')::timestamptz;
 IF occurred<s."startedAt" OR occurred>t OR t-occurred>interval '10 minutes' THEN RETURN '{"status":"denied"}'; END IF;
 IF (p_payload->>'latitude')::numeric NOT BETWEEN -90 AND 90 OR (p_payload->>'longitude')::numeric NOT BETWEEN -180 AND 180 OR (p_payload->>'accuracyMeters')::numeric NOT BETWEEN 0 AND 10000 THEN
   RETURN '{"status":"invalid"}'; END IF;
 lat:=(p_payload->>'latitude')::numeric; lng:=(p_payload->>'longitude')::numeric; acc:=(p_payload->>'accuracyMeters')::numeric;
 SELECT * INTO old FROM scc."PersonalLocationPoint" WHERE "shareId"=s.id AND "eventId"=evt;
 IF FOUND THEN
   IF (old."occurredAt",old.latitude,old.longitude,old."accuracyMeters") IS DISTINCT FROM (occurred,lat,lng,acc) THEN RETURN '{"status":"conflict"}'; END IF;
   RETURN jsonb_build_object('status','ready','replayed',true);
 END IF;
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '240 seconds' AND occurred+interval '240 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;

ALTER FUNCTION scc.b09_company_phone_location_with_authority(uuid,text,text,uuid,uuid,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_phone_location_with_authority(uuid,text,text,uuid,uuid,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Authenticated driver gets own status only; never reads a point or falls back.
CREATE FUNCTION scc.b09_company_driver_location_status(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_garage uuid,p_assignment uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $s$
 WITH allowed AS (
  SELECT u.id user_id,m."joinedAt" membership_joined
  FROM scc."AppUser" u
  JOIN scc."FleetDriverAssignment" a ON a."userId"=u.id AND a.id=p_assignment
  JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId"
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  CROSS JOIN LATERAL scc.b09_durable_gps_admission(p_subject,p_session,p_vehicle,p_garage,p_period) p
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
   AND p.scope_kind='COMPANY' AND p.access_basis='ASSIGNED_DRIVER' AND p.may_read_precise IS FALSE
   AND a."vehicleId"=p_vehicle AND a."periodId"=p_period AND a."garageId"=p_garage
   AND a."ownedPeriodGarageId"=p_garage AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
   AND a."startsAt"<=statement_timestamp() AND (a."endsAt" IS NULL OR a."endsAt">statement_timestamp())
 )
 SELECT coalesce((
  SELECT jsonb_build_object('status','ready','view','driver','sharingState', CASE WHEN EXISTS (
     SELECT FROM scc."PersonalLocationShare" s
     JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
      AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp()
     WHERE s."companyDriverAssignmentId"=p_assignment AND s."userId"=a.user_id AND s."startedAt">=a.membership_joined
      AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."garageId"=p_garage
      AND s."stoppedAt" IS NULL AND s."startedAt"<=statement_timestamp() AND s."endsAt">statement_timestamp()
   ) THEN 'sharing' ELSE 'stopped' END)
  FROM allowed a
 ),'{"status":"denied"}'::jsonb);
$s$;
ALTER FUNCTION scc.b09_company_driver_location_status(uuid,uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_driver_location_status(uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/company-driver-location-web-candidate.sql
-- Qualification only. Apply after company-phone-location-candidate.sql in an isolated database.
-- Do not expose the assignment roster or grant hosted access.

CREATE FUNCTION scc.b09_company_driver_location_for_vehicle(
 p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_organization uuid
) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $s$
 WITH owner_scope AS MATERIALIZED (
  SELECT u.id AS user_id,m.id AS membership_id,f."garageId" AS garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  JOIN scc."FleetOrganization" f ON f.id=p_organization AND f."garageId"=m."garageId" AND f.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=f."garageId" AND g.kind='ORGANIZATION'
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
   AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND scc_auth_private.is_live_session(p_subject,p_session)
 ), exact AS MATERIALIZED (
  SELECT a.id,f."garageId" AS garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetDriverAssignment" a ON a."userId"=u.id
  JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=u.id
  JOIN scc."FleetOrganization" f ON f."garageId"=a."garageId" AND f.id=p_organization AND f.status='ACTIVE'
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
   AND scc_auth_private.is_live_session(p_subject,p_session)
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   AND a."vehicleId"=p_vehicle AND a."periodId"=p_period AND a."garageId"=f."garageId"
   AND a."ownedPeriodGarageId"=f."garageId" AND a."fleetUseId" IS NULL
   AND a."revokedAt" IS NULL AND a."startsAt"<=statement_timestamp()
   AND (a."endsAt" IS NULL OR a."endsAt">statement_timestamp())
 )
 SELECT CASE WHEN (SELECT count(*) FROM owner_scope)=1 THEN
  (SELECT jsonb_build_object('status','ready','view','driver','sharingState',CASE WHEN EXISTS(
   SELECT FROM scc."PersonalLocationShare" s JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
   JOIN scc."FleetMembership" m ON m.id=z.membership_id AND m."joinedAt"<=s."startedAt"
   WHERE s."companyOwnerMembershipId"=z.membership_id AND s."userId"=z.user_id AND s."garageId"=z.garage_id
   AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."stoppedAt" IS NULL
   AND d."revokedAt" IS NULL AND d."enrolledAt"<=statement_timestamp() AND d."expiresAt">statement_timestamp()
   AND s."startedAt"<=statement_timestamp() AND s."endsAt">statement_timestamp()
  ) THEN 'sharing' ELSE 'stopped' END) FROM owner_scope z)
 WHEN NOT EXISTS(SELECT FROM owner_scope) AND (SELECT count(*) FROM exact)=1 THEN
  scc.b09_company_driver_location_status(p_subject,p_session,p_vehicle,p_period,(SELECT garage_id FROM exact),(SELECT id FROM exact))
 ELSE '{"status":"denied"}'::jsonb END;
$s$;
ALTER FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/company-phone-location-route-candidate.sql
-- Qualification after the company phone location overlay. No runtime grants.

CREATE FUNCTION scc.b09_company_phone_location_for_vehicle(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_org uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $r$
DECLARE driver_id uuid; company_garage uuid; assignment_id uuid; owner_membership_id uuid; eligible uuid[];
BEGIN
 SELECT d."userId" INTO driver_id FROM scc."DurableAndroidDevice" d
 WHERE d.id=p_device AND d."credentialDigest"=p_digest AND d."revokedAt" IS NULL
 AND d."enrolledAt"<=clock_timestamp() AND d."expiresAt">clock_timestamp();
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 SELECT f."garageId" INTO company_garage FROM scc."FleetOrganization" f WHERE f.id=p_org;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 -- An existing share keeps its immutable assignment even after revocation so only its own handset can stop it.
 SELECT s."companyDriverAssignmentId",s."companyOwnerMembershipId" INTO assignment_id,owner_membership_id FROM scc."PersonalLocationShare" s
 WHERE s.id=p_share AND s."deviceId"=p_device AND s."userId"=driver_id
 AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."garageId"=company_garage;
 IF NOT FOUND THEN
   IF p_action IS DISTINCT FROM 'start' THEN RETURN '{"status":"denied"}';END IF;
   SELECT array_agg(m.id) INTO eligible FROM scc."FleetMembership" m
   WHERE m."userId"=driver_id AND m."garageId"=company_garage AND m.role='OWNER' AND m.status='ACTIVE'
   AND m."revokedAt" IS NULL AND m."joinedAt"<=clock_timestamp();
   IF cardinality(eligible)>1 THEN RETURN '{"status":"denied"}';END IF;
   IF cardinality(eligible)=1 THEN owner_membership_id:=eligible[1];
   ELSE
   SELECT array_agg(a.id) INTO eligible FROM scc."FleetDriverAssignment" a
   JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."userId"=a."userId" AND m."garageId"=a."garageId"
   WHERE a."userId"=driver_id AND a."vehicleId"=p_vehicle AND a."periodId"=p_period
   AND a."ownedPeriodGarageId"=company_garage AND a."garageId"=company_garage AND a."fleetUseId" IS NULL
   AND a."revokedAt" IS NULL AND a."startsAt"<=clock_timestamp() AND (a."endsAt" IS NULL OR a."endsAt">clock_timestamp())
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL;
   IF cardinality(eligible) IS DISTINCT FROM 1 THEN RETURN '{"status":"denied"}';END IF;
   assignment_id:=eligible[1];
   END IF;
 END IF;
 IF num_nonnulls(assignment_id,owner_membership_id)<>1 THEN RETURN '{"status":"denied"}';END IF;
 -- The core serializes the handset/vehicle and repeats all live authority and consent predicates before acting.
 RETURN scc.b09_company_phone_location_with_authority(p_device,p_digest,p_action,p_share,p_vehicle,p_period,company_garage,assignment_id,owner_membership_id,p_payload);
END $r$;
ALTER FUNCTION scc.b09_company_phone_location_for_vehicle(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_phone_location_for_vehicle(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/company-owner-location-candidate.sql
-- Isolated qualification candidate; no grants, route mounting, or live application.
-- Dependency: M44 + company-phone-location-candidate.sql

CREATE FUNCTION scc.b09_company_owner_location(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_company uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $map$
 WITH seconds AS MATERIALIZED (SELECT statement_timestamp() AS t),
 authorized AS MATERIALIZED (
  SELECT g.id garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  JOIN scc."FleetOrganization" f ON f.id=p_company AND f."garageId"=m."garageId" AND f.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=f."garageId" AND g.kind='ORGANIZATION'
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
   AND o."endedAt" IS NULL AND o."startedAt"<=(SELECT t FROM seconds)
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
    AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 ), live AS MATERIALIZED (
  SELECT s.id,s."startedAt",least(s."endsAt",d."expiresAt",a."endsAt") AS live_end
  FROM authorized z CROSS JOIN seconds t
  JOIN scc."PersonalLocationShare" s ON s."vehicleId"=p_vehicle AND s."periodId"=p_period
  JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
   AND d."revokedAt" IS NULL AND d."enrolledAt"<=t.t AND t.t<d."expiresAt"
  LEFT JOIN scc."FleetDriverAssignment" a ON a.id=s."companyDriverAssignmentId" AND a."userId"=s."userId"
   AND a."vehicleId"=s."vehicleId" AND a."periodId"=s."periodId" AND a."garageId"=s."garageId"
   AND a."ownedPeriodGarageId"=s."garageId" AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
   AND a."startsAt"<=t.t AND (a."endsAt" IS NULL OR t.t<a."endsAt")
  LEFT JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId"
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=s."startedAt"
  LEFT JOIN scc."FleetMembership" om ON om.id=s."companyOwnerMembershipId" AND om."garageId"=s."garageId" AND om."userId"=s."userId"
   AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL AND om."joinedAt"<=s."startedAt"
  JOIN scc."AppUser" u ON u.id=s."userId" AND u.status='ACTIVE'
  WHERE num_nonnulls(m.id,om.id)=1 AND s."garageId"=z.garage_id AND s."startedAt"<=t.t AND t.t<s."endsAt" AND s."stoppedAt" IS NULL
  LIMIT 2
 ), exact_live AS (SELECT * FROM live WHERE (SELECT count(*) FROM live)=1)
 SELECT CASE WHEN (SELECT count(*) FROM authorized)<>1 THEN '{"status":"denied"}'::jsonb
 ELSE jsonb_build_object('status','ready','view','owner','scope',jsonb_build_object(
  'kind','COMPANY','scopeId',p_company,'vehicleId',p_vehicle,'periodId',p_period),
  'sharingState',CASE (SELECT count(*) FROM live) WHEN 0 THEN 'stopped' WHEN 1 THEN 'sharing' ELSE 'unknown' END,
  'latest',(SELECT jsonb_build_object(
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters")
  FROM exact_live s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id
  CROSS JOIN seconds t WHERE p."expiresAt">t.t AND p."receivedAt"<=t.t
    AND p."occurredAt">=s."startedAt" AND p."occurredAt"<s.live_end
    AND p."occurredAt"<=p."receivedAt"
  ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" LIMIT 1))
 || coalesce((SELECT jsonb_build_object('startedAt',to_char(l."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
  'endsAt',to_char(l.live_end AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) FROM exact_live l),'{}'::jsonb)
 END;
$map$;
ALTER FUNCTION scc.b09_company_owner_location(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_owner_location(uuid,uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/company-driver-enrollment-candidate.sql
-- Qualification only. One existing account handset vault; no separate device registration.

CREATE FUNCTION scc.b09_company_driver_issue_scope(
 subj uuid,sid uuid,vehicle uuid,p_org uuid,period uuid,attempt uuid,proof text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $link$
BEGIN
 IF scc.b09_company_driver_location_for_vehicle(subj,sid,vehicle,period,p_org)->>'status' IS DISTINCT FROM 'ready' THEN RETURN false;END IF;
 RETURN scc.b09_durable_android_issue_scope(subj,sid,vehicle,'COMPANY',p_org,period,NULL,attempt,proof);
END $link$;
ALTER FUNCTION scc.b09_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/personal-guest-location-candidate.sql
-- Unapplied qualification only. Depends on M44 + personal-drive-invitation schema.

ALTER TABLE scc."PersonalLocationShare"
 ADD COLUMN "guestInvitationId" uuid REFERENCES scc.b09_personal_drive_invitation(id) ON DELETE RESTRICT,
 ADD COLUMN "guestAudienceOwnerId" uuid REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 ADD CONSTRAINT personal_guest_audience_complete CHECK (("guestInvitationId" IS NULL)=("guestAudienceOwnerId" IS NULL));
CREATE FUNCTION scc.b09_personal_guest_phone_location(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_invite uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz(3); d scc."DurableAndroidDevice"%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); expiry timestamptz; invite_expiry timestamptz; p_garage uuid; audience uuid; owner_label text;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest','audience') OR p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_invite IS NULL
 OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 -- Write/Stop order is serialized on the same handset. Registry revocation takes this row lock too.
 SELECT * INTO d FROM scc."DurableAndroidDevice" WHERE id=p_device AND "credentialDigest"=p_digest FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF d."revokedAt" IS NOT NULL OR t<d."enrolledAt" OR t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 t:=clock_timestamp();
 IF t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO s FROM scc."PersonalLocationShare" WHERE id=p_share;
 IF FOUND AND (s."deviceId"<>p_device OR s."vehicleId"<>p_vehicle OR s."periodId"<>p_period OR s."userId"<>d."userId" OR s."guestInvitationId" IS DISTINCT FROM p_invite OR s."guestAudienceOwnerId" IS NULL) THEN
   RETURN '{"status":"denied"}';
 END IF;
 IF p_action='stop' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   IF s.id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=s.id AND "stoppedAt" IS NULL;
   RETURN '{"status":"ready","sharingState":"stopped"}';
 END IF;
 SELECT q.garage_id,q.owner_id INTO p_garage,audience FROM scc.b09_personal_drive_invitation q
 WHERE q.id=p_invite AND q.invitee_id=d."userId" AND q.vehicle_id=p_vehicle AND q.period_id=p_period;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 invite_expiry:=scc.b09_lock_active_personal_invitation(p_invite,d."userId",p_vehicle,p_garage,p_period);
 IF invite_expiry IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 SELECT left(nullif(btrim(u."displayName"),''),120) INTO owner_label
 FROM scc."VehicleOwnershipPeriod" o
 JOIN scc."Vehicle" v ON v.id=o."vehicleId" AND v."garageId"=o."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=o."garageId" AND g.kind='PERSONAL' AND g."createdById"=audience
 JOIN scc."GarageMembership" m ON m."garageId"=g.id AND m."userId"=audience AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."AppUser" u ON u.id=audience AND u.status='ACTIVE'
 JOIN scc."AppUser" guest ON guest.id=d."userId" AND guest.status='ACTIVE'
 WHERE o.id=p_period AND o."vehicleId"=p_vehicle AND o."garageId"=p_garage AND o."endedAt" IS NULL AND o."startedAt"<=t
 FOR SHARE OF o,v,g,m,u,guest;
 IF NOT FOUND OR (s.id IS NOT NULL AND (s."garageId"<>p_garage OR s."guestAudienceOwnerId"<>audience)) THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF t>=invite_expiry OR t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='audience' THEN
  IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
  IF owner_label IS NULL THEN RETURN '{"status":"denied"}'; END IF;
  RETURN jsonb_build_object('status','ready','ownerLabel',owner_label,'audienceOwnerId',audience);
 END IF;
 IF p_action='start' THEN
   IF owner_label IS NULL OR p_payload<>jsonb_build_object('consent',true,'permission',true,'audienceOwnerId',audience) THEN RETURN '{"status":"denied"}'; END IF;
   IF s.id IS NOT NULL THEN
      IF s."stoppedAt" IS NOT NULL OR s."endsAt"<=t THEN RETURN '{"status":"denied"}'; END IF;
      expiry:=least(s."endsAt",invite_expiry);
   ELSE
      UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE "stoppedAt" IS NULL AND "endsAt"<=t
       AND ("vehicleId"=p_vehicle OR "deviceId"=p_device);
      expiry:=least(d."expiresAt",invite_expiry,t+interval '8 hours');
      INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","guestInvitationId","guestAudienceOwnerId")
      VALUES(p_share,p_vehicle,p_period,p_garage,d."userId",p_device,t,expiry,p_invite,audience) ON CONFLICT DO NOTHING;
      IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
   END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing','endsAt',to_char(expiry AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF s.id IS NULL OR s."stoppedAt" IS NOT NULL OR t>=s."endsAt" THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='permit' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing',
     'endsAt',to_char(least(s."endsAt",d."expiresAt",invite_expiry) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
     'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_payload))<>5
 OR NOT p_payload ?& ARRAY['eventId','occurredAt','latitude','longitude','accuracyMeters']
 OR jsonb_typeof(p_payload->'eventId') IS DISTINCT FROM 'string' OR (p_payload->>'eventId') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
 OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
 OR jsonb_typeof(p_payload->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(p_payload->'longitude') IS DISTINCT FROM 'number'
 OR jsonb_typeof(p_payload->'accuracyMeters') IS DISTINCT FROM 'number'
 THEN RETURN '{"status":"invalid"}'; END IF;
 evt:=(p_payload->>'eventId')::uuid; occurred:=(p_payload->>'occurredAt')::timestamptz;
 IF occurred<s."startedAt" OR occurred>t OR t-occurred>interval '10 minutes' THEN RETURN '{"status":"denied"}'; END IF;
 IF (p_payload->>'latitude')::numeric NOT BETWEEN -90 AND 90 OR (p_payload->>'longitude')::numeric NOT BETWEEN -180 AND 180 OR (p_payload->>'accuracyMeters')::numeric NOT BETWEEN 0 AND 10000 THEN
   RETURN '{"status":"invalid"}'; END IF;
 lat:=(p_payload->>'latitude')::numeric; lng:=(p_payload->>'longitude')::numeric; acc:=(p_payload->>'accuracyMeters')::numeric;
 SELECT * INTO old FROM scc."PersonalLocationPoint" WHERE "shareId"=s.id AND "eventId"=evt;
 IF FOUND THEN
   IF (old."occurredAt",old.latitude,old.longitude,old."accuracyMeters") IS DISTINCT FROM (occurred,lat,lng,acc) THEN RETURN '{"status":"conflict"}'; END IF;
   RETURN jsonb_build_object('status','ready','replayed',true);
 END IF;
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '240 seconds' AND occurred+interval '240 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;


-- Owner-side read uses only the current live guest grant with the consented audience.
CREATE FUNCTION scc.b09_personal_owner_guest_location(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $map$
 WITH owner AS MATERIALIZED (
  SELECT u.id FROM scc."AppUser" u
  CROSS JOIN LATERAL scc.b09_durable_gps_admission(p_subject,p_session,p_vehicle,p_garage,p_period) a
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
   AND a.scope_kind='PERSONAL' AND a.access_basis='VEHICLE_OWNER' AND a.may_read_precise
 ), current_share AS MATERIALIZED (
  SELECT s.id,s."startedAt",CASE WHEN s."guestInvitationId" IS NULL THEN 'owner' ELSE 'guest' END reporter_role,least(s."endsAt",i.ends_at,d."expiresAt") live_end
  FROM owner o
  JOIN scc."PersonalLocationShare" s ON (s."guestAudienceOwnerId"=o.id OR
    (s."guestInvitationId" IS NULL AND s."guestAudienceOwnerId" IS NULL AND s."userId"=o.id))
   AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."garageId"=p_garage
  LEFT JOIN scc.b09_personal_drive_invitation i ON i.id=s."guestInvitationId" AND i.owner_id=o.id
   AND i.invitee_id=s."userId" AND i.vehicle_id=s."vehicleId" AND i.garage_id=s."garageId" AND i.period_id=s."periodId"
   AND i.accepted_at IS NOT NULL AND i.revoked_at IS NULL AND i.starts_at<=statement_timestamp() AND i.ends_at>statement_timestamp()
  JOIN scc."AppUser" g ON g.id=s."userId" AND g.status='ACTIVE'
  JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
   AND d."revokedAt" IS NULL AND d."enrolledAt"<=statement_timestamp() AND d."expiresAt">statement_timestamp()
  WHERE (s."guestInvitationId" IS NULL OR i.id IS NOT NULL)
   AND s."stoppedAt" IS NULL AND s."startedAt"<=statement_timestamp() AND s."endsAt">statement_timestamp()
  LIMIT 2
 ), exact_share AS (SELECT * FROM current_share WHERE (SELECT count(*) FROM current_share)=1)
 SELECT CASE WHEN (SELECT count(*) FROM owner)<>1 THEN '{"status":"denied"}'::jsonb ELSE
 jsonb_build_object('status','ready','view','owner','scope',jsonb_build_object('kind','PERSONAL','scopeId',p_garage,'vehicleId',p_vehicle,'periodId',p_period),
 'sharingState',CASE (SELECT count(*) FROM current_share) WHEN 0 THEN 'stopped' WHEN 1 THEN 'sharing' ELSE 'unknown' END,
 'latest',(SELECT jsonb_build_object('occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters")
 FROM exact_share s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id
 WHERE p."expiresAt">statement_timestamp() AND p."receivedAt"<=statement_timestamp()
  AND p."occurredAt">=s."startedAt" AND p."occurredAt"<s.live_end AND p."occurredAt"<=p."receivedAt"
 ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" LIMIT 1))
 ||coalesce((SELECT jsonb_build_object('reporterRole',s.reporter_role,'startedAt',to_char(s."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'endsAt',to_char(s.live_end AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) FROM exact_share s),'{}'::jsonb) END;
$map$;

CREATE FUNCTION scc.b09_personal_guest_status(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_invite uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $state$
 WITH allowed AS (
  SELECT i.* FROM scc.b09_personal_drive_invitation i
  JOIN scc."AppUser" guest ON guest.id=i.invitee_id AND guest."authSubject"=p_subject AND guest.status='ACTIVE'
  CROSS JOIN LATERAL scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) a
  WHERE coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
   AND i.id=p_invite AND i.vehicle_id=p_vehicle AND i.period_id=p_period
   AND i.accepted_at IS NOT NULL AND i.revoked_at IS NULL AND i.starts_at<=statement_timestamp() AND i.ends_at>statement_timestamp()
   AND a.scope_kind='PERSONAL' AND a.access_basis='VEHICLE_OWNER' AND a.period_id=i.period_id
 ) SELECT coalesce((SELECT jsonb_build_object('status','ready','view','driver',
   'sharingState',CASE WHEN EXISTS(SELECT FROM scc."PersonalLocationShare" s
    JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
      AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp()
    WHERE s."guestInvitationId"=i.id AND s."guestAudienceOwnerId"=i.owner_id AND s."userId"=i.invitee_id
      AND s."vehicleId"=i.vehicle_id AND s."periodId"=i.period_id AND s."garageId"=i.garage_id
      AND s."stoppedAt" IS NULL AND s."startedAt"<=statement_timestamp() AND s."endsAt">statement_timestamp())
   THEN 'sharing' ELSE 'stopped' END) FROM allowed i),'{"status":"denied"}'::jsonb);
$state$;
ALTER FUNCTION scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_personal_owner_guest_location(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_personal_guest_status(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION
 scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb),
 scc.b09_personal_owner_guest_location(uuid,uuid,uuid,uuid,uuid),
 scc.b09_personal_guest_status(uuid,uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/personal-guest-enrollment-candidate.sql
-- Qualification only. Guest-specific challenge cannot be consumed by the old owner/company route.

CREATE TABLE scc."PersonalGuestAndroidChallenge" (
 id uuid PRIMARY KEY,
 "invitationId" uuid NOT NULL REFERENCES scc.b09_personal_drive_invitation(id) ON DELETE RESTRICT,
 "authSubject" uuid NOT NULL,
 "browserSession" uuid NOT NULL,
 "proofDigest" text NOT NULL CHECK ("proofDigest" ~ '^[0-9a-f]{64}$'),
 "issuedAt" timestamptz NOT NULL,
 "expiresAt" timestamptz NOT NULL CHECK ("expiresAt">"issuedAt" AND "expiresAt"<="issuedAt"+interval '2 minutes'),
 "consumedAt" timestamptz CHECK ("consumedAt">="issuedAt" AND "consumedAt"<"expiresAt"),
 "deviceId" uuid REFERENCES scc."DurableAndroidDevice"(id),
 CHECK (("consumedAt" IS NULL)=("deviceId" IS NULL))
);
ALTER TABLE scc."PersonalGuestAndroidChallenge" OWNER TO scc_migration_login;
ALTER TABLE scc."PersonalGuestAndroidChallenge" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."PersonalGuestAndroidChallenge" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX ON scc."PersonalGuestAndroidChallenge"("expiresAt");
CREATE FUNCTION scc.b09_personal_guest_issue_scope(subj uuid,sid uuid,vehicle uuid,invite uuid,period uuid,attempt uuid,proof text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $g$
DECLARE i scc.b09_personal_drive_invitation%ROWTYPE; actor uuid; t timestamptz; deadline timestamptz;
BEGIN
 IF attempt IS NULL OR proof IS NULL OR proof !~ '^[a-f0-9]{64}$' OR NOT coalesce(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN false; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=subj AND u.status='ACTIVE';
 SELECT * INTO i FROM scc.b09_personal_drive_invitation x WHERE x.id=invite AND x.invitee_id=actor AND x.vehicle_id=vehicle AND x.period_id=period;
 IF NOT FOUND THEN RETURN false;END IF;
 deadline:=scc.b09_lock_active_personal_invitation(i.id,actor,i.vehicle_id,i.garage_id,i.period_id);
 t:=clock_timestamp();
 IF deadline IS NULL OR t>=deadline OR EXISTS(SELECT FROM scc."DurableAndroidEnrollmentChallenge" c WHERE c.id=attempt) THEN RETURN false; END IF;
 INSERT INTO scc."PersonalGuestAndroidChallenge" VALUES(attempt,invite,subj,sid,proof,t,least(deadline,t+interval '2 minutes'),NULL,NULL) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $g$;
CREATE FUNCTION scc.b09_guest_aware_claim_route(attempt uuid,proof text,device uuid,credential text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $g$
DECLARE c scc."PersonalGuestAndroidChallenge"%ROWTYPE; i scc.b09_personal_drive_invitation%ROWTYPE; actor uuid; linked uuid; t timestamptz; deadline timestamptz;
BEGIN
 SELECT * INTO c FROM scc."PersonalGuestAndroidChallenge" x WHERE x.id=attempt FOR UPDATE;
 IF NOT FOUND THEN RETURN scc.b09_durable_android_claim_route(attempt,proof,device,credential);END IF;
 IF device IS NULL OR proof IS NULL OR credential IS NULL OR proof !~ '^[a-f0-9]{64}$' OR credential !~ '^[a-f0-9]{64}$' OR proof=credential
 OR c."proofDigest" IS DISTINCT FROM proof OR c."consumedAt" IS NOT NULL OR NOT coalesce(scc_auth_private.is_live_session(c."authSubject",c."browserSession"),false)
 THEN RETURN NULL;END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=c."authSubject" AND u.status='ACTIVE';
 SELECT * INTO i FROM scc.b09_personal_drive_invitation x WHERE x.id=c."invitationId" AND x.invitee_id=actor;
 IF NOT FOUND THEN RETURN NULL;END IF;
 deadline:=scc.b09_lock_active_personal_invitation(i.id,actor,i.vehicle_id,i.garage_id,i.period_id);
 t:=clock_timestamp();
 IF deadline IS NULL OR t>=least(deadline,c."expiresAt") THEN RETURN NULL;END IF;
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(device,actor,credential,t,t+interval '30 days') ON CONFLICT (id) DO NOTHING RETURNING id INTO linked;
 IF NOT FOUND THEN
  SELECT d.id INTO linked FROM scc."DurableAndroidDevice" d WHERE d.id=device AND d."userId"=actor AND d."credentialDigest"=credential AND d."revokedAt" IS NULL AND d."expiresAt">t FOR SHARE;
 END IF;
 IF linked IS NULL THEN RETURN NULL;END IF;
 t:=clock_timestamp();
 IF t>=least(deadline,c."expiresAt") THEN RAISE SQLSTATE 'P0004';END IF;
 UPDATE scc."PersonalGuestAndroidChallenge" q SET "consumedAt"=t,"deviceId"=linked WHERE q.id=attempt;
 RETURN linked;
EXCEPTION WHEN SQLSTATE 'P0004' THEN RETURN NULL;
END $g$;
CREATE FUNCTION scc.b09_guest_aware_enrollment_status(subj uuid,sid uuid,attempt uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $g$
DECLARE c scc."PersonalGuestAndroidChallenge"%ROWTYPE;
BEGIN
 SELECT * INTO c FROM scc."PersonalGuestAndroidChallenge" x WHERE x.id=attempt;
 IF NOT FOUND THEN RETURN scc.b09_durable_android_enrollment_status(subj,sid,attempt);END IF;
 IF c."authSubject" IS DISTINCT FROM subj OR c."browserSession" IS DISTINCT FROM sid OR NOT coalesce(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN NULL;END IF;
 IF c."consumedAt" IS NOT NULL THEN RETURN 'linked';END IF;
 RETURN CASE WHEN clock_timestamp()<c."expiresAt" THEN 'pending' ELSE 'expired' END;
END $g$;
ALTER FUNCTION scc.b09_personal_guest_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_guest_aware_claim_route(uuid,text,uuid,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_guest_aware_enrollment_status(uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_personal_guest_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text),scc.b09_guest_aware_claim_route(uuid,text,uuid,text),scc.b09_guest_aware_enrollment_status(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/personal-guest-compatible-owner-candidate.sql
-- The old HTTP owner map must not bypass guest revoke when the guest overlay is enabled.

CREATE FUNCTION scc.b09_owner_location_guest_compatible(subj uuid,sid uuid,vehicle uuid,period uuid,scope uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $m$
DECLARE r jsonb;
BEGIN
 r:=scc.b09_personal_owner_guest_location(subj,sid,vehicle,period,scope);
 IF r->>'status'='ready' THEN RETURN r;END IF;
 -- Non-personal clients of the original URL retain only the exact company-owned reader contract.
 r:=scc.b02_owner_vehicle_location(subj,sid,vehicle,period,scope);
 IF r->>'status'='ready' AND r#>>'{scope,kind}'='COMPANY' THEN RETURN r;END IF;
 RETURN '{"status":"denied"}';
END $m$;
ALTER FUNCTION scc.b09_owner_location_guest_compatible(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_owner_location_guest_compatible(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

DO $postflight$
DECLARE entry record;
BEGIN
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname='scc' AND c.relname IN ('b09_personal_drive_invitation','PersonalGuestAndroidChallenge','PersonalLocationShare')
       AND c.relrowsecurity)<>3
    OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='scc' AND c.relname IN ('b09_personal_drive_invitation','PersonalGuestAndroidChallenge','PersonalLocationShare')
        AND NOT c.relrowsecurity) THEN
   RAISE EXCEPTION 'M46 row security not enforced';
 END IF;
 FOR entry IN SELECT p.oid,p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='scc' AND p.proname IN (
 'b09_personal_phone_location','b09_owner_location_with_personal',
 'b09_company_phone_location_for_vehicle','b09_company_owner_location','b09_company_driver_location_for_vehicle',
 'b09_personal_guest_phone_location','b09_personal_guest_status','b09_personal_owner_guest_location','b09_owner_location_guest_compatible',
 'b09_company_driver_issue_scope','b09_personal_guest_issue_scope','b09_guest_aware_claim_route',
 'b09_guest_aware_enrollment_status','b09_personal_drive_invitation_action')
 LOOP
  IF has_function_privilege('scc_app_login',entry.oid,'EXECUTE') OR has_function_privilege('anon',entry.oid,'EXECUTE')
     OR has_function_privilege('authenticated',entry.oid,'EXECUTE') OR has_function_privilege('service_role',entry.oid,'EXECUTE') THEN
   RAISE EXCEPTION 'M46 runtime grant must remain closed: %',entry.proname;
  END IF;
 END LOOP;
END $postflight$;

COMMIT;

