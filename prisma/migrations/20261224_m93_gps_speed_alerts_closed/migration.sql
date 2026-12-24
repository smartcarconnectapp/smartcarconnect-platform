BEGIN;
SET LOCAL lock_timeout='5s';
-- Optional owner policy, isolated from coordinate ingestion and existing alerts.
CREATE TABLE scc.gps_speed_pref (
 period_id uuid PRIMARY KEY REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 limit_kmh smallint NOT NULL CHECK(limit_kmh BETWEEN 20 AND 200),
 enabled boolean NOT NULL DEFAULT false, changed_at timestamptz NOT NULL
);
CREATE TABLE scc.gps_speed_episode (
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 last_event uuid NOT NULL, last_at timestamptz NOT NULL, policy_at timestamptz NOT NULL,
 over_since timestamptz, over_legs integer NOT NULL DEFAULT 0, peak_kmh integer NOT NULL DEFAULT 0,
 alerted boolean NOT NULL DEFAULT false, below_since timestamptz
);
CREATE TABLE scc.gps_speed_notice (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),share_id uuid NOT NULL REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 first_over_at timestamptz NOT NULL,observed_at timestamptz NOT NULL,
 observed_seconds integer NOT NULL CHECK(observed_seconds BETWEEN 30 AND 28800),
 limit_kmh integer NOT NULL CHECK(limit_kmh BETWEEN 20 AND 200),peak_kmh integer NOT NULL CHECK(peak_kmh BETWEEN 21 AND 360),
 UNIQUE(share_id,first_over_at)
);
CREATE INDEX gps_speed_notice_time ON scc.gps_speed_notice(observed_at DESC);
CREATE TABLE scc.gps_speed_notice_ack(
 user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 notice_id uuid NOT NULL REFERENCES scc.gps_speed_notice(id) ON DELETE CASCADE,
 acknowledged_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY(user_id,notice_id)
);
ALTER TABLE scc.gps_speed_pref OWNER TO scc_migration_login;
ALTER TABLE scc.gps_speed_episode OWNER TO scc_migration_login;
ALTER TABLE scc.gps_speed_notice OWNER TO scc_migration_login;
ALTER TABLE scc.gps_speed_notice_ack OWNER TO scc_migration_login;
ALTER TABLE scc.gps_speed_pref ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_episode ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_notice ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_notice_ack ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_pref FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_episode FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_notice FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_notice_ack FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_speed_pref_private ON scc.gps_speed_pref FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_speed_episode_private ON scc.gps_speed_episode FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_speed_notice_private ON scc.gps_speed_notice FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_speed_ack_private ON scc.gps_speed_notice_ack FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_speed_pref,scc.gps_speed_episode,scc.gps_speed_notice,scc.gps_speed_notice_ack FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Accepted points are canonical. Never fabricate a zero speed from missing/uncertain data.
-- Return conservative lower and estimated upper/centre for qualifying consecutive legs.
CREATE FUNCTION scc.gps_speed_leg_v1(a_lat double precision,a_lon double precision,a_acc double precision,
 b_lat double precision,b_lon double precision,b_acc double precision,dt double precision,
 measured double precision,measurement_acc double precision) RETURNS jsonb
 LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $leg$
DECLARE d double precision; low double precision; high double precision; estimate double precision; err double precision;
BEGIN
 IF dt IS NULL OR dt NOT BETWEEN 5 AND 60 OR a_acc IS NULL OR b_acc IS NULL OR a_acc NOT BETWEEN 1 AND 30 OR b_acc NOT BETWEEN 1 AND 30 THEN RETURN NULL; END IF;
 d:=12742000*asin(sqrt(greatest(0.0,least(1.0,
  power(sin(radians(b_lat-a_lat)/2),2)+cos(radians(a_lat))*cos(radians(b_lat))*power(sin(radians(b_lon-a_lon)/2),2)))));
 err:=a_acc+b_acc; estimate:=d/dt*3.6;low:=greatest(0.0,d-err)/dt*3.6;high:=(d+err)/dt*3.6;
 -- A plausible instrument speed and accuracy can strengthen a positional estimate,
 -- but do not accept grossly inconsistent readings or a one-point jump.
 IF measured BETWEEN 0 AND 100 AND measurement_acc>0 AND measurement_acc<=2 AND
  abs(measured*3.6-estimate)<=greatest(18.0,err/dt*3.6+2*measurement_acc*3.6) THEN
  estimate:=measured*3.6;low:=greatest(0.0,measured-2*measurement_acc)*3.6;high:=(measured+2*measurement_acc)*3.6;
 END IF;
 IF estimate>360 OR low>360 THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('low',low,'high',high,'estimate',estimate);
