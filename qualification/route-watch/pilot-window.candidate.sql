-- Candidate only: install with all feature gates closed and no lease.
BEGIN;
CREATE TABLE scc.route_watch_pilot_window (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 owner_subject uuid NOT NULL,
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id),
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id),
 scope_id uuid NOT NULL REFERENCES scc."Garage"(id),
 device_id uuid NOT NULL REFERENCES scc."DurableAndroidDevice"(id),
 starts_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz,
 CHECK(expires_at>starts_at AND expires_at<=starts_at+interval '30 minutes')
);
ALTER TABLE scc.route_watch_pilot_window ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.route_watch_pilot_window FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TABLE scc.route_watch_pilot_profile (
 LIKE scc.route_watch_profile INCLUDING DEFAULTS INCLUDING CONSTRAINTS,
 pilot_window_id uuid NOT NULL,
 PRIMARY KEY(pilot_window_id,vehicle_id,period_id)
);
ALTER TABLE scc.route_watch_pilot_profile ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.route_watch_pilot_profile FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc.route_watch_consent ADD COLUMN pilot_window_id uuid;
ALTER TABLE scc.route_watch_subscription ADD COLUMN pilot_window_id uuid;
CREATE UNIQUE INDEX route_watch_one_pilot_receiver ON scc.route_watch_subscription(pilot_window_id) WHERE pilot_window_id IS NOT NULL;
CREATE FUNCTION scc.route_watch_pilot_live(p_id uuid) RETURNS boolean
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $p$
 SELECT EXISTS(
   SELECT 1 FROM scc.route_watch_pilot_window w
   JOIN scc."VehicleOwnershipPeriod" p ON p.id=w.period_id AND p."vehicleId"=w.vehicle_id
    AND p."garageId"=w.scope_id AND p."endedAt" IS NULL
   JOIN scc."Garage" g ON g.id=w.scope_id AND g.kind='PERSONAL'
   JOIN scc."DurableAndroidDevice" d ON d.id=w.device_id AND d."revokedAt" IS NULL
   JOIN scc."AppUser" u ON u.id=d."userId" AND u."authSubject"=w.owner_subject AND u.status='ACTIVE'
   JOIN scc."GarageMembership" m ON m."userId"=u.id AND m."garageId"=g.id
      AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   WHERE w.id=p_id AND w.revoked_at IS NULL AND w.starts_at<=clock_timestamp() AND w.expires_at>clock_timestamp()
 );
$p$;
REVOKE ALL ON FUNCTION scc.route_watch_pilot_live(uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE OR REPLACE FUNCTION scc.route_watch_start(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE active_window uuid; result jsonb; clean jsonb; t timestamptz(3):=clock_timestamp();
BEGIN
 IF p_payload->>'watchPolicy' IS DISTINCT FROM 'OWNER_WATCH_V1' OR p_kind NOT IN ('personal','company','personal-guest') THEN RETURN '{"status":"denied"}'; END IF;
 SELECT p.id INTO active_window FROM scc.route_watch_pilot_window p
  JOIN scc."DurableAndroidDevice" d ON d.id=p.device_id AND d."revokedAt" IS NULL
  JOIN scc."AppUser" u ON u.id=d."userId" AND u."authSubject"=p.owner_subject AND u.status='ACTIVE'
  WHERE p_kind='personal' AND p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.scope_id=p_scope
    AND p.device_id=p_device AND scc.route_watch_pilot_live(p.id);
 IF active_window IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 clean:=p_payload-'watchPolicy';
 result:=CASE p_kind WHEN 'personal' THEN scc.b09_personal_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean)
   WHEN 'company' THEN scc.b09_company_phone_location_for_vehicle(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean)
   ELSE scc.b09_personal_guest_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean) END;
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RETURN result;END IF;
 INSERT INTO scc.route_watch_consent(share_id,consented_at,expires_at,pilot_window_id)
 SELECT s.id,greatest(t,s."startedAt"),s."endsAt"+interval '24 hours',active_window FROM scc."PersonalLocationShare" s
 WHERE s.id=p_share AND s."deviceId"=p_device AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."stoppedAt" IS NULL
 ON CONFLICT DO NOTHING;
 IF FOUND THEN
  INSERT INTO scc.route_watch_run(share_id,profile_revision,route,tolerance_m,expires_at)
  SELECT s.id,p.revision,p.route,p.tolerance_m,s."endsAt"+interval '24 hours'
  FROM scc."PersonalLocationShare" s JOIN scc.route_watch_pilot_profile p ON p.vehicle_id=s."vehicleId" AND p.period_id=s."periodId"
  WHERE s.id=p_share AND p.mode='routine' AND p.pilot_window_id=active_window;
 END IF;
 RETURN result;
