BEGIN;

SET LOCAL lock_timeout = '5s';

-- Allow one-minute clients while preserving replay, scope and share expiry checks.

CREATE OR REPLACE FUNCTION scc.b09_personal_phone_location(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_garage uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz(3); d scc."DurableAndroidDevice"%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); expiry timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest') OR p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_garage IS NULL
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
 IF FOUND AND (s."deviceId"<>p_device OR s."vehicleId"<>p_vehicle OR s."periodId"<>p_period OR s."garageId"<>p_garage OR s."userId"<>d."userId") THEN
   RETURN '{"status":"denied"}';
 END IF;
 IF p_action='stop' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   IF s.id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=s.id AND "stoppedAt" IS NULL;
   RETURN '{"status":"ready","sharingState":"stopped"}';
 END IF;
 -- Personal ownership is derived from the canonical current period; guest sharing is not inferred.
 PERFORM 1 FROM scc."VehicleOwnershipPeriod" o
 JOIN scc."Vehicle" v ON v.id=o."vehicleId" AND v."garageId"=o."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=o."garageId" AND g.kind='PERSONAL'
 JOIN scc."GarageMembership" m ON m."garageId"=g.id AND m."userId"=d."userId" AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."AppUser" u ON u.id=m."userId" AND u.status='ACTIVE'
 WHERE o.id=p_period AND o."vehicleId"=p_vehicle AND o."garageId"=p_garage AND o."endedAt" IS NULL AND o."startedAt"<=t
 FOR SHARE OF o,v,g,m,u;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='start' THEN
   IF p_payload<> '{"consent":true,"permission":true}'::jsonb THEN RETURN '{"status":"denied"}'; END IF;
   IF s.id IS NOT NULL THEN
      IF s."stoppedAt" IS NOT NULL OR s."endsAt"<=t THEN RETURN '{"status":"denied"}'; END IF;
      expiry:=s."endsAt";
   ELSE
      UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE "stoppedAt" IS NULL AND "endsAt"<=t
       AND ("vehicleId"=p_vehicle OR "deviceId"=p_device);
      expiry:=least(d."expiresAt",t+interval '8 hours');
      INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt")
      VALUES(p_share,p_vehicle,p_period,p_garage,d."userId",p_device,t,expiry) ON CONFLICT DO NOTHING;
      IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
   END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing','endsAt',to_char(expiry AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF s.id IS NULL OR s."stoppedAt" IS NOT NULL OR t>=s."endsAt" THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='permit' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing',
     'endsAt',to_char(least(s."endsAt",d."expiresAt") AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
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

CREATE OR REPLACE FUNCTION scc.b09_company_phone_location_with_authority(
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
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '45 seconds' AND occurred+interval '45 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;

CREATE OR REPLACE FUNCTION scc.b09_personal_guest_phone_location(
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
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '45 seconds' AND occurred+interval '45 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;

-- Alert metadata survives point retention; deleting its share still deletes the notice.

ALTER TABLE scc.stationary_notice

  DROP CONSTRAINT stationary_notice_share_id_anchor_event_id_fkey,

  ADD CONSTRAINT stationary_notice_share_id_fkey FOREIGN KEY(share_id)

    REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE;

CREATE OR REPLACE FUNCTION scc.b09_expire_personal_location_points()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $retention$
DECLARE affected integer;
BEGIN
 WITH due AS (
   SELECT "shareId","eventId" FROM scc."PersonalLocationPoint"
   WHERE "receivedAt" <= statement_timestamp() - interval '168 hours'
   ORDER BY "receivedAt","shareId","eventId" LIMIT 1000 FOR UPDATE SKIP LOCKED
 )
 DELETE FROM scc."PersonalLocationPoint" p USING due
 WHERE p."shareId"=due."shareId" AND p."eventId"=due."eventId";
 GET DIAGNOSTICS affected=ROW_COUNT;
 RETURN affected;
END $retention$;

CREATE OR REPLACE FUNCTION scc.owner_position_history(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $history$
WITH instant AS (SELECT statement_timestamp() AS t),
owner_scope AS MATERIALIZED (
 SELECT v.id vehicle_id,g.id garage_id,o.id period_id,u.id owner_id
 FROM scc."AppUser" u
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=v."garageId"
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
 CROSS JOIN instant n
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
 AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 AND o."endedAt" IS NULL AND o."startedAt"<=n.t
 AND ((p_kind='PERSONAL' AND g.kind='PERSONAL' AND g.id=p_scope AND EXISTS(
   SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id
     AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL))
  OR (p_kind='COMPANY' AND g.kind='ORGANIZATION' AND EXISTS(
   SELECT 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId"
   WHERE f.id=p_scope AND f."garageId"=g.id AND f.status='ACTIVE' AND m."userId"=u.id
     AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL)))
),
authorized_shares AS MATERIALIZED (
 SELECT h.id,h."startedAt",least(h."endsAt",h."stoppedAt",i.ends_at,a."endsAt",d."expiresAt",n.t) AS end_at
 FROM owner_scope s
 JOIN scc."PersonalLocationShare" h ON h."vehicleId"=s.vehicle_id AND h."periodId"=s.period_id AND h."garageId"=s.garage_id
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL AND d."enrolledAt"<=h."startedAt"
 JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
 LEFT JOIN scc.b09_personal_drive_invitation i ON i.id=h."guestInvitationId" AND i.owner_id=s.owner_id
  AND i.invitee_id=h."userId" AND i.vehicle_id=s.vehicle_id AND i.period_id=s.period_id AND i.garage_id=s.garage_id
  AND i.revoked_at IS NULL AND i.accepted_at<=h."startedAt" AND i.starts_at<=h."startedAt"
  AND (i.ends_at IS NULL OR h."startedAt"<i.ends_at)
 LEFT JOIN scc."FleetDriverAssignment" a ON a.id=h."companyDriverAssignmentId" AND a."userId"=h."userId"
  AND a."vehicleId"=s.vehicle_id AND a."periodId"=s.period_id AND a."garageId"=s.garage_id
  AND a."ownedPeriodGarageId"=s.garage_id AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
  AND a."startsAt"<=h."startedAt" AND (a."endsAt" IS NULL OR h."startedAt"<a."endsAt")
 LEFT JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=s.garage_id AND m."userId"=h."userId"
  AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=h."startedAt"
 LEFT JOIN scc."FleetMembership" om ON om.id=h."companyOwnerMembershipId" AND om."garageId"=s.garage_id AND om."userId"=h."userId"
  AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL AND om."joinedAt"<=h."startedAt"
 CROSS JOIN instant n
 WHERE h."startedAt"<=n.t AND least(h."endsAt",h."stoppedAt")>n.t-interval '24 hours'
 AND ((p_kind='PERSONAL' AND h."companyDriverAssignmentId" IS NULL AND h."companyOwnerMembershipId" IS NULL
   AND ((h."userId"=s.owner_id AND h."guestInvitationId" IS NULL) OR i.id IS NOT NULL))
  OR (p_kind='COMPANY' AND h."guestInvitationId" IS NULL AND num_nonnulls(m.id,om.id)=1))
),
limited AS MATERIALIZED (
 SELECT p.* FROM authorized_shares s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id CROSS JOIN instant n
 WHERE p."expiresAt">n.t AND p."occurredAt">=n.t-interval '24 hours'
 AND p."occurredAt">=s."startedAt" AND p."occurredAt"<=s.end_at
 AND p."occurredAt"<=p."receivedAt" AND p."receivedAt"<=n.t
 ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" DESC LIMIT 1500
),
ordered AS (
 SELECT p.*,lag(p."shareId") OVER w AS prior_share,lag(p."occurredAt") OVER w AS prior_time
 FROM limited p WINDOW w AS (ORDER BY p."occurredAt",p."receivedAt",p."eventId")
)
SELECT CASE WHEN (SELECT count(*) FROM owner_scope)<>1 THEN '{"status":"denied"}'::jsonb ELSE
 jsonb_build_object('status','ready','scope',jsonb_build_object('kind',p_kind,'vehicleId',p_vehicle,'periodId',p_period,'scopeId',p_scope),
 'points',coalesce((SELECT jsonb_agg(jsonb_build_object(
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters",
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'segmentStart',p."shareId" IS DISTINCT FROM p.prior_share OR p."occurredAt"-p.prior_time>interval '7 minutes')
   ORDER BY p."occurredAt",p."receivedAt",p."eventId") FROM ordered p),'[]'::jsonb)) END;
$history$;

CREATE OR REPLACE FUNCTION scc.stationary_scan_signal_gaps() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $scan$
DECLARE n integer; t timestamptz:=statement_timestamp();
BEGIN
 WITH active AS MATERIALIZED (
  SELECT h.id,h."startedAt" FROM scc."PersonalLocationShare" h
  JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL AND t<d."expiresAt"
  JOIN scc."AppUser" u ON u.id=h."userId" AND u.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=h."vehicleId" AND v.status='ACTIVE' AND v."garageId"=h."garageId"
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=h."periodId" AND o."vehicleId"=v.id AND o."garageId"=v."garageId" AND o."endedAt" IS NULL
  JOIN scc."Garage" g ON g.id=h."garageId"
  WHERE h."stoppedAt" IS NULL AND h."startedAt"<=t-interval '20 minutes' AND t<h."endsAt"
  AND ((g.kind='PERSONAL' AND
    ((h."guestInvitationId" IS NULL AND EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
     OR (h."guestInvitationId" IS NOT NULL AND EXISTS(SELECT FROM scc.b09_personal_drive_invitation i
      JOIN scc."GarageMembership" m ON m."garageId"=i.garage_id AND m."userId"=i.owner_id
       AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
      WHERE i.id=h."guestInvitationId" AND i.owner_id=h."guestAudienceOwnerId" AND i.invitee_id=u.id
       AND i.vehicle_id=v.id AND i.period_id=o.id AND i.garage_id=g.id AND i.revoked_at IS NULL
       AND i.accepted_at<=t AND i.starts_at<=t AND (i.ends_at IS NULL OR i.ends_at>t)))))
   OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetOrganization" f WHERE f."garageId"=g.id AND f.status='ACTIVE')
    AND ((h."companyOwnerMembershipId" IS NOT NULL AND EXISTS(SELECT FROM scc."FleetMembership" om
     WHERE om.id=h."companyOwnerMembershipId" AND om."garageId"=g.id AND om."userId"=u.id
       AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL))
    OR (h."companyDriverAssignmentId" IS NOT NULL AND EXISTS(SELECT FROM scc."FleetDriverAssignment" a
     JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=g.id AND m."userId"=u.id
       AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
     WHERE a.id=h."companyDriverAssignmentId" AND a."userId"=u.id AND a."vehicleId"=v.id AND a."periodId"=o.id
       AND a."ownedPeriodGarageId"=g.id AND a."garageId"=g.id AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
       AND a."startsAt"<=t AND (a."endsAt" IS NULL OR a."endsAt">t))))))
  -- Stop/expiry are checked on the authoritative share, not inferred from the last marker.
  FOR SHARE OF h SKIP LOCKED
 ), silent AS MATERIALIZED (
  SELECT a.id,greatest(a."startedAt",(SELECT max("receivedAt") FROM scc."PersonalLocationPoint" p WHERE p."shareId"=a.id)) AS last_signal
  FROM active a
 )
 INSERT INTO scc.location_gap_notice(share_id,silence_from,observed_at,observed_minutes)
 SELECT s.id,s.last_signal,t,least(480,floor(extract(epoch FROM t-s.last_signal)/60)::integer)
 FROM silent s WHERE s.last_signal<=t-interval '20 minutes'
 ON CONFLICT(share_id,silence_from) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;
 DELETE FROM scc.location_gap_notice g WHERE g.id IN (
  SELECT id FROM scc.location_gap_notice WHERE observed_at<t-interval '720 hours' ORDER BY observed_at LIMIT 1000
 );
 -- Alerts retain their own 30-day window, independent of GPS points.
 DELETE FROM scc.stationary_notice g WHERE g.id IN (
  SELECT id FROM scc.stationary_notice WHERE observed_at<t-interval '720 hours' ORDER BY observed_at LIMIT 1000
 );
 RETURN n;
END $scan$;

CREATE OR REPLACE FUNCTION scc.owner_stationary_alerts(p_subject uuid,p_session uuid,p_kind text,p_vehicle uuid,p_period uuid,p_scope uuid,p_action text,p_threshold integer,p_enabled boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $owner$
DECLARE u uuid; opt scc.stationary_pref%ROWTYPE; events jsonb;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='inbox' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'label',q.label,'kind',q.kind,'observedMinutes',q.observed_minutes,'observedAt',to_char(q.observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY q.observed_at DESC),'[]'::jsonb) INTO events
  FROM (
   SELECT n.id,n.kind,n.observed_at,n.observed_minutes,
    left(coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถของคุณ'),100) label
   FROM (
    SELECT id,share_id,observed_at,observed_minutes,'stationary'::text kind FROM scc.stationary_notice
    UNION ALL
    SELECT id,share_id,observed_at,observed_minutes,'signal_lost'::text kind FROM scc.location_gap_notice
   ) n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
   JOIN scc."Vehicle" v ON v.id=h."vehicleId"
   JOIN scc."Garage" g ON g.id=h."garageId"
   LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND f.status='ACTIVE'
   JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
   WHERE n.observed_at>=statement_timestamp()-interval '720 hours'
    AND ((g.kind='PERSONAL' AND (h."guestInvitationId" IS NULL OR h."guestAudienceOwnerId"=u) AND scc.stationary_owner_scope(u,h."vehicleId",h."periodId",g.id,'PERSONAL'))
     OR (g.kind='ORGANIZATION' AND scc.stationary_owner_scope(u,h."vehicleId",h."periodId",f.id,'COMPANY')))
   ORDER BY n.observed_at DESC,n.id LIMIT 20
  ) q;
  RETURN jsonb_build_object('status','ready','events',events);
 END IF;
 IF p_action IS NULL OR p_action NOT IN ('get','set') THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='set' THEN
  IF p_threshold IS NULL OR p_threshold NOT BETWEEN 5 AND 120 OR p_enabled IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-stationary:'||p_period::text,0));
  IF NOT scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind) THEN RETURN '{"status":"denied"}'; END IF;
  INSERT INTO scc.stationary_pref AS old(period_id,threshold_minutes,enabled,changed_at) VALUES(p_period,p_threshold,p_enabled,clock_timestamp())
   ON CONFLICT(period_id) DO UPDATE SET threshold_minutes=excluded.threshold_minutes,enabled=excluded.enabled,changed_at=excluded.changed_at
   WHERE (old.threshold_minutes,old.enabled) IS DISTINCT FROM (excluded.threshold_minutes,excluded.enabled);
 END IF;
 SELECT * INTO opt FROM scc.stationary_pref WHERE period_id=p_period;
 RETURN jsonb_build_object('status','ready','thresholdMinutes',coalesce(opt.threshold_minutes,20),'enabled',coalesce(opt.enabled,true));
END $owner$;

COMMIT;
