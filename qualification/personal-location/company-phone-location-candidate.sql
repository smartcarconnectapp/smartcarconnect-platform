-- Isolated qualification candidate; do not apply to DEV or grant runtime execution.
BEGIN;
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
COMMIT;