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
ALTER TABLE scc.route_watch_incident ADD COLUMN detected_at timestamptz NOT NULL DEFAULT clock_timestamp();
CREATE INDEX route_watch_incident_detected ON scc.route_watch_incident(detected_at DESC);
CREATE TABLE scc.route_watch_subscription (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 subject uuid NOT NULL, session_id uuid NOT NULL,
 endpoint text NOT NULL UNIQUE CHECK (length(endpoint) BETWEEN 15 AND 2048),
 opted_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX route_watch_subscription_subject ON scc.route_watch_subscription(subject);
CREATE TABLE scc.route_watch_delivery (
 incident uuid REFERENCES scc.route_watch_incident(id) ON DELETE CASCADE,
 subscription uuid REFERENCES scc.route_watch_subscription(id) ON DELETE CASCADE,
 ticket uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 attempt smallint NOT NULL CHECK (attempt BETWEEN 1 AND 3),
 state text NOT NULL CHECK (state IN ('leased','retry','accepted','rejected')),
 due timestamptz NOT NULL,
 PRIMARY KEY (incident,subscription)
);
ALTER TABLE scc.route_watch_subscription ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.route_watch_delivery ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.route_watch_subscription,scc.route_watch_delivery FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE VIEW scc.route_watch_push_context WITH (security_invoker = true) AS
 SELECT i.id incident,i.opened_at,i.detected_at,sh."startedAt" share_start,sh."vehicleId" vehicle,sh."periodId" period,
  CASE g.kind WHEN 'PERSONAL' THEN 'PERSONAL' ELSE 'COMPANY' END AS kind,
  coalesce(f.id,g.id) scope,
  coalesce(nullif(trim(v.nickname),''),nullif(trim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'') AS label
 FROM scc.route_watch_incident i JOIN scc.route_watch_consent c ON c.share_id=i.share_id
 JOIN scc."PersonalLocationShare" sh ON sh.id=i.share_id
 JOIN scc."Garage" g ON g.id=sh."garageId"
 JOIN scc."Vehicle" v ON v.id=sh."vehicleId"
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND g.kind='ORGANIZATION' AND f.status='ACTIVE'
 WHERE sh."stoppedAt" IS NULL AND sh."endsAt">statement_timestamp() AND c.expires_at>statement_timestamp()
 AND (g.kind='PERSONAL' OR f.id IS NOT NULL);
REVOKE ALL ON scc.route_watch_push_context FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_authorized(p_sub uuid,p_session uuid,x scc.route_watch_push_context)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT coalesce(a->>'status'='ready' AND a->>'sharingState'='sharing'
   AND (a->>'startedAt')::timestamptz=x.share_start,false)
 FROM (SELECT CASE x.kind WHEN 'PERSONAL' THEN scc.b09_personal_owner_guest_location(p_sub,p_session,x.vehicle,x.period,x.scope)
 ELSE scc.b09_company_owner_location(p_sub,p_session,x.vehicle,x.period,x.scope) END a) q;
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_authorized(uuid,uuid,scc.route_watch_push_context) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_owner(p_sub uuid,p_session uuid,p_action text,p_endpoint text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE has_owner boolean; existing boolean;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_sub,p_session),false)
   OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE "authSubject"=p_sub AND status='ACTIVE')
  THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='revoke' THEN
  DELETE FROM scc.route_watch_subscription WHERE endpoint=p_endpoint AND subject=p_sub;
  RETURN '{"status":"ready","registered":false}';
 END IF;
 SELECT EXISTS(
  SELECT 1 FROM scc."AppUser" u JOIN scc."GarageMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   JOIN scc."Garage" g ON g.id=m."garageId" AND g.kind='PERSONAL'
   JOIN scc."Vehicle" v ON v."garageId"=g.id AND v.status='ACTIVE'
   WHERE u."authSubject"=p_sub
  UNION ALL
  SELECT 1 FROM scc."AppUser" u JOIN scc."FleetMembership" m ON m."userId"=u.id
   AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   JOIN scc."FleetOrganization" f ON f."garageId"=m."garageId" AND f.status='ACTIVE'
   JOIN scc."Vehicle" v ON v."garageId"=f."garageId" AND v.status='ACTIVE'
   WHERE u."authSubject"=p_sub) INTO has_owner;
 IF NOT has_owner THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='inbox' THEN
  RETURN jsonb_build_object('status','ready','events',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',x.incident,'openedAt',x.opened_at,'vehicleId',x.vehicle,
     'periodId',x.period,'scopeId',x.scope,'kind',x.kind,'label',left(x.label,100)) ORDER BY x.detected_at DESC)
   FROM (SELECT * FROM scc.route_watch_push_context c
    WHERE c.detected_at>statement_timestamp()-interval '24 hours' AND scc.route_watch_push_authorized(p_sub,p_session,c)
    ORDER BY c.detected_at DESC LIMIT 20) x),'[]'::jsonb));
 END IF;
 IF p_action='register' THEN
  -- Serialize per account to bound active installations. Never transfer an endpoint to another account.
  PERFORM 1 FROM scc."AppUser" WHERE "authSubject"=p_sub FOR UPDATE;
  IF p_endpoint IS NULL OR p_endpoint !~ '^https://' THEN RETURN '{"status":"invalid"}'; END IF;
  IF NOT EXISTS(SELECT 1 FROM scc.route_watch_subscription WHERE subject=p_sub AND endpoint=p_endpoint)
    AND (SELECT count(*) FROM scc.route_watch_subscription WHERE subject=p_sub)>=8
  THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.route_watch_subscription(subject,session_id,endpoint) VALUES(p_sub,p_session,p_endpoint)
   ON CONFLICT(endpoint) DO UPDATE SET session_id=excluded.session_id,
   opted_at=CASE WHEN scc.route_watch_subscription.session_id=excluded.session_id THEN scc.route_watch_subscription.opted_at ELSE clock_timestamp() END
   WHERE scc.route_watch_subscription.subject=excluded.subject;
  IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
 ELSIF p_action IS DISTINCT FROM 'status' THEN RETURN '{"status":"invalid"}';
 END IF;
 SELECT EXISTS(SELECT 1 FROM scc.route_watch_subscription WHERE subject=p_sub AND endpoint=p_endpoint
   AND coalesce(scc_auth_private.is_live_session(subject,session_id),false)) INTO existing;
 RETURN jsonb_build_object('status','ready','registered',existing);
