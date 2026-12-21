-- Preserve the M57 owner scope, ACL and closed watcher; only increase the road shape budget.
CREATE OR REPLACE FUNCTION scc.owner_route_watch(p_sub uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_input jsonb)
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
