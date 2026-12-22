-- M75: align native guest audience disclosure with M74; no changes to credentials, scope, consent, GPS cadence, or retention.
BEGIN;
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
 -- An unnamed owner is still the same authenticated recipient. Preserve the exact audience UUID and all admission/consent checks.
 IF owner_label IS NULL OR owner_label ~ '[[:cntrl:]]' OR owner_label ~ '^\?+$' THEN
  owner_label:='เจ้าของรถ · บัญชีลงท้าย '||right(audience::text,8);
 END IF;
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
REVOKE ALL ON FUNCTION scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