END $leg$;
ALTER FUNCTION scc.gps_speed_leg_v1(double precision,double precision,double precision,double precision,double precision,double precision,double precision,double precision,double precision) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_leg_v1(double precision,double precision,double precision,double precision,double precision,double precision,double precision,double precision,double precision) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Same protected edge admission and replay contract. GPS insert errors are never hidden;
-- a speed-only processing error does not roll back an otherwise successful coordinate delivery.
CREATE FUNCTION scc.gps_speed_batch_v1(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE payload jsonb; item jsonb; result jsonb; opt scc.gps_speed_pref%ROWTYPE;
 e scc.gps_speed_episode%ROWTYPE; a scc."PersonalLocationPoint"%ROWTYPE; b scc."PersonalLocationPoint"%ROWTYPE;
 leg jsonb; dt double precision; native double precision; native_acc double precision; t timestamptz:=clock_timestamp();
BEGIN
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'events') IS DISTINCT FROM 'array' OR
  (SELECT count(*) FROM jsonb_object_keys(p_payload))<>1 THEN RETURN '{"status":"invalid"}'; END IF;
 IF jsonb_array_length(p_payload->'events') NOT BETWEEN 1 AND 16 OR EXISTS(SELECT FROM jsonb_array_elements(p_payload->'events') q WHERE jsonb_typeof(q) IS DISTINCT FROM 'object') THEN RETURN '{"status":"invalid"}'; END IF;
 -- Only recognized optional speed fields are stripped; v1 still validates the entire coordinate contract.
 SELECT jsonb_build_object('events',jsonb_agg(x-'speedMps'-'speedAccuracyMps' ORDER BY ord)) INTO payload
 FROM jsonb_array_elements(p_payload->'events') WITH ORDINALITY q(x,ord);
 result:=scc.gps_edge_batch_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,payload);
 IF result->>'status' IS DISTINCT FROM 'ready' OR coalesce((result->>'accepted')::integer,0)=0 THEN RETURN result; END IF;
 BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-speed:'||p_period::text,0));
  SELECT * INTO opt FROM scc.gps_speed_pref WHERE period_id=p_period;
  IF NOT FOUND OR NOT opt.enabled THEN RETURN result; END IF;
  IF NOT EXISTS(SELECT FROM scc.gps_edge_share_consent WHERE share_id=p_share) THEN RETURN result; END IF;
  SELECT * INTO e FROM scc.gps_speed_episode WHERE share_id=p_share FOR UPDATE;
  FOR item IN SELECT value FROM jsonb_array_elements(p_payload->'events') LOOP
   SELECT * INTO b FROM scc."PersonalLocationPoint" WHERE "shareId"=p_share AND "eventId"=(item->>'eventId')::uuid;
   IF NOT FOUND OR b."occurredAt"<opt.changed_at OR (e.last_at IS NOT NULL AND b."occurredAt"<=e.last_at) THEN CONTINUE; END IF;
   leg:=NULL;
   IF e.last_event IS NOT NULL AND e.policy_at=opt.changed_at THEN
    SELECT * INTO a FROM scc."PersonalLocationPoint" WHERE "shareId"=p_share AND "eventId"=e.last_event;
    IF FOUND AND b."receivedAt"-b."occurredAt" BETWEEN interval '0 seconds' AND interval '90 seconds'
       AND a."receivedAt"-a."occurredAt" BETWEEN interval '0 seconds' AND interval '90 seconds' THEN
     dt:=extract(epoch FROM b."occurredAt"-a."occurredAt");
     native:=NULL; native_acc:=NULL;
     IF jsonb_typeof(item->'speedMps')='number' AND jsonb_typeof(item->'speedAccuracyMps')='number' THEN
      native:=(item->>'speedMps')::double precision; native_acc:=(item->>'speedAccuracyMps')::double precision;
     END IF;
     leg:=scc.gps_speed_leg_v1(a.latitude,a.longitude,a."accuracyMeters",b.latitude,b.longitude,b."accuracyMeters",dt,native,native_acc);
    END IF;
   ELSE
    e.over_since:=NULL;e.over_legs:=0;e.peak_kmh:=0;e.alerted:=false;e.below_since:=NULL;
   END IF;
   IF leg IS NULL THEN
    -- Unknown breaks confirmation. Do not re-arm an already alerted episode until verified slow.
    e.over_since:=NULL;e.over_legs:=0;e.peak_kmh:=0;e.below_since:=NULL;
   ELSIF (leg->>'low')::double precision>opt.limit_kmh THEN
    e.below_since:=NULL;
    IF NOT coalesce(e.alerted,false) THEN
     e.over_since:=coalesce(e.over_since,a."occurredAt");e.over_legs:=coalesce(e.over_legs,0)+1;
     e.peak_kmh:=greatest(coalesce(e.peak_kmh,0),round((leg->>'estimate')::numeric)::int);
     IF e.over_legs>=3 AND b."occurredAt"-e.over_since>=interval '30 seconds' THEN
      INSERT INTO scc.gps_speed_notice(share_id,first_over_at,observed_at,observed_seconds,limit_kmh,peak_kmh)
      VALUES(p_share,e.over_since,b."occurredAt",least(28800,floor(extract(epoch FROM b."occurredAt"-e.over_since))::int),opt.limit_kmh,e.peak_kmh)
      ON CONFLICT(share_id,first_over_at) DO NOTHING;
      e.alerted:=true;
     END IF;
    END IF;
   ELSE
    e.over_since:=NULL;e.over_legs:=0;e.peak_kmh:=0;
    IF (leg->>'high')::double precision<=opt.limit_kmh-5 THEN
     e.below_since:=coalesce(e.below_since,a."occurredAt");
     IF b."occurredAt"-e.below_since>=interval '30 seconds' THEN e.alerted:=false;END IF;
    ELSE e.below_since:=NULL;END IF;
   END IF;
   e.last_event:=b."eventId";e.last_at:=b."occurredAt";e.policy_at:=opt.changed_at;
   INSERT INTO scc.gps_speed_episode(share_id,last_event,last_at,policy_at,over_since,over_legs,peak_kmh,alerted,below_since)
   VALUES(p_share,e.last_event,e.last_at,e.policy_at,e.over_since,coalesce(e.over_legs,0),coalesce(e.peak_kmh,0),coalesce(e.alerted,false),e.below_since)
   ON CONFLICT(share_id) DO UPDATE SET last_event=excluded.last_event,last_at=excluded.last_at,policy_at=excluded.policy_at,
   over_since=excluded.over_since,over_legs=excluded.over_legs,peak_kmh=excluded.peak_kmh,alerted=excluded.alerted,below_since=excluded.below_since;
  END LOOP;
  -- Limit cleanup work; incidents are summaries, not raw point retention.
  DELETE FROM scc.gps_speed_notice WHERE id IN (SELECT id FROM scc.gps_speed_notice WHERE observed_at<t-interval '720 hours' ORDER BY observed_at LIMIT 100);
  IF EXISTS(SELECT FROM scc.gps_speed_notice WHERE share_id=p_share AND observed_at>=clock_timestamp()-interval '3 minutes') THEN result:=result||'{"speedPushPending":true}'::jsonb;END IF;
  DELETE FROM scc.gps_speed_episode WHERE share_id IN (SELECT share_id FROM scc.gps_speed_episode WHERE last_at<t-interval '168 hours' ORDER BY last_at LIMIT 100);
 EXCEPTION WHEN OTHERS THEN RAISE LOG 'Speed alert processing unavailable';END;
 RETURN result;
