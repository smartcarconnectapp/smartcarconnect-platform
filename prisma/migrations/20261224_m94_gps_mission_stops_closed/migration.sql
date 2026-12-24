BEGIN;
SET LOCAL lock_timeout='5s';
-- Mission-stop configuration is per current ownership period. No new GPS collection.
CREATE TABLE scc.gps_mission_policy(
 period_id uuid PRIMARY KEY REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 stops jsonb NOT NULL CHECK(jsonb_typeof(stops)='array' AND jsonb_array_length(stops)<=20),
 changed_at timestamptz NOT NULL
);
CREATE TABLE scc.gps_mission_episode(
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 zone_key text, anchor_event_id uuid, last_at timestamptz NOT NULL, policy_at timestamptz NOT NULL,
 continuity boolean NOT NULL, alerted boolean NOT NULL,
 FOREIGN KEY(share_id,anchor_event_id) REFERENCES scc."PersonalLocationPoint"("shareId","eventId") ON DELETE CASCADE
);
ALTER TABLE scc.gps_mission_policy OWNER TO scc_migration_login;
ALTER TABLE scc.gps_mission_episode OWNER TO scc_migration_login;
ALTER TABLE scc.gps_mission_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_mission_episode ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_mission_policy FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_mission_episode FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_mission_policy_private ON scc.gps_mission_policy FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_mission_episode_private ON scc.gps_mission_episode FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_mission_policy,scc.gps_mission_episode FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc.stationary_notice ADD COLUMN mission_outside boolean NOT NULL DEFAULT false;
ALTER TABLE scc.stationary_notice ADD COLUMN mission_label text CHECK(length(mission_label) BETWEEN 1 AND 80);
ALTER TABLE scc.stationary_notice ADD COLUMN mission_threshold_minutes smallint CHECK(mission_threshold_minutes BETWEEN 5 AND 480);
ALTER TABLE scc.stationary_notice ADD CHECK ((mission_label IS NULL)=(mission_threshold_minutes IS NULL) AND (NOT mission_outside OR mission_label IS NULL));

CREATE FUNCTION scc.gps_mission_distance_v1(a_lat double precision,a_lon double precision,b_lat double precision,b_lon double precision)
RETURNS double precision LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $distance$
 SELECT 12742000*asin(sqrt(greatest(0.0,least(1.0,power(sin(radians(b_lat-a_lat)/2),2)+cos(radians(a_lat))*cos(radians(b_lat))*power(sin(radians(b_lon-a_lon)/2),2)))));