END $t$;

CREATE OR REPLACE FUNCTION scc.route_watch_on_fix() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE r scc.route_watch_run%ROWTYPE; d double precision; c text:='uncertain'; seq boolean:=false; out_state text:='insufficient'; opened timestamptz;
BEGIN
 SELECT * INTO r FROM scc.route_watch_run WHERE share_id=NEW."shareId" AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM scc.route_watch_consent WHERE share_id=NEW."shareId" AND NEW."occurredAt">=consented_at
  AND scc.route_watch_pilot_live(pilot_window_id))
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

CREATE OR REPLACE FUNCTION scc.owner_route_watch(p_sub uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE active_window uuid; auth jsonb; p scc.route_watch_pilot_profile%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; r scc.route_watch_run%ROWTYPE;
 op text; wanted integer; mode2 text; points jsonb; tolerance integer; last_lat numeric; last_lng numeric; lat numeric; lng numeric; z jsonb;
 gps_state text; current_state text; since timestamptz; last_fix timestamptz; events jsonb:='[]'; point_list jsonb:='[]';
 trips jsonb:='[]'; selected_trip uuid; trace_route jsonb:='[]'; history_end timestamptz;
BEGIN
 IF p_input IS NULL OR jsonb_typeof(p_input)<>'object' OR NOT coalesce(scc_auth_private.is_live_session(p_sub,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT w.id INTO active_window FROM scc.route_watch_pilot_window w
 WHERE p_kind='PERSONAL' AND w.owner_subject=p_sub AND w.vehicle_id=p_vehicle AND w.period_id=p_period
   AND w.scope_id=p_scope AND scc.route_watch_pilot_live(w.id);
 IF active_window IS NULL THEN RETURN '{"status":"denied"}'; END IF;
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
  SELECT * INTO p FROM scc.route_watch_pilot_profile WHERE vehicle_id=p_vehicle AND period_id=p_period AND pilot_window_id=active_window FOR UPDATE;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) k WHERE k NOT IN ('action','revision','mode','route','toleranceMeters'))
   OR coalesce(p_input->>'revision','') !~ '^(0|[1-9][0-9]{0,8})$'
   OR coalesce(p_input->>'toleranceMeters','') !~ '^[1-9][0-9]{1,3}$'
   OR jsonb_typeof(p_input->'route') IS DISTINCT FROM 'array' THEN RETURN '{"status":"invalid"}';END IF;
  wanted:=(p_input->>'revision')::int; mode2:=p_input->>'mode'; points:=p_input->'route';tolerance:=(p_input->>'toleranceMeters')::int;
  IF mode2 IS NULL OR mode2 NOT IN ('routine','free') OR tolerance NOT BETWEEN 25 AND 3000
   OR (mode2='routine' AND jsonb_array_length(points) NOT BETWEEN 2 AND 384) OR (mode2='free' AND points<>'[]'::jsonb)
  THEN RETURN '{"status":"invalid"}';END IF;
  FOR z IN SELECT value FROM jsonb_array_elements(points) LOOP
   IF jsonb_typeof(z) IS DISTINCT FROM 'array' OR jsonb_array_length(z)<>2 OR jsonb_typeof(z->0)<>'number' OR jsonb_typeof(z->1)<>'number' THEN RETURN '{"status":"invalid"}';END IF;
   lat:=(z->>0)::numeric;lng:=(z->>1)::numeric;
   IF abs(lat)>80 OR abs(lng)>180 OR (last_lat IS NOT NULL AND (abs(lat-last_lat)>.1 OR least(abs(lng-last_lng),360-abs(lng-last_lng))>.1))
   THEN RETURN '{"status":"invalid"}';END IF;
   last_lat:=lat;last_lng:=lng;
  END LOOP;
  IF coalesce(p.revision,0)<>wanted OR wanted>=999999999 THEN RETURN '{"status":"conflict"}';END IF;
  INSERT INTO scc.route_watch_pilot_profile(vehicle_id,period_id,revision,mode,route,tolerance_m,pilot_window_id)
   VALUES(p_vehicle,p_period,wanted+1,mode2,points,tolerance,active_window)
  ON CONFLICT(pilot_window_id,vehicle_id,period_id) DO UPDATE SET revision=excluded.revision,mode=excluded.mode,route=excluded.route,tolerance_m=excluded.tolerance_m,pilot_window_id=excluded.pilot_window_id,updated_at=statement_timestamp()
  RETURNING * INTO p;
 ELSE
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) k WHERE k<>'action' AND (op<>'history' OR k<>'tripId')) THEN RETURN '{"status":"invalid"}'; END IF;
  IF p_input ? 'tripId' AND coalesce(p_input->>'tripId','') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' THEN RETURN '{"status":"invalid"}';END IF;
  selected_trip:=(p_input->>'tripId')::uuid;
  SELECT * INTO p FROM scc.route_watch_pilot_profile WHERE vehicle_id=p_vehicle AND period_id=p_period AND pilot_window_id=active_window;
 END IF;
 gps_state:=auth->>'sharingState';
 current_state:='not_sharing';
 IF gps_state='sharing' THEN
  -- Do not use a point/history from another session even when its vehicle matches.
  SELECT sh.* INTO s FROM scc."PersonalLocationShare" sh
   WHERE sh."vehicleId"=p_vehicle AND sh."periodId"=p_period AND sh."stoppedAt" IS NULL
    AND sh."startedAt"=(auth->>'startedAt')::timestamptz AND sh."endsAt">clock_timestamp();
  IF FOUND THEN
   SELECT consented_at INTO since FROM scc.route_watch_consent WHERE share_id=s.id AND expires_at>clock_timestamp() AND pilot_window_id=active_window;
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
  WHERE h."vehicleId"=p_vehicle AND h."periodId"=p_period AND c.expires_at>clock_timestamp() AND c.pilot_window_id=active_window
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

