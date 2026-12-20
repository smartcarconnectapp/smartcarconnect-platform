-- Unapplied qualification only. Depends on M44 + personal-drive-invitation schema.
BEGIN;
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
COMMIT;