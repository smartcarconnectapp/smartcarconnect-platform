-- B09 integrated enrollment candidate. Apply only to a disposable/staging database after M43.
BEGIN;
CREATE TABLE IF NOT EXISTS scc.b09_phone_enrollment_grant (
 id uuid PRIMARY KEY,
 subject_id uuid NOT NULL,
 session_id uuid NOT NULL,
 assignment_id uuid NOT NULL,
 grant_hash text NOT NULL CHECK (grant_hash ~ '^[a-f0-9]{64}$'),
 verifier_hash text NOT NULL CHECK (verifier_hash ~ '^[a-f0-9]{64}$'),
 expires_at timestamptz(3) NOT NULL,
 consumed_digest text CHECK (consumed_digest ~ '^[a-f0-9]{64}$')
);
ALTER TABLE scc.b09_phone_enrollment_grant OWNER TO scc_migration_login;
ALTER TABLE scc.b09_phone_enrollment_grant ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.b09_phone_enrollment_grant FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.b09_phone_enrollment(p_action text,p_subject uuid,p_session uuid,p_assignment uuid,
 p_source uuid,p_grant text,p_verifier text,p_device text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz(3):=date_trunc('milliseconds',clock_timestamp());
 u uuid; a scc."FleetDriverAssignment"%ROWTYPE; h scc.b09_phone_enrollment_grant%ROWTYPE; result jsonb; lim timestamptz(3);
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('assignments','authorize','redeem') THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_action='redeem' THEN
  IF p_source IS NULL OR p_grant IS NULL OR p_grant !~ '^[a-f0-9]{64}$' OR p_verifier IS NULL OR p_verifier !~ '^[a-f0-9]{64}$'
    OR p_device IS NULL OR p_device !~ '^[a-f0-9]{64}$' THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT * INTO h FROM scc.b09_phone_enrollment_grant WHERE id=p_source AND assignment_id=p_assignment
    AND grant_hash=p_grant AND verifier_hash=p_verifier AND expires_at>t FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  p_subject:=h.subject_id; p_session:=h.session_id;
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='assignments' THEN
  RETURN jsonb_build_object('status','ready','assignments',coalesce((
   SELECT jsonb_agg(row_to_json(x)) FROM (
    SELECT f.id AS "assignmentId",v.id AS "vehicleId",o."displayName" AS organization,
     coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถบริษัท') AS vehicle
    FROM scc."FleetDriverAssignment" f
    JOIN scc."FleetMembership" m ON m.id=f."membershipId" AND m."garageId"=f."garageId" AND m."userId"=f."userId"
    JOIN scc."FleetOrganization" o ON o."garageId"=f."garageId"
    JOIN scc."VehicleOwnershipPeriod" op ON op.id=f."periodId" AND op."vehicleId"=f."vehicleId"
    JOIN scc."Vehicle" v ON v.id=f."vehicleId" AND v."garageId"=op."garageId"
    WHERE f."userId"=u AND f."revokedAt" IS NULL AND f."startsAt"<=t AND (f."endsAt" IS NULL OR f."endsAt">t)
     AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND o.status='ACTIVE'
     AND v.status='ACTIVE' AND op."endedAt" IS NULL AND op."startedAt"<=t
     AND (f."fleetUseId" IS NULL OR EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x.id=f."fleetUseId"
      AND x."revokedAt" IS NULL AND x."startsAt"<=t AND (x."endsAt" IS NULL OR x."endsAt">t)))
    ORDER BY o."displayName",vehicle,f.id LIMIT 30
   ) x),'[]'::jsonb));
 END IF;

 SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=p_assignment AND "userId"=u FOR SHARE;
 IF NOT FOUND OR a."revokedAt" IS NOT NULL OR a."startsAt">t OR (a."endsAt" IS NOT NULL AND a."endsAt"<=t)
  OR NOT EXISTS(SELECT 1 FROM scc."FleetMembership" m JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId"
   JOIN scc."VehicleOwnershipPeriod" op ON op.id=a."periodId" AND op."vehicleId"=a."vehicleId"
   JOIN scc."Vehicle" v ON v.id=a."vehicleId" AND v."garageId"=op."garageId"
   WHERE m.id=a."membershipId" AND m."userId"=u AND m."garageId"=a."garageId" AND m.role='DRIVER'
    AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND o.status='ACTIVE' AND v.status='ACTIVE'
    AND op."endedAt" IS NULL AND op."startedAt"<=t FOR SHARE OF m,o,op,v)
  OR (a."fleetUseId" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x.id=a."fleetUseId"
    AND x."revokedAt" IS NULL AND x."startsAt"<=t AND (x."endsAt" IS NULL OR x."endsAt">t) FOR SHARE))
 THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-b09-phone:'||p_assignment::text,0));

 IF p_action='authorize' THEN
  IF p_source IS NULL OR p_grant IS NULL OR p_grant !~ '^[a-f0-9]{64}$' OR p_verifier IS NULL OR p_verifier !~ '^[a-f0-9]{64}$'
    OR p_device IS NOT NULL THEN RETURN '{"status":"invalid"}'; END IF;
  -- Expiry is structural; bounded cleanup keeps failed journeys from accumulating.
  DELETE FROM scc.b09_phone_enrollment_grant WHERE id IN (
   SELECT id FROM scc.b09_phone_enrollment_grant WHERE expires_at<=t ORDER BY expires_at LIMIT 100 FOR UPDATE SKIP LOCKED);
  IF EXISTS(SELECT 1 FROM scc.b09_phone_enrollment_grant WHERE session_id=p_session AND assignment_id=p_assignment
            AND expires_at>t AND consumed_digest IS NULL)
  THEN RETURN '{"status":"conflict"}'; END IF;
  lim:=least(a."endsAt",t+interval '2 minutes');
  INSERT INTO scc.b09_phone_enrollment_grant VALUES(p_source,p_subject,p_session,p_assignment,p_grant,p_verifier,lim,NULL);
  RETURN jsonb_build_object('status','ready','validUntil',lim);
 END IF;

 IF h.consumed_digest IS NOT NULL THEN
  IF h.consumed_digest<>p_device THEN RETURN '{"status":"denied"}'; END IF;
  SELECT c."validUntil" INTO lim FROM scc."TelemetryCredential" c JOIN scc."TelemetrySource" s ON s.id=c."sourceId"
   WHERE c."sourceId"=p_source AND c."keyRef"='b01-device:'||p_assignment::text||':'||p_device
    AND c."revokedAt" IS NULL AND c."validUntil">t AND s."revokedAt" IS NULL;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  RETURN jsonb_build_object('status','ready','validUntil',lim);
 END IF;

 IF EXISTS(SELECT 1 FROM scc."TelemetryCredential" c JOIN scc."TelemetrySource" s ON s.id=c."sourceId"
  WHERE c."garageId"=a."garageId" AND s."revokedAt" IS NULL AND c."revokedAt" IS NULL AND c."validUntil">t
   AND starts_with(c."keyRef",'b01-device:'||p_assignment::text||':'))
 THEN RETURN '{"status":"conflict"}'; END IF;
 INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","enrolledById","enrolledAt")
  VALUES(p_source,a."garageId",'PERSONAL_PHONE',u,t);
 INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId",
   "fleetUseId","boundById","startsAt","endsAt")
  VALUES(gen_random_uuid(),p_source,a."garageId",'PERSONAL_PHONE',a."vehicleId",a."periodId",a."ownedPeriodGarageId",
   a."fleetUseId",u,t,a."endsAt");
 INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil","createdAt")
  VALUES(gen_random_uuid(),p_source,a."garageId",'PERSONAL_PHONE','b01-pair:'||p_assignment::text||':'||p_grant,t,h.expires_at,t);
 result:=scc.b01_android_enrollment(p_subject,p_session,'redeem',p_assignment,p_source,p_grant,p_device);
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION USING ERRCODE='P0750',MESSAGE='Enrollment denied'; END IF;
 UPDATE scc.b09_phone_enrollment_grant SET consumed_digest=p_device WHERE id=p_source;
 RETURN result;
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
 WHEN SQLSTATE 'P0750' THEN RETURN '{"status":"denied"}';
