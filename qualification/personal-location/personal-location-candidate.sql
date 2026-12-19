-- Candidate only: personal, owner-held phone shares. Apply after the durable device and B02 owner read candidates.
BEGIN;
CREATE TABLE scc."PersonalLocationShare" (
 id uuid PRIMARY KEY,
 "vehicleId" uuid NOT NULL,
 "periodId" uuid NOT NULL,
 "garageId" uuid NOT NULL,
 "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 "deviceId" uuid NOT NULL REFERENCES scc."DurableAndroidDevice"(id) ON DELETE RESTRICT,
 "startedAt" timestamptz NOT NULL,
 "endsAt" timestamptz NOT NULL,
 "stoppedAt" timestamptz,
 FOREIGN KEY ("periodId","vehicleId","garageId") REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId") ON DELETE RESTRICT,
 CHECK ("endsAt">"startedAt" AND "endsAt"<="startedAt"+interval '8 hours'),
 CHECK ("stoppedAt" IS NULL OR "stoppedAt">="startedAt")
);
CREATE UNIQUE INDEX personal_location_one_open_vehicle ON scc."PersonalLocationShare"("vehicleId") WHERE "stoppedAt" IS NULL;
CREATE UNIQUE INDEX personal_location_one_open_device ON scc."PersonalLocationShare"("deviceId") WHERE "stoppedAt" IS NULL;
CREATE TABLE scc."PersonalLocationPoint" (
 "shareId" uuid NOT NULL REFERENCES scc."PersonalLocationShare"(id) ON DELETE RESTRICT,
 "eventId" uuid NOT NULL,
 "occurredAt" timestamptz NOT NULL,
 "receivedAt" timestamptz NOT NULL,
 "expiresAt" timestamptz NOT NULL,
 latitude numeric(9,6) NOT NULL CHECK (latitude BETWEEN -90 AND 90),
 longitude numeric(9,6) NOT NULL CHECK (longitude BETWEEN -180 AND 180),
 "accuracyMeters" numeric(10,2) NOT NULL CHECK ("accuracyMeters" BETWEEN 0 AND 10000),
 PRIMARY KEY ("shareId","eventId"),
 CHECK ("occurredAt"<="receivedAt" AND "expiresAt">"receivedAt")
);
CREATE INDEX personal_location_latest_idx ON scc."PersonalLocationPoint"("shareId","occurredAt" DESC,"receivedAt" DESC);
CREATE INDEX personal_location_expiry_idx ON scc."PersonalLocationPoint"("expiresAt");
ALTER TABLE scc."PersonalLocationShare" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."PersonalLocationPoint" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE scc."PersonalLocationShare",scc."PersonalLocationPoint" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.b09_personal_phone_location(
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
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '240 seconds' AND occurred+interval '240 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;

CREATE FUNCTION scc.b09_owner_location_with_personal(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 base jsonb; sr scc."PersonalLocationShare"%ROWTYPE; pt jsonb; t timestamptz:=clock_timestamp();
BEGIN
 base:=scc.b02_owner_vehicle_location(p_subject,p_session,p_vehicle,p_period,p_garage);
 IF base->>'status' IS DISTINCT FROM 'ready' OR base#>>'{scope,kind}' IS DISTINCT FROM 'PERSONAL' THEN RETURN base; END IF;
 SELECT x.* INTO sr FROM scc."PersonalLocationShare" x
 JOIN scc."DurableAndroidDevice" d ON d.id=x."deviceId" AND d."userId"=x."userId" AND d."revokedAt" IS NULL AND t<d."expiresAt"
 JOIN scc."GarageMembership" m ON m."garageId"=x."garageId" AND m."userId"=x."userId" AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."AppUser" u ON u.id=x."userId" AND u.status='ACTIVE'
 WHERE x."vehicleId"=p_vehicle AND x."periodId"=p_period AND x."garageId"=p_garage AND x."stoppedAt" IS NULL AND x."startedAt"<=t AND t<x."endsAt";
 IF NOT FOUND THEN
   IF EXISTS (SELECT 1 FROM scc."PersonalLocationShare" x WHERE x."vehicleId"=p_vehicle AND x."periodId"=p_period AND x."garageId"=p_garage) THEN
      RETURN jsonb_set(base,'{sharingState}','"stopped"'); END IF;
   RETURN base;
 END IF;
 SELECT jsonb_build_object(
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters") INTO pt
 FROM scc."PersonalLocationPoint" p WHERE p."shareId"=sr.id AND p."expiresAt">t AND p."receivedAt"<=t
 ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" LIMIT 1;
 RETURN base || jsonb_build_object('sharingState','sharing','latest',pt,
   'startedAt',to_char(sr."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'endsAt',to_char(sr."endsAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
END $fn$;
ALTER TABLE scc."PersonalLocationShare" OWNER TO scc_migration_login;
ALTER TABLE scc."PersonalLocationPoint" OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_personal_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_owner_location_with_personal(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_personal_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb),scc.b09_owner_location_with_personal(uuid,uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- The trusted runtime binding and privileges are separate release work.
COMMIT;