END $f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_owner(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_claim() RETURNS TABLE(ticket uuid,endpoint text)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH eligible AS MATERIALIZED (
 SELECT x.incident,b.id subscription
 FROM scc.route_watch_push_context x
 JOIN scc.route_watch_subscription b ON b.opted_at<=x.detected_at
 LEFT JOIN scc.route_watch_delivery d ON d.incident=x.incident AND d.subscription=b.id
 WHERE x.detected_at>statement_timestamp()-interval '5 minutes'
 AND (d.incident IS NULL OR (d.state IN ('leased','retry') AND d.attempt<3 AND d.due<=statement_timestamp()))
 AND scc.route_watch_push_authorized(b.subject,b.session_id,x)
 ORDER BY x.detected_at,b.id LIMIT 10
 ), claimed AS (
 INSERT INTO scc.route_watch_delivery AS d(incident,subscription,attempt,state,due)
 SELECT e.incident,e.subscription,1,'leased',statement_timestamp()+interval '45 seconds' FROM eligible e
 ON CONFLICT ON CONSTRAINT route_watch_delivery_pkey DO UPDATE SET ticket=gen_random_uuid(),attempt=d.attempt+1,state='leased',
 due=statement_timestamp()+interval '45 seconds'
 WHERE d.state IN ('leased','retry') AND d.attempt<3 AND d.due<=statement_timestamp()
 RETURNING d.ticket,d.subscription
 )
 SELECT c.ticket,b.endpoint FROM claimed c JOIN scc.route_watch_subscription b ON b.id=c.subscription;
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_claim() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_recheck(p_ticket uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT b.endpoint FROM scc.route_watch_delivery d JOIN scc.route_watch_subscription b ON b.id=d.subscription
 JOIN scc.route_watch_push_context x ON x.incident=d.incident
 WHERE d.ticket=p_ticket AND d.state='leased' AND d.due>statement_timestamp() AND b.opted_at<=x.detected_at
 AND x.detected_at>statement_timestamp()-interval '5 minutes'
 AND scc.route_watch_push_authorized(b.subject,b.session_id,x);
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_recheck(uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_finish(p_ticket uuid,p_state text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF p_state='expired' THEN
  DELETE FROM scc.route_watch_subscription b USING scc.route_watch_delivery d
   WHERE d.ticket=p_ticket AND d.subscription=b.id AND d.state='leased' AND d.due>statement_timestamp();
 ELSIF p_state IN ('accepted','retry','rejected') THEN
  UPDATE scc.route_watch_delivery SET state=p_state,due=statement_timestamp()+interval '30 seconds'
   WHERE ticket=p_ticket AND state='leased' AND due>statement_timestamp();
 END IF;
END $f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_finish(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."PersonalLocationPoint" DISABLE TRIGGER route_watch_after_accepted_fix;
COMMIT;