END $body$;
ALTER FUNCTION scc.b09_phone_enrollment(text,uuid,uuid,uuid,uuid,text,text,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_phone_enrollment(text,uuid,uuid,uuid,uuid,text,text,text)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b09_phone_enrollment(text,uuid,uuid,uuid,uuid,text,text,text) TO scc_app_login;
COMMIT;

-- Uses the organization's existing active tracking policy; does not create default consent, policy or live work.
BEGIN;
CREATE OR REPLACE FUNCTION scc.b09_schedule_phone_window(p_subject uuid,p_session uuid,p_assignment uuid,
 p_window uuid,p_starts timestamptz,p_ends timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz(3):=date_trunc('milliseconds',clock_timestamp()); u uuid;
 a scc."FleetDriverAssignment"%ROWTYPE; w scc."TrackingWorkWindow"%ROWTYPE; pol uuid;
BEGIN
 IF p_window IS NULL OR p_assignment IS NULL OR p_starts IS NULL OR p_ends IS NULL
    OR NOT isfinite(p_starts) OR NOT isfinite(p_ends) OR p_ends<=p_starts OR p_ends>p_starts+interval '12 hours'
    OR p_starts>t+interval '31 days' THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=p_assignment FOR SHARE;
 IF NOT FOUND OR a."revokedAt" IS NOT NULL OR NOT EXISTS(
  SELECT 1 FROM scc."FleetMembership" m JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId"
  WHERE m."garageId"=a."garageId" AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE'
   AND m."revokedAt" IS NULL AND o.status='ACTIVE' FOR SHARE OF m,o)
 THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-b09-window:'||p_assignment::text,0));
 SELECT * INTO w FROM scc."TrackingWorkWindow" WHERE id=p_window FOR SHARE;
 IF FOUND THEN
  IF w."driverAssignmentId"=p_assignment AND w."startsAt"=p_starts AND w."endsAt"=p_ends AND w."revokedAt" IS NULL
   THEN RETURN jsonb_build_object('status','ready','windowId',p_window); END IF;
  RETURN '{"status":"conflict"}';
 END IF;
 IF p_starts<t-interval '30 seconds' OR p_starts<a."startsAt" OR (a."endsAt" IS NOT NULL AND p_ends>a."endsAt")
   THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT id INTO pol FROM scc."TrackingPolicyRevision" WHERE "garageId"=a."garageId" AND "revokedAt" IS NULL
  AND "effectiveFrom"<=p_starts AND ("effectiveUntil" IS NULL OR "effectiveUntil">=p_ends)
  ORDER BY revision DESC LIMIT 1 FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied","reason":"policy_missing"}'; END IF;
 IF EXISTS(SELECT 1 FROM scc."TrackingWorkWindow" WHERE "driverAssignmentId"=p_assignment
  AND "revokedAt" IS NULL AND "startsAt"<p_ends AND "endsAt">p_starts)
  THEN RETURN '{"status":"conflict"}'; END IF;
 INSERT INTO scc."TrackingWorkWindow"(id,"policyId","garageId","driverAssignmentId","vehicleId","periodId","userId","startsAt","endsAt")
  VALUES(p_window,pol,a."garageId",p_assignment,a."vehicleId",a."periodId",a."userId",p_starts,p_ends);
 RETURN jsonb_build_object('status','ready','windowId',p_window);
EXCEPTION WHEN unique_violation OR exclusion_violation THEN RETURN '{"status":"conflict"}';
 WHEN check_violation THEN RETURN '{"status":"invalid"}';
END $body$;
ALTER FUNCTION scc.b09_schedule_phone_window(uuid,uuid,uuid,uuid,timestamptz,timestamptz) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_schedule_phone_window(uuid,uuid,uuid,uuid,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b09_schedule_phone_window(uuid,uuid,uuid,uuid,timestamptz,timestamptz) TO scc_app_login;
COMMIT;
