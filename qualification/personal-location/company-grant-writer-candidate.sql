-- Unapplied M71 writer foundation. Not a migration; no route, enrollment, grant or reader is enabled.
BEGIN;
ALTER TABLE scc."PersonalLocationShare" ADD COLUMN "companyVehicleDriverGrantId" uuid REFERENCES scc.company_vehicle_driver_grant(id) ON DELETE RESTRICT,
 ADD CONSTRAINT company_grant_share_has_no_other_authority CHECK ("companyVehicleDriverGrantId" IS NULL OR num_nonnulls("companyDriverAssignmentId","companyOwnerMembershipId","guestInvitationId")=0);
CREATE FUNCTION scc.b09_company_grant_only(p_actor uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $grant$
 WITH grants AS (
  SELECT g.id FROM scc.company_vehicle_driver_grant g
  JOIN scc."FleetOrganization" f ON f.id=g.organization_id AND f."garageId"=p_garage AND f.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=g.vehicle_id AND v."garageId"=p_garage AND v.status='ACTIVE'
  JOIN scc."Garage" z ON z.id=p_garage AND z.kind='ORGANIZATION'
  JOIN scc."VehicleOwnershipPeriod" p ON p.id=g.period_id AND p."vehicleId"=v.id AND p."garageId"=p_garage AND p."endedAt" IS NULL AND p."startedAt"<=statement_timestamp()
  JOIN scc."AppUser" u ON u.id=g.recipient_id AND u.status='ACTIVE'
  WHERE g.recipient_id=p_actor AND g.vehicle_id=p_vehicle AND g.period_id=p_period
   AND g.accepted_at IS NOT NULL AND g.accepted_at<=statement_timestamp() AND g.closed_at IS NULL AND (g.ends_at IS NULL OR g.ends_at>statement_timestamp())
  LIMIT 2
 )
 SELECT g.id FROM grants g WHERE (SELECT count(*) FROM grants)=1 AND NOT EXISTS (
   SELECT 1 FROM scc.b09_vehicle_drive_admission(p_actor,p_vehicle,p_garage) x
   WHERE x.period_id=p_period AND x.scope_kind='COMPANY' AND x.access_basis IN ('ASSIGNED_DRIVER','COMPANY_OWNER')
 );
$grant$;
CREATE FUNCTION scc.b09_company_grant_phone_location(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_garage uuid,p_grant uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz(3); d scc."DurableAndroidDevice"%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); expiry timestamptz; scope_expiry timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest') OR p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_garage IS NULL OR p_grant IS NULL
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
 IF FOUND AND (s."deviceId"<>p_device OR s."vehicleId"<>p_vehicle OR s."periodId"<>p_period OR s."garageId"<>p_garage OR s."userId"<>d."userId" OR s."companyVehicleDriverGrantId" IS DISTINCT FROM p_grant) THEN
   RETURN '{"status":"denied"}';
 END IF;
 IF p_action='stop' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   IF s.id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=s.id AND "stoppedAt" IS NULL;
   RETURN '{"status":"ready","sharingState":"stopped"}';
 END IF;
 -- M55 revocation and M70 approval use the same organization-first order.
 PERFORM 1 FROM scc."FleetOrganization" f WHERE f."garageId"=p_garage AND f.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT g.ends_at INTO scope_expiry
 FROM scc.company_vehicle_driver_grant g
 JOIN scc."FleetOrganization" f ON f.id=g.organization_id AND f."garageId"=p_garage AND f.status='ACTIVE'
 JOIN scc."AppUser" u ON u.id=g.recipient_id AND u.status='ACTIVE'
 JOIN scc."Garage" z ON z.id=f."garageId" AND z.kind='ORGANIZATION'
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=z.id AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" p ON p.id=p_period AND p."vehicleId"=v.id AND p."garageId"=z.id
  AND p."endedAt" IS NULL AND p."startedAt"<=t
 WHERE g.id=p_grant AND g.recipient_id=d."userId" AND g.vehicle_id=p_vehicle AND g.period_id=p_period
   AND g.accepted_at IS NOT NULL AND g.accepted_at<=coalesce(s."startedAt",t)
   AND g.closed_at IS NULL AND (g.ends_at IS NULL OR t<g.ends_at)
 FOR SHARE OF g,f,u,z,v,p;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF scc.b09_company_grant_only(d."userId",p_vehicle,p_period,p_garage) IS DISTINCT FROM p_grant THEN RETURN '{"status":"denied"}'; END IF;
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
      INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","companyVehicleDriverGrantId")
      VALUES(p_share,p_vehicle,p_period,p_garage,d."userId",p_device,t,expiry,p_grant) ON CONFLICT DO NOTHING;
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
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '45 seconds' AND occurred+interval '45 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;
REVOKE ALL ON FUNCTION scc.b09_company_grant_only(uuid,uuid,uuid,uuid),
 scc.b09_company_grant_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;