END $batch$;
ALTER FUNCTION scc.gps_speed_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Advertise measured-speed upload only on an authorized opted-in active edge share.
CREATE FUNCTION scc.gps_speed_permit_v1(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $permit$
DECLARE result jsonb;
BEGIN
 CASE p_kind
 WHEN 'personal' THEN result:=scc.b09_personal_phone_location(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'personal-guest' THEN result:=scc.b09_personal_guest_phone_location(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'company' THEN result:=scc.b09_company_phone_location_for_vehicle(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'company-grant' THEN result:=scc.b09_company_phone_location_grant_compatible(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 ELSE RETURN '{"status":"denied"}';
 END CASE;
 IF result->>'status'='ready' AND result->>'sharingState'='sharing' AND EXISTS(SELECT FROM scc.gps_edge_share_consent WHERE share_id=p_share)
 AND EXISTS(SELECT FROM scc.gps_speed_pref WHERE period_id=p_period AND enabled)
 THEN RETURN result||'{"edgeSpeedVersion":1}'::jsonb;END IF;
 RETURN result;
END $permit$;
ALTER FUNCTION scc.gps_speed_permit_v1(text,uuid,text,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_permit_v1(text,uuid,text,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Owner visibility follows the existing vehicle owner scope and the original guest audience.
CREATE FUNCTION scc.gps_speed_owner_v1(p_subject uuid,p_session uuid,p_kind text,p_vehicle uuid,p_period uuid,p_scope uuid,
 p_action text,p_limit integer,p_enabled boolean,p_notice uuid) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $owner$
DECLARE u uuid; pref scc.gps_speed_pref%ROWTYPE; payload jsonb; ack_at timestamptz;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action IN ('inbox','ack') THEN
  WITH authorized AS (
   SELECT n.*,left(coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถของคุณ'),100) label
   FROM scc.gps_speed_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
   JOIN scc."Vehicle" v ON v.id=h."vehicleId" JOIN scc."Garage" g ON g.id=h."garageId"
   JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
   JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
   LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND f.status='ACTIVE'
   WHERE n.observed_at>=statement_timestamp()-interval '720 hours' AND (p_notice IS NULL OR n.id=p_notice)
    AND ((g.kind='PERSONAL' AND scc.stationary_owner_scope(u,h."vehicleId",h."periodId",g.id,'PERSONAL')
     AND ((h."guestInvitationId" IS NULL AND h."userId"=u) OR (h."guestAudienceOwnerId"=u AND EXISTS(
      SELECT FROM scc.b09_personal_drive_invitation i WHERE i.id=h."guestInvitationId" AND i.owner_id=u AND i.invitee_id=h."userId" AND i.revoked_at IS NULL))))
     OR (g.kind='ORGANIZATION' AND scc.stationary_owner_scope(u,h."vehicleId",h."periodId",f.id,'COMPANY')))
   ORDER BY n.observed_at DESC,n.id LIMIT 20
  ) SELECT coalesce(jsonb_agg(jsonb_build_object('id',n.id,'kind','overspeed','label',n.label,'limitKmh',n.limit_kmh,
    'peakKmh',n.peak_kmh,'observedSeconds',n.observed_seconds,
    'observedAt',to_char(n.observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'acknowledgedAt',to_char(a.acknowledged_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY n.observed_at DESC),'[]'::jsonb)
   INTO payload FROM authorized n LEFT JOIN scc.gps_speed_notice_ack a ON a.notice_id=n.id AND a.user_id=u;
  IF p_action='inbox' THEN RETURN jsonb_build_object('status','ready','events',payload);END IF;
  IF p_notice IS NULL OR jsonb_array_length(payload)<>1 THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.gps_speed_notice_ack(user_id,notice_id) VALUES(u,p_notice) ON CONFLICT DO NOTHING;
  SELECT acknowledged_at INTO ack_at FROM scc.gps_speed_notice_ack WHERE user_id=u AND notice_id=p_notice;
  RETURN jsonb_build_object('status','ready','noticeId',p_notice,'noticeKind','overspeed','acknowledgedAt',to_char(ack_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF p_action IS NULL OR p_action NOT IN ('get','set') THEN RETURN '{"status":"invalid"}';END IF;
 IF NOT coalesce(scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action='set' THEN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 20 AND 200 OR p_enabled IS NULL THEN RETURN '{"status":"invalid"}';END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-speed:'||p_period::text,0));
  IF NOT coalesce(scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind),false) THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.gps_speed_pref AS old(period_id,limit_kmh,enabled,changed_at)
   VALUES(p_period,p_limit,p_enabled,clock_timestamp()) ON CONFLICT(period_id) DO UPDATE SET limit_kmh=excluded.limit_kmh,enabled=excluded.enabled,changed_at=excluded.changed_at
   WHERE (old.limit_kmh,old.enabled) IS DISTINCT FROM (excluded.limit_kmh,excluded.enabled);
 END IF;
 SELECT * INTO pref FROM scc.gps_speed_pref WHERE period_id=p_period;
 RETURN jsonb_build_object('status','ready','limitKmh',coalesce(pref.limit_kmh,100),'enabled',coalesce(pref.enabled,false));
END $owner$;
ALTER FUNCTION scc.gps_speed_owner_v1(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_owner_v1(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Optional account/device push subscription, separate from route and renewal scopes.
CREATE TABLE scc.gps_speed_push_sub(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 endpoint text NOT NULL UNIQUE CHECK(length(endpoint)<=2048),vapid_key text NOT NULL CHECK(length(vapid_key)=87),
 revoked_at timestamptz,created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE scc.gps_speed_push_delivery(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),notice_id uuid NOT NULL REFERENCES scc.gps_speed_notice(id) ON DELETE CASCADE,
 subscription_id uuid NOT NULL REFERENCES scc.gps_speed_push_sub(id) ON DELETE CASCADE,
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','claimed','accepted','retry','expired','rejected')),
 attempts smallint NOT NULL DEFAULT 0,claim_until timestamptz,
 UNIQUE(notice_id,subscription_id)
);
CREATE INDEX gps_speed_notice_share_idx ON scc.gps_speed_notice(share_id,observed_at DESC);
ALTER TABLE scc.gps_speed_push_sub OWNER TO scc_migration_login;
ALTER TABLE scc.gps_speed_push_delivery OWNER TO scc_migration_login;
ALTER TABLE scc.gps_speed_push_sub ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_push_delivery ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_push_sub FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_speed_push_delivery FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_speed_sub_private ON scc.gps_speed_push_sub FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_speed_delivery_private ON scc.gps_speed_push_delivery FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_speed_push_sub,scc.gps_speed_push_delivery FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_speed_notice_owner_v1(p_user uuid,p_notice uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $scope$
 SELECT EXISTS(
 SELECT FROM scc.gps_speed_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 JOIN scc.gps_speed_pref pref ON pref.period_id=h."periodId" AND pref.enabled AND pref.changed_at<=n.observed_at
 JOIN scc."Garage" g ON g.id=h."garageId"
 JOIN scc."AppUser" u ON u.id=p_user AND u.status='ACTIVE'
 JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND f.status='ACTIVE'
 WHERE n.id=p_notice AND n.observed_at>=statement_timestamp()-interval '3 minutes'
 AND ((g.kind='PERSONAL' AND scc.stationary_owner_scope(u.id,h."vehicleId",h."periodId",g.id,'PERSONAL')
   AND ((h."guestInvitationId" IS NULL AND h."userId"=u.id) OR (h."guestAudienceOwnerId"=u.id AND EXISTS(
    SELECT FROM scc.b09_personal_drive_invitation i WHERE i.id=h."guestInvitationId" AND i.owner_id=u.id AND i.invitee_id=h."userId" AND i.revoked_at IS NULL))))
 OR (g.kind='ORGANIZATION' AND scc.stationary_owner_scope(u.id,h."vehicleId",h."periodId",f.id,'COMPANY'))));
$scope$;
ALTER FUNCTION scc.gps_speed_notice_owner_v1(uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_notice_owner_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_speed_push_owner_v1(p_subject uuid,p_session uuid,p_action text,p_endpoint text,p_key text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $push$
DECLARE u uuid;sub scc.gps_speed_push_sub%ROWTYPE;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','register','revoke') OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$'
 OR (p_action<>'status' AND p_endpoint IS NULL) OR (p_endpoint IS NOT NULL AND (length(p_endpoint)>2048 OR p_endpoint !~ '^https://(fcm[.]googleapis[.]com/fcm/send/|updates[.]push[.]services[.]mozilla[.]com/wpush/v2/|web[.]push[.]apple[.]com/)[A-Za-z0-9_:/.-]+$'))
 THEN RETURN '{"status":"invalid"}';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-speed-sub:'||u::text,0));
 IF p_endpoint IS NOT NULL THEN SELECT * INTO sub FROM scc.gps_speed_push_sub WHERE endpoint=p_endpoint FOR UPDATE;END IF;
 IF p_action='register' THEN
  IF sub.id IS NOT NULL AND sub.user_id<>u AND sub.revoked_at IS NULL THEN RETURN '{"status":"conflict"}';END IF;
  IF (sub.id IS NULL OR sub.user_id<>u OR sub.revoked_at IS NOT NULL) AND
    (SELECT count(*) FROM scc.gps_speed_push_sub WHERE user_id=u AND revoked_at IS NULL)>=3 THEN RETURN '{"status":"conflict"}';END IF;
  IF sub.id IS NOT NULL AND sub.user_id<>u THEN DELETE FROM scc.gps_speed_push_sub WHERE id=sub.id;END IF;
  INSERT INTO scc.gps_speed_push_sub(user_id,endpoint,vapid_key) VALUES(u,p_endpoint,p_key)
   ON CONFLICT(endpoint) DO UPDATE SET vapid_key=excluded.vapid_key,revoked_at=NULL WHERE scc.gps_speed_push_sub.user_id=u;
 ELSIF p_action='revoke' THEN
  UPDATE scc.gps_speed_push_sub SET revoked_at=clock_timestamp() WHERE endpoint=p_endpoint AND user_id=u;
 END IF;
 RETURN jsonb_build_object('status','ready','registered',EXISTS(SELECT FROM scc.gps_speed_push_sub WHERE user_id=u AND endpoint=p_endpoint AND vapid_key=p_key AND revoked_at IS NULL));
END $push$;
ALTER FUNCTION scc.gps_speed_push_owner_v1(uuid,uuid,text,text,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_push_owner_v1(uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Invoked only after an authorized accepted GPS batch with a recent incident, not on a global timer.
CREATE FUNCTION scc.gps_speed_push_claim_v1(p_share uuid,p_key text) RETURNS TABLE(ticket uuid)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $claim$
BEGIN
 IF p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$' THEN RETURN;END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('scc-speed-deliver:'||p_share::text,0)) THEN RETURN;END IF;
 INSERT INTO scc.gps_speed_push_delivery(notice_id,subscription_id)
 SELECT n.id,s.id FROM scc.gps_speed_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 JOIN scc."Garage" g ON g.id=h."garageId"
 JOIN scc.gps_speed_push_sub s ON s.revoked_at IS NULL AND s.vapid_key=p_key AND
   ((g.kind='PERSONAL' AND (s.user_id=h."userId" OR s.user_id=h."guestAudienceOwnerId"))
    OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetMembership" m WHERE m."garageId"=g.id AND m."userId"=s.user_id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)))
 WHERE n.share_id=p_share AND n.observed_at>=statement_timestamp()-interval '3 minutes'
 AND scc.gps_speed_notice_owner_v1(s.user_id,n.id) ON CONFLICT DO NOTHING;
 RETURN QUERY WITH chosen AS (
  SELECT d.id FROM scc.gps_speed_push_delivery d JOIN scc.gps_speed_notice n ON n.id=d.notice_id
  JOIN scc.gps_speed_push_sub s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
  WHERE n.share_id=p_share AND n.observed_at>=statement_timestamp()-interval '3 minutes' AND d.attempts<2
  AND (d.status IN ('pending','retry') OR (d.status='claimed' AND d.claim_until<statement_timestamp()))
  AND scc.gps_speed_notice_owner_v1(s.user_id,n.id)
  ORDER BY n.observed_at,d.id LIMIT 6 FOR UPDATE OF d SKIP LOCKED
 ) UPDATE scc.gps_speed_push_delivery d SET status='claimed',attempts=d.attempts+1,claim_until=statement_timestamp()+interval '30 seconds'
 FROM chosen c WHERE d.id=c.id RETURNING d.id;
END $claim$;
ALTER FUNCTION scc.gps_speed_push_claim_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_push_claim_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_speed_push_recheck_v1(p_ticket uuid,p_key text) RETURNS text
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $recheck$
 SELECT s.endpoint FROM scc.gps_speed_push_delivery d JOIN scc.gps_speed_push_sub s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
 WHERE d.id=p_ticket AND d.status='claimed' AND d.claim_until>=statement_timestamp()
 AND scc.gps_speed_notice_owner_v1(s.user_id,d.notice_id);
$recheck$;
ALTER FUNCTION scc.gps_speed_push_recheck_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_push_recheck_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_speed_push_finish_v1(p_ticket uuid,p_outcome text) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $finish$
DECLARE sid uuid;
BEGIN
 IF p_outcome IS NULL OR p_outcome NOT IN ('accepted','retry','expired','rejected') THEN RETURN;END IF;
 UPDATE scc.gps_speed_push_delivery SET status=p_outcome,claim_until=NULL WHERE id=p_ticket AND status='claimed' RETURNING subscription_id INTO sid;
 IF p_outcome='expired' AND sid IS NOT NULL THEN UPDATE scc.gps_speed_push_sub SET revoked_at=clock_timestamp() WHERE id=sid;END IF;
END $finish$;
ALTER FUNCTION scc.gps_speed_push_finish_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_speed_push_finish_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