$distance$;
ALTER FUNCTION scc.gps_mission_distance_v1(double precision,double precision,double precision,double precision) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_mission_distance_v1(double precision,double precision,double precision,double precision) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Only the existing owner RPC may mutate the bounded policy. Reject lack of scope and malformed fields.
CREATE FUNCTION scc.gps_mission_owner_v1(p_subject uuid,p_session uuid,p_kind text,p_vehicle uuid,p_period uuid,p_scope uuid,p_action text,p_stops jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $owner$
DECLARE u uuid; z jsonb; cfg scc.gps_mission_policy%ROWTYPE; pref scc.stationary_pref%ROWTYPE;
 e scc.gps_mission_episode%ROWTYPE; anchor_time timestamptz; active_status jsonb:=NULL; selected jsonb;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) OR
 NOT coalesce(scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action IS NULL OR p_action NOT IN ('get','set') THEN RETURN '{"status":"invalid"}';END IF;
 IF p_action='set' THEN
  IF jsonb_typeof(p_stops) IS DISTINCT FROM 'array' THEN RETURN '{"status":"invalid"}';END IF;
  IF jsonb_array_length(p_stops)>20 THEN RETURN '{"status":"invalid"}';END IF;
  FOR z IN SELECT value FROM jsonb_array_elements(p_stops) LOOP
   IF jsonb_typeof(z) IS DISTINCT FROM 'object' THEN RETURN '{"status":"invalid"}';END IF;
   IF (SELECT count(*) FROM jsonb_object_keys(z))<>7 OR
   jsonb_typeof(z->'id') IS DISTINCT FROM 'string' OR z->>'id' !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' OR
   jsonb_typeof(z->'label') IS DISTINCT FROM 'string' OR length(btrim(z->>'label')) NOT BETWEEN 1 AND 80 OR
   jsonb_typeof(z->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(z->'longitude') IS DISTINCT FROM 'number' OR
   jsonb_typeof(z->'radiusMeters') IS DISTINCT FROM 'number' OR jsonb_typeof(z->'dwellMinutes') IS DISTINCT FROM 'number' OR
   jsonb_typeof(z->'notifyOverrun') IS DISTINCT FROM 'boolean' THEN RETURN '{"status":"invalid"}';END IF;
   IF (z->>'latitude')::numeric NOT BETWEEN -85 AND 85 OR (z->>'longitude')::numeric NOT BETWEEN -180 AND 180 OR
   (z->>'radiusMeters')::numeric NOT BETWEEN 25 AND 2000 OR (z->>'radiusMeters')::numeric<>trunc((z->>'radiusMeters')::numeric) OR
   (z->>'dwellMinutes')::numeric NOT BETWEEN 5 AND 480 OR (z->>'dwellMinutes')::numeric<>trunc((z->>'dwellMinutes')::numeric) THEN RETURN '{"status":"invalid"}';END IF;
  END LOOP;
  IF (SELECT count(DISTINCT q->>'id') FROM jsonb_array_elements(p_stops) q)<>jsonb_array_length(p_stops) THEN RETURN '{"status":"invalid"}';END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-stationary:'||p_period::text,0));
  IF NOT coalesce(scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind),false) THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.gps_mission_policy AS old(period_id,stops,changed_at) VALUES(p_period,p_stops,clock_timestamp())
   ON CONFLICT(period_id) DO UPDATE SET stops=excluded.stops,changed_at=excluded.changed_at WHERE old.stops IS DISTINCT FROM excluded.stops;
  IF FOUND THEN
   DELETE FROM scc.gps_mission_episode me USING scc."PersonalLocationShare" h WHERE h.id=me.share_id AND h."periodId"=p_period;
   DELETE FROM scc.stationary_episode se USING scc."PersonalLocationShare" h WHERE h.id=se.share_id AND h."periodId"=p_period;
  END IF;
 END IF;
 SELECT * INTO cfg FROM scc.gps_mission_policy WHERE period_id=p_period;
 SELECT * INTO pref FROM scc.stationary_pref WHERE period_id=p_period;
 SELECT me.* INTO e FROM scc.gps_mission_episode me JOIN scc."PersonalLocationShare" h ON h.id=me.share_id
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
 WHERE h."periodId"=p_period AND h."stoppedAt" IS NULL AND h."endsAt">statement_timestamp()
 AND me.last_at>=statement_timestamp()-interval '7 minutes' AND me.continuity AND coalesce(pref.enabled,true)
 ORDER BY me.last_at DESC LIMIT 1;
 IF FOUND AND e.zone_key IS NOT NULL AND e.zone_key<>'outside' AND e.policy_at=greatest(cfg.changed_at,pref.changed_at) THEN
  SELECT q INTO selected FROM jsonb_array_elements(cfg.stops) q WHERE q->>'id'=e.zone_key;
  SELECT "occurredAt" INTO anchor_time FROM scc."PersonalLocationPoint" WHERE "shareId"=e.share_id AND "eventId"=e.anchor_event_id;
  IF selected IS NOT NULL AND anchor_time IS NOT NULL THEN
   active_status:=jsonb_build_object('label',selected->>'label','observedMinutes',greatest(0,floor(extract(epoch FROM e.last_at-anchor_time)/60)::integer),
    'dwellMinutes',(selected->>'dwellMinutes')::integer,'observedAt',to_char(e.last_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
  END IF;
 END IF;
 RETURN jsonb_build_object('status','ready','stops',coalesce(cfg.stops,'[]'::jsonb),'missionStatus',active_status);
END $owner$;
ALTER FUNCTION scc.gps_mission_owner_v1(uuid,uuid,text,uuid,uuid,uuid,text,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_mission_owner_v1(uuid,uuid,text,uuid,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Invoked exclusively from the existing protected accepted-fix trigger, under the same period lock.
-- Return false when no mission stops exist, preserving M90 ordinary stationary monitoring unchanged.
CREATE FUNCTION scc.gps_mission_fix_v1(p_share uuid,p_period uuid,p_event uuid,p_at timestamptz,p_received timestamptz,
 p_lat double precision,p_lon double precision,p_acc double precision,p_threshold integer,p_pref_at timestamptz)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fix$
DECLARE cfg scc.gps_mission_policy%ROWTYPE; e scc.gps_mission_episode%ROWTYPE; a scc."PersonalLocationPoint"%ROWTYPE;
 z jsonb; chosen jsonb; distance double precision; best double precision:=1e20; zone text; uncertain boolean:=false;
 moved boolean:=false; same_policy boolean; minutes integer; threshold_minutes integer; revision timestamptz;
BEGIN
 SELECT * INTO cfg FROM scc.gps_mission_policy WHERE period_id=p_period;
 IF NOT FOUND OR jsonb_array_length(cfg.stops)=0 THEN RETURN false;END IF;
 revision:=greatest(cfg.changed_at,p_pref_at);
 SELECT * INTO e FROM scc.gps_mission_episode WHERE share_id=p_share FOR UPDATE;
 IF p_at<revision OR (e.last_at IS NOT NULL AND p_at<=e.last_at) THEN RETURN true;END IF;
 same_policy:=coalesce(e.policy_at=revision,false);
 IF p_acc BETWEEN 1 AND 30 AND p_received-p_at BETWEEN interval '0 seconds' AND interval '90 seconds' THEN
  FOR z IN SELECT value FROM jsonb_array_elements(cfg.stops) LOOP
   distance:=scc.gps_mission_distance_v1(p_lat,p_lon,(z->>'latitude')::double precision,(z->>'longitude')::double precision);
   IF distance+p_acc<=(z->>'radiusMeters')::double precision THEN
    -- Prefer the same confidently contained zone when overlapping.
    IF (same_policy AND z->>'id'=e.zone_key) OR distance<best THEN
     chosen:=z;best:=CASE WHEN same_policy AND z->>'id'=e.zone_key THEN -1 ELSE distance END;
    END IF;
   ELSIF distance-p_acc<=(z->>'radiusMeters')::double precision THEN uncertain:=true;END IF;
  END LOOP;
  IF chosen IS NOT NULL THEN zone:=chosen->>'id';ELSIF NOT uncertain THEN zone:='outside';END IF;
 END IF;
 IF zone IS NULL THEN
  -- Unknown observation breaks elapsed-time proof, never re-arms an already delivered alert.
  IF same_policy THEN UPDATE scc.gps_mission_episode SET continuity=false,last_at=p_at WHERE share_id=p_share;END IF;
  RETURN true;
 END IF;
 IF same_policy AND e.anchor_event_id IS NOT NULL THEN
  SELECT * INTO a FROM scc."PersonalLocationPoint" WHERE "shareId"=p_share AND "eventId"=e.anchor_event_id;
  IF FOUND THEN
   moved:=scc.gps_mission_distance_v1(a.latitude,a.longitude,p_lat,p_lon)>greatest(35,a."accuracyMeters"+p_acc);
  END IF;
 END IF;
 IF NOT same_policy OR e.zone_key IS DISTINCT FROM zone OR a."eventId" IS NULL OR moved OR
    ((NOT e.continuity OR p_at-e.last_at>interval '7 minutes') AND NOT e.alerted) THEN
  INSERT INTO scc.gps_mission_episode(share_id,zone_key,anchor_event_id,last_at,policy_at,continuity,alerted)
   VALUES(p_share,zone,p_event,p_at,revision,true,false)
   ON CONFLICT(share_id) DO UPDATE SET zone_key=excluded.zone_key,anchor_event_id=excluded.anchor_event_id,last_at=excluded.last_at,
    policy_at=excluded.policy_at,continuity=true,alerted=false;
  RETURN true;
 END IF;
 UPDATE scc.gps_mission_episode SET last_at=p_at,continuity=true,anchor_event_id=CASE WHEN NOT e.continuity OR p_at-e.last_at>interval '7 minutes' THEN p_event ELSE e.anchor_event_id END WHERE share_id=p_share;
 IF e.alerted THEN RETURN true;END IF;
 minutes:=floor(extract(epoch FROM p_at-a."occurredAt")/60)::integer;
 threshold_minutes:=CASE WHEN zone='outside' THEN coalesce(p_threshold,20) ELSE (chosen->>'dwellMinutes')::integer END;
 IF minutes>=threshold_minutes AND (zone='outside' OR (chosen->>'notifyOverrun')::boolean) THEN
  INSERT INTO scc.stationary_notice(share_id,anchor_event_id,observed_at,observed_minutes,mission_label,mission_threshold_minutes,mission_outside)
   VALUES(p_share,e.anchor_event_id,p_at,minutes,CASE WHEN zone<>'outside' THEN chosen->>'label' END,CASE WHEN zone<>'outside' THEN threshold_minutes END,zone='outside')
   ON CONFLICT(share_id,anchor_event_id) DO NOTHING;
  UPDATE scc.gps_mission_episode SET alerted=true WHERE share_id=p_share;
 END IF;
 RETURN true;
END $fix$;
ALTER FUNCTION scc.gps_mission_fix_v1(uuid,uuid,uuid,timestamptz,timestamptz,double precision,double precision,double precision,integer,timestamptz) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_mission_fix_v1(uuid,uuid,uuid,timestamptz,timestamptz,double precision,double precision,double precision,integer,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Preserve original inbox visibility and acknowledgement. Enrich only already authorized rows.
CREATE FUNCTION scc.gps_mission_inbox_v1(p_subject uuid,p_session uuid,p_notice uuid,p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $inbox$
DECLARE r jsonb; events jsonb;
BEGIN
 r:=scc.owner_location_notice_inbox(p_subject,p_session,p_notice,p_kind);
 IF p_notice IS NOT NULL OR r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(q.value||CASE WHEN n.mission_label IS NOT NULL THEN
  jsonb_build_object('missionLabel',n.mission_label,'missionThresholdMinutes',n.mission_threshold_minutes) WHEN n.mission_outside THEN '{"missionOutside":true}'::jsonb ELSE '{}'::jsonb END ORDER BY q.ord),'[]'::jsonb)
 INTO events FROM jsonb_array_elements(r->'events') WITH ORDINALITY q(value,ord)
 LEFT JOIN scc.stationary_notice n ON q.value->>'kind'='stationary' AND n.id=(q.value->>'id')::uuid;
 RETURN jsonb_build_object('status','ready','events',events);
END $inbox$;
ALTER FUNCTION scc.gps_mission_inbox_v1(uuid,uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_mission_inbox_v1(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;


CREATE OR REPLACE FUNCTION scc.stationary_after_fix() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $detect$
DECLARE h scc."PersonalLocationShare"%ROWTYPE; e scc.stationary_episode%ROWTYPE;
 a scc."PersonalLocationPoint"%ROWTYPE; pref scc.stationary_pref%ROWTYPE;
 dist double precision; minutes integer; t timestamptz:=NEW."receivedAt"; reset_episode boolean:=false;
BEGIN
 SELECT * INTO h FROM scc."PersonalLocationShare" WHERE id=NEW."shareId";
 IF NOT FOUND OR h."stoppedAt" IS NOT NULL OR h."endsAt"<=t OR NEW."occurredAt"<h."startedAt" OR NEW."occurredAt">t THEN RETURN NEW; END IF;
 -- Serialize preference changes against accepted fixes without affecting other vehicles.
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-stationary:'||h."periodId"::text,0));
 SELECT * INTO pref FROM scc.stationary_pref WHERE period_id=h."periodId";
 IF pref.enabled IS FALSE THEN RETURN NEW; END IF;
 IF scc.gps_mission_fix_v1(h.id,h."periodId",NEW."eventId",NEW."occurredAt",NEW."receivedAt",NEW.latitude,NEW.longitude,NEW."accuracyMeters",pref.threshold_minutes,pref.changed_at) THEN RETURN NEW;END IF;
 SELECT * INTO e FROM scc.stationary_episode WHERE share_id=h.id FOR UPDATE;
 IF e.share_id IS NOT NULL AND NEW."occurredAt"<=e.last_at THEN RETURN NEW; END IF;
 -- An old replay or low-accuracy fix must never accumulate evidence of a stop.
 IF NEW."accuracyMeters" NOT BETWEEN 1 AND (CASE WHEN EXISTS(SELECT 1 FROM scc.gps_edge_share_consent WHERE share_id=h.id) THEN 30 ELSE 125 END) OR NEW."receivedAt"-NEW."occurredAt" NOT BETWEEN interval '0 seconds' AND interval '90 seconds' THEN
  DELETE FROM scc.stationary_episode WHERE share_id=h.id AND NOT alerted;
  RETURN NEW;
 END IF;
 IF pref.changed_at IS NOT NULL AND NEW."occurredAt"<pref.changed_at THEN RETURN NEW; END IF;
 IF e.share_id IS NULL OR (NOT e.alerted AND (NEW."occurredAt"-e.last_at>interval '7 minutes'
 OR NEW."receivedAt"-e.last_received>interval '7 minutes')) THEN reset_episode:=true;
 ELSE
  SELECT * INTO a FROM scc."PersonalLocationPoint" WHERE "shareId"=e.share_id AND "eventId"=e.anchor_event_id;
  IF NOT FOUND OR (pref.changed_at IS NOT NULL AND a."occurredAt"<pref.changed_at AND NOT e.alerted) THEN reset_episode:=true;
  ELSE
   dist:=12742000*asin(sqrt(least(1.0,
    power(sin(radians((NEW.latitude-a.latitude)::double precision)/2),2)
    +cos(radians(a.latitude::double precision))*cos(radians(NEW.latitude::double precision))
     *power(sin(radians((NEW.longitude-a.longitude)::double precision)/2),2))));
   reset_episode:=dist>greatest(35,least(125,(a."accuracyMeters"+NEW."accuracyMeters")/2));
  END IF;
 END IF;
 IF reset_episode THEN
  INSERT INTO scc.stationary_episode(share_id,anchor_event_id,last_at,last_received,alerted)
  VALUES(h.id,NEW."eventId",NEW."occurredAt",NEW."receivedAt",false)
  ON CONFLICT(share_id) DO UPDATE SET anchor_event_id=excluded.anchor_event_id,last_at=excluded.last_at,last_received=excluded.last_received,alerted=false;
  RETURN NEW;
 END IF;
 UPDATE scc.stationary_episode SET last_at=NEW."occurredAt",last_received=NEW."receivedAt" WHERE share_id=h.id;
 IF e.alerted THEN RETURN NEW; END IF;
 minutes:=floor(extract(epoch FROM NEW."occurredAt"-a."occurredAt")/60)::integer;
 IF minutes>=coalesce(pref.threshold_minutes,20) THEN
  INSERT INTO scc.stationary_notice(share_id,anchor_event_id,observed_at,observed_minutes)
   VALUES(h.id,a."eventId",NEW."occurredAt",minutes) ON CONFLICT(share_id,anchor_event_id) DO NOTHING;
  UPDATE scc.stationary_episode SET alerted=true WHERE share_id=h.id;
 END IF;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 -- An alert-processing failure must not reject an otherwise authorized GPS fix.
 RAISE LOG 'Stationary alert processing unavailable';
 RETURN NEW;
END $detect$;

CREATE TABLE scc.gps_stop_push_sub(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 endpoint text NOT NULL UNIQUE CHECK(length(endpoint)<=2048),vapid_key text NOT NULL CHECK(length(vapid_key)=87),
 revoked_at timestamptz,created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE scc.gps_stop_push_delivery(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),notice_id uuid NOT NULL REFERENCES scc.stationary_notice(id) ON DELETE CASCADE,
 subscription_id uuid NOT NULL REFERENCES scc.gps_stop_push_sub(id) ON DELETE CASCADE,
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','claimed','accepted','retry','expired','rejected')),
 attempts smallint NOT NULL DEFAULT 0,claim_until timestamptz,
 UNIQUE(notice_id,subscription_id)
);
CREATE INDEX gps_stop_notice_share_idx ON scc.stationary_notice(share_id,observed_at DESC);
ALTER TABLE scc.gps_stop_push_sub OWNER TO scc_migration_login;
ALTER TABLE scc.gps_stop_push_delivery OWNER TO scc_migration_login;
ALTER TABLE scc.gps_stop_push_sub ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_stop_push_delivery ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_stop_push_sub FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_stop_push_delivery FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_stop_sub_private ON scc.gps_stop_push_sub FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_stop_delivery_private ON scc.gps_stop_push_delivery FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_stop_push_sub,scc.gps_stop_push_delivery FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_stop_notice_owner_v1(p_user uuid,p_notice uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $scope$
 SELECT EXISTS(
 SELECT FROM scc.stationary_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 LEFT JOIN scc.stationary_pref pref ON pref.period_id=h."periodId"
 LEFT JOIN scc.gps_mission_policy cfg ON cfg.period_id=h."periodId"
 JOIN scc."Garage" g ON g.id=h."garageId"
 JOIN scc."AppUser" u ON u.id=p_user AND u.status='ACTIVE'
 JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND f.status='ACTIVE'
 WHERE n.id=p_notice AND n.observed_at>=statement_timestamp()-interval '3 minutes' AND NOT EXISTS(SELECT FROM scc.location_notice_ack ack WHERE ack.stationary_notice_id=n.id AND ack.user_id=p_user) AND pref.enabled IS DISTINCT FROM false AND (pref.changed_at IS NULL OR pref.changed_at<=n.observed_at) AND (cfg.changed_at IS NULL OR cfg.changed_at<=n.observed_at)
 AND ((g.kind='PERSONAL' AND scc.stationary_owner_scope(u.id,h."vehicleId",h."periodId",g.id,'PERSONAL')
   AND ((h."guestInvitationId" IS NULL AND h."userId"=u.id) OR (h."guestAudienceOwnerId"=u.id AND EXISTS(
    SELECT FROM scc.b09_personal_drive_invitation i WHERE i.id=h."guestInvitationId" AND i.owner_id=u.id AND i.invitee_id=h."userId" AND i.revoked_at IS NULL))))
 OR (g.kind='ORGANIZATION' AND scc.stationary_owner_scope(u.id,h."vehicleId",h."periodId",f.id,'COMPANY'))));
$scope$;
ALTER FUNCTION scc.gps_stop_notice_owner_v1(uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_stop_notice_owner_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_stop_push_owner_v1(p_subject uuid,p_session uuid,p_action text,p_endpoint text,p_key text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $push$
DECLARE u uuid;sub scc.gps_stop_push_sub%ROWTYPE;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','register','revoke') OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$'
 OR (p_action<>'status' AND p_endpoint IS NULL) OR (p_endpoint IS NOT NULL AND (length(p_endpoint)>2048 OR p_endpoint !~ '^https://(fcm[.]googleapis[.]com/fcm/send/|updates[.]push[.]services[.]mozilla[.]com/wpush/v2/|web[.]push[.]apple[.]com/)[A-Za-z0-9_:/.-]+$'))
 THEN RETURN '{"status":"invalid"}';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-stop-sub:'||u::text,0));
 IF p_endpoint IS NOT NULL THEN SELECT * INTO sub FROM scc.gps_stop_push_sub WHERE endpoint=p_endpoint FOR UPDATE;END IF;
 IF p_action='register' THEN
  IF sub.id IS NOT NULL AND sub.user_id<>u AND sub.revoked_at IS NULL THEN RETURN '{"status":"conflict"}';END IF;
  IF (sub.id IS NULL OR sub.user_id<>u OR sub.revoked_at IS NOT NULL) AND
    (SELECT count(*) FROM scc.gps_stop_push_sub WHERE user_id=u AND revoked_at IS NULL)>=3 THEN RETURN '{"status":"conflict"}';END IF;
  IF sub.id IS NOT NULL AND sub.user_id<>u THEN DELETE FROM scc.gps_stop_push_sub WHERE id=sub.id;END IF;
  INSERT INTO scc.gps_stop_push_sub(user_id,endpoint,vapid_key) VALUES(u,p_endpoint,p_key)
   ON CONFLICT(endpoint) DO UPDATE SET vapid_key=excluded.vapid_key,revoked_at=NULL WHERE scc.gps_stop_push_sub.user_id=u;
 ELSIF p_action='revoke' THEN
  UPDATE scc.gps_stop_push_sub SET revoked_at=clock_timestamp() WHERE endpoint=p_endpoint AND user_id=u;
 END IF;
 RETURN jsonb_build_object('status','ready','registered',EXISTS(SELECT FROM scc.gps_stop_push_sub WHERE user_id=u AND endpoint=p_endpoint AND vapid_key=p_key AND revoked_at IS NULL));
END $push$;
ALTER FUNCTION scc.gps_stop_push_owner_v1(uuid,uuid,text,text,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_stop_push_owner_v1(uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Invoked only after an authorized accepted GPS batch with a recent incident, not on a global timer.
CREATE FUNCTION scc.gps_stop_push_claim_v1(p_share uuid,p_key text) RETURNS TABLE(ticket uuid)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $claim$
BEGIN
 IF p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$' THEN RETURN;END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('scc-stop-deliver:'||p_share::text,0)) THEN RETURN;END IF;
 INSERT INTO scc.gps_stop_push_delivery(notice_id,subscription_id)
 SELECT n.id,s.id FROM scc.stationary_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 JOIN scc."Garage" g ON g.id=h."garageId"
 JOIN scc.gps_stop_push_sub s ON s.revoked_at IS NULL AND s.vapid_key=p_key AND
   ((g.kind='PERSONAL' AND (s.user_id=h."userId" OR s.user_id=h."guestAudienceOwnerId"))
    OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetMembership" m WHERE m."garageId"=g.id AND m."userId"=s.user_id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)))
 WHERE n.share_id=p_share AND n.observed_at>=statement_timestamp()-interval '3 minutes'
 AND scc.gps_stop_notice_owner_v1(s.user_id,n.id) ON CONFLICT DO NOTHING;
 RETURN QUERY WITH chosen AS (
  SELECT d.id FROM scc.gps_stop_push_delivery d JOIN scc.stationary_notice n ON n.id=d.notice_id
  JOIN scc.gps_stop_push_sub s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
  WHERE n.share_id=p_share AND n.observed_at>=statement_timestamp()-interval '3 minutes' AND d.attempts<2
  AND (d.status IN ('pending','retry') OR (d.status='claimed' AND d.claim_until<statement_timestamp()))
  AND scc.gps_stop_notice_owner_v1(s.user_id,n.id)
  ORDER BY n.observed_at,d.id LIMIT 6 FOR UPDATE OF d SKIP LOCKED
 ) UPDATE scc.gps_stop_push_delivery d SET status='claimed',attempts=d.attempts+1,claim_until=statement_timestamp()+interval '30 seconds'
 FROM chosen c WHERE d.id=c.id RETURNING d.id;
END $claim$;
ALTER FUNCTION scc.gps_stop_push_claim_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_stop_push_claim_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_stop_push_recheck_v1(p_ticket uuid,p_key text) RETURNS text
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $recheck$
 SELECT s.endpoint FROM scc.gps_stop_push_delivery d JOIN scc.gps_stop_push_sub s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
 WHERE d.id=p_ticket AND d.status='claimed' AND d.claim_until>=statement_timestamp()
 AND scc.gps_stop_notice_owner_v1(s.user_id,d.notice_id);
$recheck$;
ALTER FUNCTION scc.gps_stop_push_recheck_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_stop_push_recheck_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_stop_push_finish_v1(p_ticket uuid,p_outcome text) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $finish$
DECLARE sid uuid;
BEGIN
 IF p_outcome IS NULL OR p_outcome NOT IN ('accepted','retry','expired','rejected') THEN RETURN;END IF;
 UPDATE scc.gps_stop_push_delivery SET status=p_outcome,claim_until=NULL WHERE id=p_ticket AND status='claimed' RETURNING subscription_id INTO sid;
 IF p_outcome='expired' AND sid IS NOT NULL THEN UPDATE scc.gps_stop_push_sub SET revoked_at=clock_timestamp() WHERE id=sid;END IF;
END $finish$;
ALTER FUNCTION scc.gps_stop_push_finish_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_stop_push_finish_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Deliver only a recent genuine, accepted stop warning, without modifying M93 batch semantics.
CREATE FUNCTION scc.gps_mission_batch_v1(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb,p_speed boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE result jsonb;
BEGIN
 IF p_speed THEN result:=scc.gps_speed_batch_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,p_payload);
 ELSE result:=scc.gps_edge_batch_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,p_payload);END IF;
 IF result->>'status'='ready' AND coalesce((result->>'accepted')::int,0)>0 THEN
  BEGIN
   IF EXISTS(SELECT FROM scc.stationary_notice WHERE share_id=p_share AND observed_at>=statement_timestamp()-interval '3 minutes') THEN result:=result||'{"stopPushPending":true}'::jsonb;END IF;
  EXCEPTION WHEN OTHERS THEN RAISE LOG 'Stop alert delivery unavailable';END;
 END IF;
 RETURN result;
END $batch$;
ALTER FUNCTION scc.gps_mission_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb,boolean) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_mission_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
