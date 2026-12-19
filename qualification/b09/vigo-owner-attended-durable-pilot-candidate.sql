-- B09 attended Vigo pilot candidate ONLY. Never install in DEV or Production.
-- This is isolated qualification storage, not the canonical product telemetry writer.
-- No grants, active row, credential, feature flag or runtime endpoint is installed here.
BEGIN;
CREATE SCHEMA scc_b09_vigo_gps;
REVOKE ALL ON SCHEMA scc_b09_vigo_gps FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TABLE scc_b09_vigo_gps.pilot (
 singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
 id uuid UNIQUE NOT NULL, subject_id uuid NOT NULL, browser_session_id uuid NOT NULL, device_id uuid NOT NULL,
 opens_at timestamptz NOT NULL, ends_at timestamptz NOT NULL,
 started_at timestamptz, stopped_at timestamptz,
 CHECK (opens_at<ends_at AND ends_at-opens_at<=interval '20 minutes'),
 CHECK (started_at IS NULL OR (started_at>=opens_at AND started_at<ends_at))
);
CREATE TABLE scc_b09_vigo_gps.sample (
 pilot_id uuid NOT NULL REFERENCES scc_b09_vigo_gps.pilot(id) ON DELETE CASCADE, event_id uuid NOT NULL,
 occurred_at timestamptz NOT NULL, received_at timestamptz NOT NULL, latitude numeric NOT NULL, longitude numeric NOT NULL, accuracy_m numeric NOT NULL,
 PRIMARY KEY (pilot_id,event_id), CHECK (latitude BETWEEN -90 AND 90), CHECK (longitude BETWEEN -180 AND 180),
 CHECK (accuracy_m BETWEEN 0 AND 10000)
);
ALTER TABLE scc_b09_vigo_gps.pilot ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc_b09_vigo_gps.sample ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA scc_b09_vigo_gps FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Caller must derive device and digest from the official durable-device Authorization header.
-- DB rechecks scope, signed-in browser session and the current credential for every handset action.
CREATE FUNCTION scc_b09_vigo_gps.device_action(
 p_id uuid,p_device uuid,p_digest text,p_action text,p_consent boolean,p_event uuid,p_at timestamptz,p_lat numeric,p_lng numeric,p_accuracy numeric
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $vigo$
DECLARE run scc_b09_vigo_gps.pilot%ROWTYPE; prior scc_b09_vigo_gps.sample%ROWTYPE; t timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest') OR p_id IS NULL OR p_device IS NULL OR p_digest IS NULL OR p_digest !~ '^[0-9a-f]{64}$' THEN
   RETURN '{"status":"invalid"}';
 END IF;
 SELECT * INTO run FROM scc_b09_vigo_gps.pilot WHERE id=p_id AND device_id=p_device FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 -- Serialize writes with revocation/rotation of this same durable handset.
 PERFORM 1 FROM scc."DurableAndroidDevice" WHERE id=p_device FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF run.opens_at>t OR t>=run.ends_at OR NOT EXISTS(SELECT 1 FROM scc.b09_durable_gps_admission(
   run.subject_id,run.browser_session_id,'56e64323-fd12-4e67-b199-11825618b18c','48932c9c-9bce-448c-ad1a-5839ab0f8017','41226043-0ea4-4b0c-b740-9f8209b70a07'
 ) WHERE may_read_precise AND scope_kind='PERSONAL' AND access_basis='VEHICLE_OWNER') OR NOT coalesce(scc.b09_durable_android_can_use(
   p_device,p_digest,run.subject_id,run.browser_session_id,'56e64323-fd12-4e67-b199-11825618b18c',
   '48932c9c-9bce-448c-ad1a-5839ab0f8017','41226043-0ea4-4b0c-b740-9f8209b70a07'
 ),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='stop' THEN
   UPDATE scc_b09_vigo_gps.pilot SET stopped_at=coalesce(stopped_at,t) WHERE id=run.id;
   RETURN '{"status":"stopped"}';
 END IF;
 IF run.stopped_at IS NOT NULL THEN RETURN '{"status":"closed"}'; END IF;
 IF p_action='start' THEN
   IF p_consent IS DISTINCT FROM true THEN RETURN '{"status":"consent_required"}'; END IF;
   UPDATE scc_b09_vigo_gps.pilot SET started_at=coalesce(started_at,t) WHERE id=run.id;
   RETURN jsonb_build_object('status','sharing','endsAt',to_char(run.ends_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF run.started_at IS NULL THEN RETURN '{"status":"closed"}'; END IF;
 IF p_action='permit' THEN RETURN jsonb_build_object('status','sharing','endsAt',to_char(run.ends_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')); END IF;
 IF p_event IS NULL OR p_at IS NULL OR p_lat IS NULL OR p_lng IS NULL OR p_accuracy IS NULL OR
    NOT (p_lat BETWEEN -90 AND 90) OR NOT (p_lng BETWEEN -180 AND 180) OR NOT (p_accuracy BETWEEN 0 AND 10000) THEN
    RETURN '{"status":"invalid"}';
 END IF;
 IF p_at<run.started_at OR p_at>t OR p_at<t-interval '10 minutes' THEN RETURN '{"status":"outside_window"}'; END IF;
 SELECT * INTO prior FROM scc_b09_vigo_gps.sample WHERE pilot_id=run.id AND event_id=p_event;
 IF FOUND THEN
   IF (prior.occurred_at,prior.latitude,prior.longitude,prior.accuracy_m) IS DISTINCT FROM (p_at,p_lat,p_lng,p_accuracy) THEN
     RETURN '{"status":"conflict"}';
   END IF;
   RETURN jsonb_build_object('status','duplicate','receivedAt',prior.received_at);
 END IF;
 IF (SELECT count(*) FROM scc_b09_vigo_gps.sample WHERE pilot_id=run.id)>=8 OR EXISTS(
   SELECT 1 FROM scc_b09_vigo_gps.sample WHERE pilot_id=run.id AND abs(extract(epoch FROM occurred_at-p_at))<270
 ) THEN RETURN '{"status":"too_soon"}'; END IF;
 INSERT INTO scc_b09_vigo_gps.sample VALUES(run.id,p_event,p_at,t,p_lat,p_lng,p_accuracy);
 RETURN jsonb_build_object('status','accepted','receivedAt',t);
END;
$vigo$;

-- Owner-only app path. Never return coordinates to non-owner or after Stop/expiry.
CREATE FUNCTION scc_b09_vigo_gps.owner_latest(p_subject uuid,p_sid uuid,p_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $vigo$
DECLARE run scc_b09_vigo_gps.pilot%ROWTYPE; pt scc_b09_vigo_gps.sample%ROWTYPE; t timestamptz:=statement_timestamp();
BEGIN
 SELECT * INTO run FROM scc_b09_vigo_gps.pilot WHERE id=p_id AND subject_id=p_subject;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.b09_durable_gps_admission(
   p_subject,p_sid,'56e64323-fd12-4e67-b199-11825618b18c','48932c9c-9bce-448c-ad1a-5839ab0f8017','41226043-0ea4-4b0c-b740-9f8209b70a07'
 ) WHERE may_read_precise AND scope_kind='PERSONAL' AND access_basis='VEHICLE_OWNER') THEN RETURN '{"status":"denied"}'; END IF;
 IF run.opens_at>t OR t>=run.ends_at OR run.stopped_at IS NOT NULL OR NOT EXISTS(
   SELECT 1 FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
   WHERE d.id=run.device_id AND d."revokedAt" IS NULL AND d."expiresAt">t AND u."authSubject"=p_subject
 ) THEN RETURN '{"status":"closed"}'; END IF;
 IF run.started_at IS NULL THEN RETURN '{"status":"closed"}'; END IF;
 SELECT * INTO pt FROM scc_b09_vigo_gps.sample WHERE pilot_id=run.id ORDER BY occurred_at DESC,received_at DESC,event_id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status',CASE WHEN run.started_at<=t-interval '5 minutes' THEN 'stale' ELSE 'waiting' END); END IF;
 RETURN jsonb_build_object(
   'status',CASE WHEN pt.occurred_at>=t-interval '5 minutes' AND pt.received_at>=t-interval '5 minutes' THEN 'receiving' ELSE 'stale' END,
   'latest',jsonb_build_object('occurredAt',pt.occurred_at,'receivedAt',pt.received_at,'latitude',pt.latitude,'longitude',pt.longitude,'accuracyMeters',pt.accuracy_m)
 );
END;
$vigo$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA scc_b09_vigo_gps FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