CREATE OR REPLACE VIEW scc.route_watch_push_context WITH (security_invoker = true) AS
 SELECT i.id incident,i.opened_at,i.detected_at,sh."startedAt" share_start,sh."vehicleId" vehicle,sh."periodId" period,
  CASE g.kind WHEN 'PERSONAL' THEN 'PERSONAL' ELSE 'COMPANY' END AS kind,
  coalesce(f.id,g.id) scope,
  coalesce(nullif(trim(v.nickname),''),nullif(trim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'') AS label,c.pilot_window_id
 FROM scc.route_watch_incident i JOIN scc.route_watch_consent c ON c.share_id=i.share_id
 JOIN scc."PersonalLocationShare" sh ON sh.id=i.share_id
 JOIN scc."Garage" g ON g.id=sh."garageId"
 JOIN scc."Vehicle" v ON v.id=sh."vehicleId"
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND g.kind='ORGANIZATION' AND f.status='ACTIVE'
 WHERE scc.route_watch_pilot_live(c.pilot_window_id) AND sh."stoppedAt" IS NULL AND sh."endsAt">statement_timestamp() AND c.expires_at>statement_timestamp()
 AND (g.kind='PERSONAL' OR f.id IS NOT NULL);

CREATE OR REPLACE FUNCTION scc.route_watch_push_authorized(p_sub uuid,p_session uuid,x scc.route_watch_push_context)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT EXISTS(SELECT 1 FROM scc.route_watch_pilot_window w
 WHERE w.id=x.pilot_window_id AND w.owner_subject=p_sub AND w.vehicle_id=x.vehicle
 AND w.period_id=x.period AND w.scope_id=x.scope AND x.kind='PERSONAL' AND scc.route_watch_pilot_live(w.id))
 AND coalesce(a->>'status'='ready' AND a->>'sharingState'='sharing'
   AND (a->>'startedAt')::timestamptz=x.share_start,false)
 FROM (SELECT CASE x.kind WHEN 'PERSONAL' THEN scc.b09_personal_owner_guest_location(p_sub,p_session,x.vehicle,x.period,x.scope)
 ELSE scc.b09_company_owner_location(p_sub,p_session,x.vehicle,x.period,x.scope) END a) q;
$f$;

CREATE OR REPLACE FUNCTION scc.route_watch_push_owner(p_sub uuid,p_session uuid,p_action text,p_endpoint text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE active_window uuid; has_owner boolean; existing boolean;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_sub,p_session),false)
   OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE "authSubject"=p_sub AND status='ACTIVE')
  THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='revoke' THEN
  DELETE FROM scc.route_watch_subscription WHERE endpoint=p_endpoint AND subject=p_sub;
  RETURN '{"status":"ready","registered":false}';
 END IF;
 SELECT w.id INTO active_window FROM scc.route_watch_pilot_window w
 WHERE w.owner_subject=p_sub AND scc.route_watch_pilot_live(w.id) FOR UPDATE;
 IF active_window IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 SELECT EXISTS(
  SELECT 1 FROM scc."AppUser" u JOIN scc."GarageMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   JOIN scc."Garage" g ON g.id=m."garageId" AND g.kind='PERSONAL'
   JOIN scc."Vehicle" v ON v."garageId"=g.id AND v.status='ACTIVE'
   WHERE u."authSubject"=p_sub AND EXISTS(SELECT 1 FROM scc.route_watch_pilot_window w
    WHERE w.id=active_window AND v.id=w.vehicle_id AND g.id=w.scope_id)) INTO has_owner;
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
  IF EXISTS(SELECT 1 FROM scc.route_watch_subscription WHERE pilot_window_id=active_window AND endpoint<>p_endpoint)
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.route_watch_subscription(subject,session_id,endpoint,pilot_window_id) VALUES(p_sub,p_session,p_endpoint,active_window)
   ON CONFLICT(endpoint) DO UPDATE SET session_id=excluded.session_id,pilot_window_id=excluded.pilot_window_id,
   opted_at=CASE WHEN scc.route_watch_subscription.session_id=excluded.session_id AND route_watch_subscription.pilot_window_id=active_window THEN scc.route_watch_subscription.opted_at ELSE clock_timestamp() END
   WHERE scc.route_watch_subscription.subject=excluded.subject;
  IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
 ELSIF p_action IS DISTINCT FROM 'status' THEN RETURN '{"status":"invalid"}';
 END IF;
 SELECT EXISTS(SELECT 1 FROM scc.route_watch_subscription WHERE subject=p_sub AND endpoint=p_endpoint AND pilot_window_id=active_window
   AND coalesce(scc_auth_private.is_live_session(subject,session_id),false)) INTO existing;
 RETURN jsonb_build_object('status','ready','registered',existing);
END $f$;

CREATE OR REPLACE FUNCTION scc.route_watch_push_claim() RETURNS TABLE(ticket uuid,endpoint text)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH eligible AS MATERIALIZED (
 SELECT x.incident,b.id subscription
 FROM scc.route_watch_push_context x
 JOIN scc.route_watch_subscription b ON b.pilot_window_id=x.pilot_window_id AND b.opted_at<=x.detected_at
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

CREATE OR REPLACE FUNCTION scc.route_watch_push_recheck(p_ticket uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT b.endpoint FROM scc.route_watch_delivery d JOIN scc.route_watch_subscription b ON b.id=d.subscription
 JOIN scc.route_watch_push_context x ON x.incident=d.incident AND b.pilot_window_id=x.pilot_window_id
 WHERE d.ticket=p_ticket AND d.state='leased' AND d.due>statement_timestamp() AND b.opted_at<=x.detected_at
 AND x.detected_at>statement_timestamp()-interval '5 minutes'
 AND scc.route_watch_push_authorized(b.subject,b.session_id,x);
$f$;

-- CREATE OR REPLACE preserved all original ACLs. No execute grant or trigger enablement.
COMMIT;
