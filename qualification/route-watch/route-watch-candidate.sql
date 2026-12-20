-- M57 candidate: observe accepted phone fixes, never initiate collection.
BEGIN;
CREATE TABLE scc.route_watch_profile (
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, revision integer NOT NULL CHECK (revision>0),
 mode text NOT NULL CHECK (mode IN ('routine','free')), route jsonb NOT NULL, tolerance_m integer NOT NULL CHECK (tolerance_m BETWEEN 25 AND 3000),
 updated_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 PRIMARY KEY(vehicle_id,period_id), FOREIGN KEY(period_id,vehicle_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId") ON DELETE RESTRICT
);
CREATE TABLE scc.route_watch_run (
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 profile_revision integer NOT NULL, route jsonb NOT NULL, tolerance_m integer NOT NULL, expires_at timestamptz NOT NULL,
 sample_at timestamptz, sample_state text CHECK (sample_state IN ('inside','outside','uncertain')),
 state text NOT NULL DEFAULT 'waiting' CHECK (state IN ('waiting','within','verify','incident','insufficient')),
 incident_open_at timestamptz
);
CREATE TABLE scc.route_watch_incident (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 share_id uuid NOT NULL REFERENCES scc.route_watch_run(share_id) ON DELETE CASCADE,
 opened_at timestamptz NOT NULL, last_at timestamptz NOT NULL, closed_at timestamptz,
 CHECK (last_at>=opened_at AND (closed_at IS NULL OR closed_at>=opened_at))
);
CREATE UNIQUE INDEX route_watch_one_open ON scc.route_watch_incident(share_id) WHERE closed_at IS NULL;
CREATE INDEX route_watch_run_expiry ON scc.route_watch_run(expires_at);
CREATE INDEX route_watch_incident_time ON scc.route_watch_incident(share_id,opened_at DESC);
ALTER TABLE scc.route_watch_profile ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.route_watch_run ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.route_watch_incident ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.route_watch_profile,scc.route_watch_run,scc.route_watch_incident FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Match B04's local equirectangular corridor plus distance to the nearest segment.
CREATE FUNCTION scc.route_watch_distance(at_lat double precision,at_lng double precision,vertices jsonb)
RETURNS double precision LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $f$
 WITH route AS (
  SELECT ord,(p->>0)::double precision lat,(p->>1)::double precision lng
  FROM jsonb_array_elements(vertices) WITH ORDINALITY q(p,ord)
 ), vec AS (
  SELECT (a.lat-at_lat)*111194.926644 y,
   ((a.lng-at_lng)-360*floor((a.lng-at_lng+180)/360))*111194.926644*cos(radians(at_lat)) x,
   (b.lat-a.lat)*111194.926644 dy,
   ((b.lng-a.lng)-360*floor((b.lng-a.lng+180)/360))*111194.926644*cos(radians(at_lat)) dx
  FROM route a JOIN route b ON b.ord=a.ord+1
 ), projections AS (
  SELECT *,coalesce(greatest(0,least(1,-(x*dx+y*dy)/nullif(dx*dx+dy*dy,0))),0) t
  FROM vec
 )
 SELECT min(sqrt(power(x+t*dx,2)+power(y+t*dy,2))) FROM projections
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_distance(double precision,double precision,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE TABLE scc.route_watch_consent (
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 consented_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 CHECK (expires_at>consented_at)
);
CREATE INDEX route_watch_consent_expiry ON scc.route_watch_consent(expires_at);
ALTER TABLE scc.route_watch_consent ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.route_watch_consent FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Only the new affirmative notice creates a watch; older APKs keep today's sharing behavior.
CREATE FUNCTION scc.route_watch_start(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE result jsonb; clean jsonb; t timestamptz(3):=clock_timestamp();
BEGIN
 IF p_payload->>'watchPolicy' IS DISTINCT FROM 'OWNER_WATCH_V1' OR p_kind NOT IN ('personal','company','personal-guest') THEN RETURN '{"status":"denied"}'; END IF;
 clean:=p_payload-'watchPolicy';
 result:=CASE p_kind WHEN 'personal' THEN scc.b09_personal_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean)
   WHEN 'company' THEN scc.b09_company_phone_location_for_vehicle(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean)
   ELSE scc.b09_personal_guest_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean) END;
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RETURN result;END IF;
 INSERT INTO scc.route_watch_consent(share_id,consented_at,expires_at)
 SELECT s.id,greatest(t,s."startedAt"),s."endsAt"+interval '24 hours' FROM scc."PersonalLocationShare" s
 WHERE s.id=p_share AND s."deviceId"=p_device AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."stoppedAt" IS NULL
 ON CONFLICT DO NOTHING;
 IF FOUND THEN
  INSERT INTO scc.route_watch_run(share_id,profile_revision,route,tolerance_m,expires_at)
  SELECT s.id,p.revision,p.route,p.tolerance_m,s."endsAt"+interval '24 hours'
  FROM scc."PersonalLocationShare" s JOIN scc.route_watch_profile p ON p.vehicle_id=s."vehicleId" AND p.period_id=s."periodId"
  WHERE s.id=p_share AND p.mode='routine';
 END IF;
 RETURN result;
END $t$;
REVOKE ALL ON FUNCTION scc.route_watch_start(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_on_fix() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE r scc.route_watch_run%ROWTYPE; d double precision; c text:='uncertain'; seq boolean:=false; out_state text:='insufficient'; opened timestamptz;
BEGIN
 SELECT * INTO r FROM scc.route_watch_run WHERE share_id=NEW."shareId" AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM scc.route_watch_consent WHERE share_id=NEW."shareId" AND NEW."occurredAt">=consented_at)
  OR r.share_id IS NULL OR (r.sample_at IS NOT NULL AND NEW."occurredAt"<=r.sample_at) THEN RETURN NEW; END IF;
 opened:=r.incident_open_at;
 IF NEW."receivedAt"-NEW."occurredAt"<=interval '7 minutes' AND NEW."accuracyMeters">0
   AND NEW."accuracyMeters"<=30 AND abs(NEW.latitude)<=80 THEN
  d:=scc.route_watch_distance(NEW.latitude::double precision,NEW.longitude::double precision,r.route);
  IF d+NEW."accuracyMeters"<=r.tolerance_m THEN c:='inside';
  ELSIF d-NEW."accuracyMeters">r.tolerance_m+10 THEN c:='outside'; END IF;
 END IF;
 seq:=r.sample_state=c AND NEW."occurredAt"-r.sample_at BETWEEN interval '3 minutes' AND interval '7 minutes';
 IF c='outside' THEN
  IF opened IS NOT NULL THEN
   UPDATE scc.route_watch_incident SET last_at=NEW."occurredAt" WHERE share_id=r.share_id AND closed_at IS NULL;
   out_state:='incident';
  ELSIF seq THEN
   INSERT INTO scc.route_watch_incident(share_id,opened_at,last_at) VALUES(r.share_id,NEW."occurredAt",NEW."occurredAt");
   opened:=NEW."occurredAt";out_state:='incident';
  ELSE out_state:='verify'; END IF;
 ELSIF c='inside' AND opened IS NOT NULL THEN
  IF seq THEN
   UPDATE scc.route_watch_incident SET closed_at=NEW."occurredAt",last_at=NEW."occurredAt" WHERE share_id=r.share_id AND closed_at IS NULL;
   opened:=NULL;out_state:='within';
  ELSE out_state:='verify';END IF;
 ELSIF c='inside' THEN out_state:='within';
 END IF;
 UPDATE scc.route_watch_run SET sample_at=NEW."occurredAt",sample_state=c,state=out_state,incident_open_at=opened WHERE share_id=r.share_id;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 -- A watch problem must not reject the accepted handset fix. Reader detects unassessed timestamps.
 RAISE LOG 'route watch could not assess an accepted fix';
 RETURN NEW;
END $t$;
REVOKE ALL ON FUNCTION scc.route_watch_on_fix() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER route_watch_after_accepted_fix AFTER INSERT ON scc."PersonalLocationPoint" FOR EACH ROW EXECUTE FUNCTION scc.route_watch_on_fix();

-- This RPC follows the canonical owner-reader authorizers, never a driver or mixed-use scope.
CREATE FUNCTION scc.owner_route_watch(p_sub uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE auth jsonb; p scc.route_watch_profile%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; r scc.route_watch_run%ROWTYPE;
 op text; wanted integer; mode2 text; points jsonb; tolerance integer; last_lat numeric; last_lng numeric; lat numeric; lng numeric; z jsonb;
 gps_state text; current_state text; since timestamptz; last_fix timestamptz; events jsonb:='[]'; point_list jsonb:='[]';
 trips jsonb:='[]'; selected_trip uuid; trace_route jsonb:='[]'; history_end timestamptz;
BEGIN
 IF p_input IS NULL OR jsonb_typeof(p_input)<>'object' OR NOT coalesce(scc_auth_private.is_live_session(p_sub,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 op:=p_input->>'action';
 IF op IS NULL OR op NOT IN ('read','configure','history') THEN RETURN '{"status":"invalid"}'; END IF;
 auth:=CASE p_kind WHEN 'PERSONAL' THEN scc.b09_personal_owner_guest_location(p_sub,p_session,p_vehicle,p_period,p_scope)
                   WHEN 'COMPANY' THEN scc.b09_company_owner_location(p_sub,p_session,p_vehicle,p_period,p_scope) END;
 IF auth->>'status' IS DISTINCT FROM 'ready' OR auth#>>'{scope,kind}' IS DISTINCT FROM p_kind
   OR auth#>>'{scope,vehicleId}' IS DISTINCT FROM p_vehicle::text OR auth#>>'{scope,periodId}' IS DISTINCT FROM p_period::text
   OR auth#>>'{scope,scopeId}' IS DISTINCT FROM p_scope::text THEN RETURN '{"status":"denied"}'; END IF;
 IF op='configure' THEN
  -- Authorize before taking a vehicle row lock; do not let an unrelated caller lock known IDs.
  PERFORM 1 FROM scc."Vehicle" v WHERE v.id=p_vehicle FOR UPDATE;
  SELECT * INTO p FROM scc.route_watch_profile WHERE vehicle_id=p_vehicle AND period_id=p_period FOR UPDATE;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) k WHERE k NOT IN ('action','revision','mode','route','toleranceMeters'))
   OR coalesce(p_input->>'revision','') !~ '^(0|[1-9][0-9]{0,8})$'
   OR coalesce(p_input->>'toleranceMeters','') !~ '^[1-9][0-9]{1,3}$'
   OR jsonb_typeof(p_input->'route') IS DISTINCT FROM 'array' THEN RETURN '{"status":"invalid"}';END IF;
  wanted:=(p_input->>'revision')::int; mode2:=p_input->>'mode'; points:=p_input->'route';tolerance:=(p_input->>'toleranceMeters')::int;
  IF mode2 IS NULL OR mode2 NOT IN ('routine','free') OR tolerance NOT BETWEEN 25 AND 3000
   OR (mode2='routine' AND jsonb_array_length(points) NOT BETWEEN 2 AND 120) OR (mode2='free' AND points<>'[]'::jsonb)
  THEN RETURN '{"status":"invalid"}';END IF;
  FOR z IN SELECT value FROM jsonb_array_elements(points) LOOP
   IF jsonb_typeof(z) IS DISTINCT FROM 'array' OR jsonb_array_length(z)<>2 OR jsonb_typeof(z->0)<>'number' OR jsonb_typeof(z->1)<>'number' THEN RETURN '{"status":"invalid"}';END IF;
   lat:=(z->>0)::numeric;lng:=(z->>1)::numeric;
   IF abs(lat)>80 OR abs(lng)>180 OR (last_lat IS NOT NULL AND (abs(lat-last_lat)>.1 OR least(abs(lng-last_lng),360-abs(lng-last_lng))>.1))
   THEN RETURN '{"status":"invalid"}';END IF;
   last_lat:=lat;last_lng:=lng;
  END LOOP;
  IF coalesce(p.revision,0)<>wanted OR wanted>=999999999 THEN RETURN '{"status":"conflict"}';END IF;
  INSERT INTO scc.route_watch_profile(vehicle_id,period_id,revision,mode,route,tolerance_m)
   VALUES(p_vehicle,p_period,wanted+1,mode2,points,tolerance)
  ON CONFLICT(vehicle_id,period_id) DO UPDATE SET revision=excluded.revision,mode=excluded.mode,route=excluded.route,tolerance_m=excluded.tolerance_m,updated_at=statement_timestamp()
  RETURNING * INTO p;
 ELSE
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) k WHERE k<>'action' AND (op<>'history' OR k<>'tripId')) THEN RETURN '{"status":"invalid"}'; END IF;
  IF p_input ? 'tripId' AND coalesce(p_input->>'tripId','') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' THEN RETURN '{"status":"invalid"}';END IF;
  selected_trip:=(p_input->>'tripId')::uuid;
  SELECT * INTO p FROM scc.route_watch_profile WHERE vehicle_id=p_vehicle AND period_id=p_period;
 END IF;
 gps_state:=auth->>'sharingState';
 current_state:='not_sharing';
 IF gps_state='sharing' THEN
  -- Do not use a point/history from another session even when its vehicle matches.
  SELECT sh.* INTO s FROM scc."PersonalLocationShare" sh
   WHERE sh."vehicleId"=p_vehicle AND sh."periodId"=p_period AND sh."stoppedAt" IS NULL
    AND sh."startedAt"=(auth->>'startedAt')::timestamptz AND sh."endsAt">clock_timestamp();
  IF FOUND THEN
   SELECT consented_at INTO since FROM scc.route_watch_consent WHERE share_id=s.id AND expires_at>clock_timestamp();
   IF since IS NOT NULL THEN
   SELECT * INTO r FROM scc.route_watch_run WHERE share_id=s.id AND expires_at>clock_timestamp();
   last_fix:=(auth#>>'{latest,occurredAt}')::timestamptz;
   current_state:=CASE WHEN clock_timestamp()-coalesce(last_fix,s."startedAt")>=interval '5 minutes' THEN 'stale'
    WHEN last_fix IS NULL THEN 'waiting' WHEN r.share_id IS NULL THEN 'free'
    WHEN r.sample_at IS DISTINCT FROM last_fix THEN 'insufficient' ELSE r.state END;
   SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'openedAt',v.opened_at,'closedAt',v.closed_at) ORDER BY v.opened_at DESC),'[]')
   INTO events FROM (SELECT i.* FROM scc.route_watch_incident i WHERE i.share_id=s.id ORDER BY i.opened_at DESC LIMIT 20) v;
   ELSE current_state:='consent_required'; END IF;
  ELSE current_state:='insufficient'; END IF;
 END IF;
 -- Only trip metadata on ordinary refresh; never return coordinates until a deliberate history read.
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'startedAt',q."startedAt",'endedAt',q.ended_at)
 ORDER BY q."startedAt" DESC),'[]') INTO trips FROM (
  SELECT h.id,h."startedAt",CASE WHEN h."stoppedAt" IS NULL AND h."endsAt">clock_timestamp() THEN NULL
   ELSE least(h."stoppedAt",h."endsAt") END ended_at
  FROM scc."PersonalLocationShare" h JOIN scc.route_watch_consent c ON c.share_id=h.id
  JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
  WHERE h."vehicleId"=p_vehicle AND h."periodId"=p_period AND c.expires_at>clock_timestamp()
   AND least(h."stoppedAt",h."endsAt")+interval '24 hours'>clock_timestamp()
   AND (h."guestInvitationId" IS NULL OR EXISTS(SELECT 1 FROM scc.b09_personal_drive_invitation i WHERE i.id=h."guestInvitationId" AND i.revoked_at IS NULL))
   AND (h."companyDriverAssignmentId" IS NULL OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" a
    JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m.status='ACTIVE' AND m."revokedAt" IS NULL
    WHERE a.id=h."companyDriverAssignmentId" AND a."revokedAt" IS NULL))
   AND (h."companyOwnerMembershipId" IS NULL OR EXISTS(SELECT 1 FROM scc."FleetMembership" m
    WHERE m.id=h."companyOwnerMembershipId" AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
   AND (h.id=s.id OR h."stoppedAt" IS NOT NULL OR h."endsAt"<=clock_timestamp())
  ORDER BY h."startedAt" DESC LIMIT 20) q;
 IF op='history' THEN
  IF selected_trip IS NULL OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(trips) q WHERE q->>'id'=selected_trip::text) THEN RETURN '{"status":"denied"}'; END IF;
  SELECT c.consented_at,least(h."stoppedAt",h."endsAt",statement_timestamp()) INTO since,history_end
   FROM scc.route_watch_consent c JOIN scc."PersonalLocationShare" h ON h.id=c.share_id WHERE c.share_id=selected_trip;
  SELECT route INTO trace_route FROM scc.route_watch_run WHERE share_id=selected_trip AND expires_at>clock_timestamp();
  SELECT coalesce(jsonb_agg(jsonb_build_object('lat',pp.latitude,'lng',pp.longitude,'at',pp."occurredAt",'accuracy',pp."accuracyMeters") ORDER BY pp."occurredAt"),'[]')
   INTO point_list FROM (SELECT x.* FROM scc."PersonalLocationPoint" x WHERE x."shareId"=selected_trip AND x."expiresAt">statement_timestamp()
    AND x."occurredAt" BETWEEN since AND history_end ORDER BY x."occurredAt" DESC LIMIT 100) pp;
 END IF;
 RETURN jsonb_build_object('status','ready','scope',auth->'scope','revision',coalesce(p.revision,0),
  'mode',coalesce(p.mode,'free'),'route',coalesce(p.route,'[]'),'toleranceMeters',coalesce(p.tolerance_m,120),
  'currentState',current_state,'lastFixAt',last_fix,'activeRoute',coalesce(r.route,'[]'),'events',events,'trips',trips,'traceRoute',coalesce(trace_route,'[]'),'history',point_list);
END $t$;
REVOKE ALL ON FUNCTION scc.owner_route_watch(uuid,uuid,uuid,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.route_watch_expire() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE n integer;
BEGIN
 DELETE FROM scc.route_watch_run WHERE expires_at<=statement_timestamp();
 GET DIAGNOSTICS n=ROW_COUNT;
 DELETE FROM scc.route_watch_consent WHERE expires_at<=statement_timestamp();
 RETURN n;
END $t$;
REVOKE ALL ON FUNCTION scc.route_watch_expire() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Activation deliberately separate: no runtime execute grants and no hosted effect.
COMMIT;
