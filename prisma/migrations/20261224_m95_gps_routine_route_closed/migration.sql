BEGIN;
SET LOCAL lock_timeout='5s';
-- M95: a reviewed, observed route is separate from the old closed pilot.
-- Only routes with server-verified provenance may later be monitored.
CREATE TABLE scc.gps_routine_verified_route(
 draft_id uuid PRIMARY KEY REFERENCES scc.owner_routine_route_draft(id) ON DELETE CASCADE,
 verified_at timestamptz NOT NULL
);
ALTER TABLE scc.gps_routine_verified_route OWNER TO scc_migration_login;
ALTER TABLE scc.gps_routine_verified_route ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_routine_verified_route FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_routine_verified_private ON scc.gps_routine_verified_route FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_routine_verified_route FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Ramer-Douglas-Peucker on actual observed vertices. Never query a routing service
-- or fabricate missing sections. A complex route that exceeds the cap is refused.
CREATE FUNCTION scc.gps_routine_simplify_v1(pts jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE STRICT SET search_path=pg_catalog AS $simplify$
DECLARE n integer; a integer; b integer; i integer; best_i integer; best double precision;
 d double precision; stack_a integer[]; stack_b integer[]; keep boolean[]; top integer;
 count_keep integer:=2; pair jsonb; result jsonb:='[]';
BEGIN
 IF jsonb_typeof(pts)<>'array' THEN RETURN NULL; END IF;
 n:=jsonb_array_length(pts);
 IF n NOT BETWEEN 2 AND 3000 THEN RETURN NULL; END IF;
 keep:=array_fill(false,ARRAY[n]);keep[1]:=true;keep[n]:=true;
 stack_a:=ARRAY[1];stack_b:=ARRAY[n];top:=1;
 WHILE top>0 LOOP
  a:=stack_a[top];b:=stack_b[top];top:=top-1;
  IF b-a<=1 THEN CONTINUE;END IF;
  pair:=jsonb_build_array(pts->(a-1),pts->(b-1));
  best:=0;best_i:=NULL;
  FOR i IN a+1..b-1 LOOP
   d:=scc.route_watch_distance((pts->(i-1)->>0)::double precision,(pts->(i-1)->>1)::double precision,pair);
   IF d>best THEN best:=d;best_i:=i;END IF;
  END LOOP;
  IF best>10 THEN
   count_keep:=count_keep+1;
   IF count_keep>384 THEN RETURN NULL;END IF;
   keep[best_i]:=true;
   top:=top+1;stack_a[top]:=a;stack_b[top]:=best_i;
   top:=top+1;stack_a[top]:=best_i;stack_b[top]:=b;
  END IF;
 END LOOP;
 FOR i IN 1..n LOOP
  IF keep[i] THEN result:=result||jsonb_build_array(pts->(i-1));END IF;
 END LOOP;
 RETURN result;
END $simplify$;
ALTER FUNCTION scc.gps_routine_simplify_v1(jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_simplify_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Read through the exact existing owner-history authorization, including reporter
-- revocation and company grant cutoff. No client-supplied coordinates are trusted.
CREATE FUNCTION scc.gps_routine_observed_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_company_grant boolean,p_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $observed$
DECLARE catalog jsonb; r jsonb; page jsonb; point jsonb; selected jsonb; cursor_at timestamptz;
 snap timestamptz; start_at timestamptz; end_at timestamptz; at_time timestamptz; prior_time timestamptz;
 prior_lat double precision; prior_lon double precision; prior_acc double precision; lat double precision;
 lon double precision; acc double precision; dist double precision; travel double precision:=0;
 pts jsonb:='[]'; shape jsonb; n integer; i integer;
BEGIN
 IF p_key IS NULL OR p_key !~ '^[a-f0-9]{64}$' THEN RETURN '{"status":"invalid"}';END IF;
 catalog:=scc.gps_edge_owner_history_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,NULL,NULL,NULL);
 IF catalog->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}';END IF;
 SELECT value INTO selected FROM jsonb_array_elements(catalog->'rounds') WHERE value->>'roundKey'=p_key;
 IF selected IS NULL OR selected->>'state' IS DISTINCT FROM 'stopped' OR selected->>'partial' IS DISTINCT FROM 'false' OR selected->>'edge' IS DISTINCT FROM 'true' THEN
  RETURN '{"status":"trip_incomplete"}';
 END IF;
 snap:=(catalog->>'snapshotAt')::timestamptz;start_at:=(selected->>'startedAt')::timestamptz;end_at:=(selected->>'endedAt')::timestamptz;
 FOR i IN 1..6 LOOP
  page:=scc.gps_edge_owner_history_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,p_key,cursor_at,snap);
  IF page->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}';END IF;
  FOR point IN SELECT value FROM jsonb_array_elements(page->'points') LOOP
   at_time:=(point->>'occurredAt')::timestamptz;acc:=(point->>'accuracyMeters')::double precision;
   lat:=(point->>'latitude')::double precision;lon:=(point->>'longitude')::double precision;
   IF acc NOT BETWEEN 1 AND 30 OR lat NOT BETWEEN -80 AND 80 THEN CONTINUE;END IF;
   IF prior_time IS NULL THEN
    IF at_time-start_at>interval '180 seconds' THEN RETURN '{"status":"trip_incomplete"}';END IF;
   ELSE
    IF at_time<=prior_time OR at_time-prior_time>interval '180 seconds' THEN RETURN '{"status":"trip_incomplete"}';END IF;
    dist:=scc.gps_mission_distance_v1(prior_lat,prior_lon,lat,lon);
    IF greatest(0,dist-prior_acc-acc)/extract(epoch FROM at_time-prior_time)>100 THEN RETURN '{"status":"trip_incomplete"}';END IF;
    travel:=travel+greatest(0,dist-prior_acc-acc);
   END IF;
   pts:=pts||jsonb_build_array(jsonb_build_array(lat,lon));
   prior_time:=at_time;prior_lat:=lat;prior_lon:=lon;prior_acc:=acc;
  END LOOP;
  IF NOT (page->>'hasMore')::boolean THEN EXIT;END IF;
  cursor_at:=(page->>'nextAfter')::timestamptz;
  IF i=6 THEN RETURN '{"status":"trip_incomplete"}';END IF;
 END LOOP;
 n:=jsonb_array_length(pts);
 IF n<3 OR travel<100 OR prior_time IS NULL OR end_at-prior_time>interval '180 seconds' THEN RETURN '{"status":"trip_incomplete"}';END IF;
 shape:=scc.gps_routine_simplify_v1(pts);
 IF shape IS NULL THEN RETURN '{"status":"route_too_complex"}';END IF;
 RETURN jsonb_build_object('status','ready','scope',catalog->'scope','alignment',shape,'startedAt',selected->>'startedAt',
  'endedAt',selected->>'endedAt','pointCount',n,'shapeChecksum',encode(sha256(convert_to(shape::text,'UTF8')),'hex'));
END $observed$;
ALTER FUNCTION scc.gps_routine_observed_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_observed_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_routine_route_owner_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_company_grant boolean,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $owner$
DECLARE authorized jsonb; preview jsonb; name_value text; r scc.owner_routine_route_draft%ROWTYPE;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' THEN RETURN '{"status":"invalid"}';END IF;
 authorized:=scc.gps_edge_owner_history_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,NULL,NULL,NULL);
 IF authorized->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}';END IF;
 IF p_input='{"action":"list"}'::jsonb THEN
  RETURN jsonb_build_object('status','ready','scope',authorized->'scope','routes',(
   SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'alignment',d.alignment,'createdAt',d.created_at) ORDER BY d.created_at DESC,d.id),'[]')
   FROM scc.owner_routine_route_draft d JOIN scc.gps_routine_verified_route v ON v.draft_id=d.id
   WHERE d.vehicle_id=p_vehicle AND d.period_id=p_period));
 END IF;
 IF p_input->>'action'='preview' AND (SELECT count(*) FROM jsonb_object_keys(p_input))=2 THEN
  RETURN scc.gps_routine_observed_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,p_input->>'roundKey');
 END IF;
 IF p_input->>'action' IS DISTINCT FROM 'save' OR (SELECT count(*) FROM jsonb_object_keys(p_input))<>4 OR
    jsonb_typeof(p_input->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_input->'shapeChecksum') IS DISTINCT FROM 'string' THEN
  RETURN '{"status":"invalid"}';END IF;
 name_value:=btrim(p_input->>'name');
 IF length(name_value) NOT BETWEEN 1 AND 80 OR name_value~'[[:cntrl:]]' THEN RETURN '{"status":"invalid"}';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-gps-routine:'||p_period::text,0));
 preview:=scc.gps_routine_observed_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,p_input->>'roundKey');
 IF preview->>'status' IS DISTINCT FROM 'ready' THEN RETURN preview;END IF;
 IF preview->>'shapeChecksum' IS DISTINCT FROM p_input->>'shapeChecksum' THEN RETURN '{"status":"conflict"}';END IF;
 IF (SELECT count(*) FROM scc.gps_routine_verified_route x JOIN scc.owner_routine_route_draft d ON d.id=x.draft_id WHERE d.vehicle_id=p_vehicle AND d.period_id=p_period)>=20 THEN
  RETURN '{"status":"route_limit"}';END IF;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count)
 VALUES(p_vehicle,p_period,name_value,preview->'alignment',(preview->>'startedAt')::timestamptz,(preview->>'endedAt')::timestamptz,0)
 ON CONFLICT DO NOTHING RETURNING * INTO r;
 IF r.id IS NULL THEN RETURN '{"status":"name_exists"}';END IF;
 INSERT INTO scc.gps_routine_verified_route VALUES(r.id,clock_timestamp());
 RETURN jsonb_build_object('status','ready','scope',authorized->'scope','savedRoute',jsonb_build_object('id',r.id,'name',r.name,'alignment',r.alignment));
END $owner$;
ALTER FUNCTION scc.gps_routine_route_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_route_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- A single planned route per ownership period; only verified routes are selectable.
CREATE TABLE scc.gps_routine_policy(
 period_id uuid PRIMARY KEY REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 draft_id uuid REFERENCES scc.gps_routine_verified_route(draft_id) ON DELETE RESTRICT,
 tolerance_m integer NOT NULL CHECK(tolerance_m BETWEEN 50 AND 3000),
 revision uuid NOT NULL DEFAULT gen_random_uuid()
);
CREATE TABLE scc.gps_routine_share(
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 revision uuid NOT NULL,
 draft_id uuid REFERENCES scc.gps_routine_verified_route(draft_id) ON DELETE RESTRICT,
 tolerance_m integer NOT NULL CHECK(tolerance_m BETWEEN 50 AND 3000),
 consented_at timestamptz NOT NULL,
 last_at timestamptz, outside_since timestamptz, outside_count integer NOT NULL DEFAULT 0,
 inside_since timestamptz, inside_count integer NOT NULL DEFAULT 0,
 alerted boolean NOT NULL DEFAULT false
);
CREATE TABLE scc.gps_routine_notice(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 share_id uuid NOT NULL REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 draft_id uuid NOT NULL REFERENCES scc.gps_routine_verified_route(draft_id) ON DELETE RESTRICT,
 observed_at timestamptz NOT NULL, outside_since timestamptz NOT NULL,
 distance_m integer NOT NULL CHECK(distance_m>=0), tolerance_m integer NOT NULL,
 UNIQUE(share_id,outside_since)
);
CREATE TABLE scc.gps_routine_notice_ack(
 notice_id uuid NOT NULL REFERENCES scc.gps_routine_notice(id) ON DELETE CASCADE,
 user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 acknowledged_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY(notice_id,user_id)
);
DO $rls$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['gps_routine_policy','gps_routine_share','gps_routine_notice','gps_routine_notice_ack'] LOOP
  EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',t);
  EXECUTE format('ALTER TABLE scc.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('ALTER TABLE scc.%I FORCE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE POLICY private_migration ON scc.%I FOR ALL TO scc_migration_login USING(true) WITH CHECK(true)',t);
  EXECUTE format('REVOKE ALL ON scc.%I FROM PUBLIC,anon,authenticated,service_role,scc_app_login',t);
 END LOOP;
END $rls$;

-- Owner may select or disable. Changing the policy ends the old snapshot;
-- no existing session acquires monitoring permission, even on replayed start.
CREATE FUNCTION scc.gps_routine_policy_owner_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_company_grant boolean,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $policy$
DECLARE auth jsonb; cfg scc.gps_routine_policy%ROWTYPE; wanted uuid; tol integer; owner_id uuid; notice_id_value uuid; notices jsonb;
BEGIN
 auth:=scc.gps_edge_owner_history_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,NULL,NULL,NULL);
 IF auth->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}';END IF;
 SELECT id INTO owner_id FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF p_input->>'action'='set' THEN
  IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(p_input))<>3 OR
   NOT p_input ?& ARRAY['routeId','toleranceMeters','action'] OR jsonb_typeof(p_input->'toleranceMeters') IS DISTINCT FROM 'number' OR
   p_input->>'toleranceMeters' !~ '^[0-9]{2,4}$' THEN RETURN '{"status":"invalid"}';END IF;
  tol:=(p_input->>'toleranceMeters')::integer;
  IF tol NOT BETWEEN 50 AND 3000 THEN RETURN '{"status":"invalid"}';END IF;
  IF p_input->'routeId' IS DISTINCT FROM 'null'::jsonb THEN
   IF p_input->>'routeId' IS NULL OR p_input->>'routeId' !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' THEN RETURN '{"status":"invalid"}';END IF;
   wanted:=(p_input->>'routeId')::uuid;
   IF NOT EXISTS(SELECT FROM scc.gps_routine_verified_route q JOIN scc.owner_routine_route_draft d ON d.id=q.draft_id
    WHERE q.draft_id=wanted AND d.vehicle_id=p_vehicle AND d.period_id=p_period) THEN RETURN '{"status":"denied"}';END IF;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-gps-routine:'||p_period::text,0));
  auth:=scc.gps_edge_owner_history_v1(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind,p_company_grant,NULL,NULL,NULL);
  IF auth->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.gps_routine_policy AS old(period_id,draft_id,tolerance_m) VALUES(p_period,wanted,tol)
  ON CONFLICT(period_id) DO UPDATE SET draft_id=excluded.draft_id,tolerance_m=excluded.tolerance_m,revision=gen_random_uuid()
   WHERE (old.draft_id,old.tolerance_m) IS DISTINCT FROM (excluded.draft_id,excluded.tolerance_m);
 ELSIF p_input->>'action'='ack' THEN
  IF (SELECT count(*) FROM jsonb_object_keys(p_input))<>2 OR coalesce(p_input->>'noticeId','') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' THEN RETURN '{"status":"invalid"}';END IF;
  notice_id_value:=(p_input->>'noticeId')::uuid;
  -- A notice is visible only when its original share remains authorized in the existing history catalogue.
  IF NOT EXISTS(SELECT FROM scc.gps_routine_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
   WHERE n.id=notice_id_value AND h."periodId"=p_period AND h."vehicleId"=p_vehicle
   AND EXISTS(SELECT FROM jsonb_array_elements(auth->'rounds') q WHERE q->>'roundKey'=encode(sha256(convert_to(p_session::text||':'||h.id::text||':'||p_vehicle::text,'UTF8')),'hex'))) THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.gps_routine_notice_ack(notice_id,user_id) VALUES(notice_id_value,owner_id) ON CONFLICT DO NOTHING;
 ELSIF p_input IS DISTINCT FROM '{"action":"get"}'::jsonb THEN RETURN '{"status":"invalid"}';END IF;
 SELECT * INTO cfg FROM scc.gps_routine_policy WHERE period_id=p_period;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."observedAt" DESC),'[]') INTO notices FROM (
  SELECT n.id,d.name "routeName",n.observed_at "observedAt",n.distance_m "distanceMeters",n.tolerance_m "toleranceMeters",
   a.acknowledged_at "acknowledgedAt"
  FROM scc.gps_routine_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
  JOIN scc.owner_routine_route_draft d ON d.id=n.draft_id
  LEFT JOIN scc.gps_routine_notice_ack a ON a.notice_id=n.id AND a.user_id=owner_id
  WHERE h."periodId"=p_period AND h."vehicleId"=p_vehicle
   AND EXISTS(SELECT FROM jsonb_array_elements(auth->'rounds') q WHERE q->>'roundKey'=encode(sha256(convert_to(p_session::text||':'||h.id::text||':'||p_vehicle::text,'UTF8')),'hex'))
  ORDER BY n.observed_at DESC LIMIT 20) q;
 RETURN jsonb_build_object('status','ready','scope',auth->'scope','routeId',cfg.draft_id,'toleranceMeters',coalesce(cfg.tolerance_m,200),'notices',notices);
END $policy$;
ALTER FUNCTION scc.gps_routine_policy_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_policy_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_routine_start_v1(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $start$
DECLARE r jsonb; existed boolean; cfg scc.gps_routine_policy%ROWTYPE;
BEGIN
 IF p_payload->>'routineNoticePolicy' IS DISTINCT FROM 'ROUTINE_ROUTE_V1' THEN RETURN '{"status":"denied"}';END IF;
 -- Lock order matches the existing edge start.
 PERFORM 1 FROM scc."DurableAndroidDevice" WHERE id=p_device AND "credentialDigest"=p_digest AND "revokedAt" IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 existed:=EXISTS(SELECT FROM scc."PersonalLocationShare" WHERE id=p_share);
 r:=scc.gps_edge_start_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,p_payload-'routineNoticePolicy');
 IF r->>'status' IS DISTINCT FROM 'ready' OR existed THEN RETURN r;END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-gps-routine:'||p_period::text,0));
 SELECT * INTO cfg FROM scc.gps_routine_policy WHERE period_id=p_period AND draft_id IS NOT NULL;
 IF FOUND THEN
  INSERT INTO scc.gps_routine_share(share_id,revision,draft_id,tolerance_m,consented_at)
  VALUES(p_share,cfg.revision,cfg.draft_id,cfg.tolerance_m,clock_timestamp()) ON CONFLICT DO NOTHING;
 END IF;
 RETURN r;
END $start$;
ALTER FUNCTION scc.gps_routine_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Separate trigger; only a novel accepted point on an explicitly consented share
-- can qualify. Unknown/gap breaks proof, not the alert latch. No raw retention change.
CREATE FUNCTION scc.gps_routine_after_fix_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fix$
DECLARE h scc."PersonalLocationShare"%ROWTYPE; e scc.gps_routine_share%ROWTYPE;
 cfg scc.gps_routine_policy%ROWTYPE; shape jsonb; dist double precision; acc double precision:=NEW."accuracyMeters";
 at_time timestamptz:=NEW."occurredAt"; state text;
BEGIN
 IF NOT EXISTS(SELECT FROM scc.gps_routine_share WHERE share_id=NEW."shareId") THEN RETURN NEW; END IF;
 BEGIN
  SELECT * INTO h FROM scc."PersonalLocationShare" WHERE id=NEW."shareId";
  IF h."stoppedAt" IS NOT NULL OR h."endsAt"<=NEW."receivedAt" OR at_time<h."startedAt" THEN RETURN NEW;END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-gps-routine:'||h."periodId"::text,0));
  SELECT * INTO e FROM scc.gps_routine_share WHERE share_id=h.id FOR UPDATE;
  SELECT * INTO cfg FROM scc.gps_routine_policy WHERE period_id=h."periodId";
  IF cfg.draft_id IS NULL OR cfg.revision IS DISTINCT FROM e.revision OR at_time<e.consented_at OR (e.last_at IS NOT NULL AND at_time<=e.last_at) THEN RETURN NEW;END IF;
  IF e.last_at IS NULL OR at_time-e.last_at>interval '60 seconds' THEN
   e.outside_since:=NULL;e.outside_count:=0;e.inside_since:=NULL;e.inside_count:=0;
  END IF;
  IF acc BETWEEN 1 AND 30 AND NEW."receivedAt"-at_time BETWEEN interval '0 seconds' AND interval '90 seconds' THEN
   SELECT alignment INTO shape FROM scc.owner_routine_route_draft WHERE id=e.draft_id AND period_id=h."periodId" AND vehicle_id=h."vehicleId";
   dist:=scc.route_watch_distance(NEW.latitude,NEW.longitude,shape);
   IF dist-acc>e.tolerance_m THEN state:='outside';
   ELSIF dist+acc<=e.tolerance_m THEN state:='inside';END IF;
  END IF;
  IF state='outside' THEN
   e.inside_since:=NULL;e.inside_count:=0;
   IF NOT e.alerted THEN
    e.outside_since:=coalesce(e.outside_since,at_time);e.outside_count:=e.outside_count+1;
    IF e.outside_count>=3 AND at_time-e.outside_since>=interval '30 seconds' THEN
     INSERT INTO scc.gps_routine_notice(share_id,draft_id,observed_at,outside_since,distance_m,tolerance_m)
     VALUES(h.id,e.draft_id,at_time,e.outside_since,round(dist)::integer,e.tolerance_m) ON CONFLICT DO NOTHING;
     e.alerted:=true;
    END IF;
   END IF;
  ELSIF state='inside' THEN
   e.outside_since:=NULL;e.outside_count:=0;
   IF e.alerted THEN
    e.inside_since:=coalesce(e.inside_since,at_time);e.inside_count:=e.inside_count+1;
    IF e.inside_count>=3 AND at_time-e.inside_since>=interval '30 seconds' THEN e.alerted:=false;e.inside_since:=NULL;e.inside_count:=0;END IF;
   END IF;
  ELSE
   e.outside_since:=NULL;e.outside_count:=0;e.inside_since:=NULL;e.inside_count:=0;
  END IF;
  UPDATE scc.gps_routine_share SET last_at=at_time,outside_since=e.outside_since,outside_count=e.outside_count,
   inside_since=e.inside_since,inside_count=e.inside_count,alerted=e.alerted WHERE share_id=h.id;
 EXCEPTION WHEN OTHERS THEN
  -- A route-only fault must not prevent normal GPS, speed or stationary storage.
  RAISE WARNING 'SCC routine route processing failed: %',SQLSTATE;
 END;
 RETURN NEW;
END $fix$;
ALTER FUNCTION scc.gps_routine_after_fix_v1() OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_after_fix_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER scc_routine_after_accepted_fix AFTER INSERT ON scc."PersonalLocationPoint" FOR EACH ROW EXECUTE FUNCTION scc.gps_routine_after_fix_v1();
-- Offer monitoring only to a just-claimed, authenticated start request with a configured route.
CREATE FUNCTION scc.gps_routine_claim_offer_v1(p_request uuid,p_device uuid,p_digest text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $offer$
 SELECT EXISTS(
  SELECT FROM (
   SELECT id,device_id,vehicle_id,period_id,action,expires_at,consumed_at FROM scc.home_share_request
   UNION ALL
   SELECT id,device_id,vehicle_id,period_id,action,expires_at,consumed_at FROM scc.home_share_company_grant_request
  ) r JOIN scc."DurableAndroidDevice" d ON d.id=r.device_id
  JOIN scc.gps_routine_policy p ON p.period_id=r.period_id AND p.draft_id IS NOT NULL
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=r.period_id AND o."vehicleId"=r.vehicle_id AND o."endedAt" IS NULL
  WHERE r.id=p_request AND d.id=p_device AND d."credentialDigest"=p_digest AND d."revokedAt" IS NULL
   AND d."expiresAt">statement_timestamp() AND r.action='start' AND r.expires_at>statement_timestamp()
   AND r.consumed_at BETWEEN statement_timestamp()-interval '30 seconds' AND statement_timestamp()
 );
$offer$;
ALTER FUNCTION scc.gps_routine_claim_offer_v1(uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_claim_offer_v1(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Alert visibility and delivery are owner-only. Re-check exact reporter and grant
-- before every delivery, not just when the event was generated.
CREATE FUNCTION scc.gps_routine_notice_visible_v1(p_user uuid,p_notice uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $scope$
 SELECT EXISTS(
 SELECT FROM scc.gps_routine_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 JOIN scc."Garage" g ON g.id=h."garageId"
 JOIN scc."AppUser" u ON u.id=p_user AND u.status='ACTIVE'
 JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND f.status='ACTIVE'
 WHERE n.id=p_notice AND n.observed_at>=statement_timestamp()-interval '7 days'
 AND ((g.kind='PERSONAL' AND scc.stationary_owner_scope(u.id,h."vehicleId",h."periodId",g.id,'PERSONAL')
  AND ((h."guestInvitationId" IS NULL AND h."userId"=u.id) OR (h."guestAudienceOwnerId"=u.id AND EXISTS(
   SELECT FROM scc.b09_personal_drive_invitation i WHERE i.id=h."guestInvitationId" AND i.owner_id=u.id AND i.invitee_id=h."userId" AND i.revoked_at IS NULL AND i.period_id=h."periodId"
   AND n.observed_at<coalesce(i.ends_at,'infinity'::timestamptz)))))
 OR (g.kind='ORGANIZATION' AND scc.stationary_owner_scope(u.id,h."vehicleId",h."periodId",f.id,'COMPANY') AND (
  EXISTS(SELECT FROM scc."FleetMembership" m WHERE m.id=h."companyOwnerMembershipId" AND m."garageId"=g.id AND m."userId"=h."userId" AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)
  OR EXISTS(SELECT FROM scc."FleetDriverAssignment" a JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m.status='ACTIVE' AND m.role='DRIVER' AND m."revokedAt" IS NULL
    WHERE a.id=h."companyDriverAssignmentId" AND a."userId"=h."userId" AND a."periodId"=h."periodId" AND a."revokedAt" IS NULL AND n.observed_at<coalesce(a."endsAt",'infinity'::timestamptz))
  OR EXISTS(SELECT FROM scc.company_vehicle_driver_grant cg WHERE cg.id=h."companyVehicleDriverGrantId" AND cg.organization_id=f.id AND cg.recipient_id=h."userId"
    AND cg.period_id=h."periodId" AND cg.accepted_at IS NOT NULL AND cg.closed_at IS NULL AND n.observed_at<coalesce(cg.ends_at,'infinity'::timestamptz))
  )))
 );
$scope$;
ALTER FUNCTION scc.gps_routine_notice_visible_v1(uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_notice_visible_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_routine_inbox_v1(p_subject uuid,p_session uuid,p_notice uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $inbox$
DECLARE u uuid; ack_at timestamptz; events jsonb;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_notice IS NOT NULL THEN
  IF NOT scc.gps_routine_notice_visible_v1(u,p_notice) THEN RETURN '{"status":"denied"}';END IF;
  INSERT INTO scc.gps_routine_notice_ack(notice_id,user_id) VALUES(p_notice,u) ON CONFLICT DO NOTHING;
  SELECT acknowledged_at INTO ack_at FROM scc.gps_routine_notice_ack WHERE notice_id=p_notice AND user_id=u;
  RETURN jsonb_build_object('status','ready','noticeId',p_notice,'noticeKind','off_route','acknowledgedAt',to_char(ack_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."observedAt" DESC),'[]') INTO events FROM (
  SELECT n.id,'off_route' kind,left(coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")) ,''),'รถของคุณ')||' · '||d.name,100) label,to_char(n.observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') "observedAt",
   n.distance_m "distanceMeters",n.tolerance_m "toleranceMeters",
   to_char(a.acknowledged_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') "acknowledgedAt"
  FROM scc.gps_routine_notice n JOIN scc.owner_routine_route_draft d ON d.id=n.draft_id
  JOIN scc."PersonalLocationShare" h ON h.id=n.share_id JOIN scc."Vehicle" v ON v.id=h."vehicleId"
  LEFT JOIN scc.gps_routine_notice_ack a ON a.notice_id=n.id AND a.user_id=u
  WHERE n.observed_at>=statement_timestamp()-interval '7 days' AND (
   EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=h."garageId" AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)
   OR EXISTS(SELECT FROM scc."FleetMembership" m WHERE m."garageId"=h."garageId" AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
  AND scc.gps_routine_notice_visible_v1(u,n.id)
  ORDER BY n.observed_at DESC LIMIT 20) q;
 RETURN jsonb_build_object('status','ready','events',events);
END $inbox$;
ALTER FUNCTION scc.gps_routine_inbox_v1(uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_inbox_v1(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX gps_routine_notice_recent ON scc.gps_routine_notice(observed_at DESC);
CREATE INDEX gps_routine_notice_share_recent ON scc.gps_routine_notice(share_id,observed_at DESC);
CREATE TABLE scc.gps_routine_push_sub(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 endpoint text NOT NULL UNIQUE CHECK(length(endpoint)<=2048),vapid_key text NOT NULL CHECK(length(vapid_key)=87),
 revoked_at timestamptz,created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE scc.gps_routine_push_delivery(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),notice_id uuid NOT NULL REFERENCES scc.gps_routine_notice(id) ON DELETE CASCADE,
 subscription_id uuid NOT NULL REFERENCES scc.gps_routine_push_sub(id) ON DELETE CASCADE,
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','claimed','accepted','retry','expired','rejected')),
 attempts smallint NOT NULL DEFAULT 0,claim_until timestamptz,
 UNIQUE(notice_id,subscription_id)
);

ALTER TABLE scc.gps_routine_push_sub OWNER TO scc_migration_login;
ALTER TABLE scc.gps_routine_push_delivery OWNER TO scc_migration_login;
ALTER TABLE scc.gps_routine_push_sub ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_routine_push_delivery ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_routine_push_sub FORCE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_routine_push_delivery FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_routine_sub_private ON scc.gps_routine_push_sub FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY gps_routine_delivery_private ON scc.gps_routine_push_delivery FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_routine_push_sub,scc.gps_routine_push_delivery FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_routine_notice_owner_v1(p_user uuid,p_notice uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $owner$
 SELECT EXISTS(SELECT FROM scc.gps_routine_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 JOIN scc.gps_routine_share e ON e.share_id=h.id
 JOIN scc.gps_routine_policy cfg ON cfg.period_id=h."periodId" AND cfg.revision=e.revision AND cfg.draft_id=e.draft_id
 WHERE n.id=p_notice AND n.observed_at>=statement_timestamp()-interval '3 minutes' AND h."stoppedAt" IS NULL AND h."endsAt">statement_timestamp()
 AND NOT EXISTS(SELECT FROM scc.gps_routine_notice_ack a WHERE a.notice_id=n.id AND a.user_id=p_user)
 AND scc.gps_routine_notice_visible_v1(p_user,p_notice));
$owner$;
ALTER FUNCTION scc.gps_routine_notice_owner_v1(uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_notice_owner_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_routine_push_owner_v1(p_subject uuid,p_session uuid,p_action text,p_endpoint text,p_key text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $push$
DECLARE u uuid;sub scc.gps_routine_push_sub%ROWTYPE;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','register','revoke') OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$'
 OR (p_action<>'status' AND p_endpoint IS NULL) OR (p_endpoint IS NOT NULL AND (length(p_endpoint)>2048 OR p_endpoint !~ '^https://(fcm[.]googleapis[.]com/fcm/send/|updates[.]push[.]services[.]mozilla[.]com/wpush/v2/|web[.]push[.]apple[.]com/)[A-Za-z0-9_:/.-]+$'))
 THEN RETURN '{"status":"invalid"}';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-routine-sub:'||u::text,0));
 IF p_endpoint IS NOT NULL THEN SELECT * INTO sub FROM scc.gps_routine_push_sub WHERE endpoint=p_endpoint FOR UPDATE;END IF;
 IF p_action='register' THEN
  IF sub.id IS NOT NULL AND sub.user_id<>u AND sub.revoked_at IS NULL THEN RETURN '{"status":"conflict"}';END IF;
  IF (sub.id IS NULL OR sub.user_id<>u OR sub.revoked_at IS NOT NULL) AND
    (SELECT count(*) FROM scc.gps_routine_push_sub WHERE user_id=u AND revoked_at IS NULL)>=3 THEN RETURN '{"status":"conflict"}';END IF;
  IF sub.id IS NOT NULL AND sub.user_id<>u THEN DELETE FROM scc.gps_routine_push_sub WHERE id=sub.id;END IF;
  INSERT INTO scc.gps_routine_push_sub(user_id,endpoint,vapid_key) VALUES(u,p_endpoint,p_key)
   ON CONFLICT(endpoint) DO UPDATE SET vapid_key=excluded.vapid_key,revoked_at=NULL WHERE scc.gps_routine_push_sub.user_id=u;
 ELSIF p_action='revoke' THEN
  UPDATE scc.gps_routine_push_sub SET revoked_at=clock_timestamp() WHERE endpoint=p_endpoint AND user_id=u;
 END IF;
 RETURN jsonb_build_object('status','ready','registered',EXISTS(SELECT FROM scc.gps_routine_push_sub WHERE user_id=u AND endpoint=p_endpoint AND vapid_key=p_key AND revoked_at IS NULL));
END $push$;
ALTER FUNCTION scc.gps_routine_push_owner_v1(uuid,uuid,text,text,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_push_owner_v1(uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Invoked only after an authorized accepted GPS batch with a recent incident, not on a global timer.
CREATE FUNCTION scc.gps_routine_push_claim_v1(p_share uuid,p_key text) RETURNS TABLE(ticket uuid)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $claim$
BEGIN
 IF p_key IS NULL OR p_key !~ '^[a-zA-Z0-9_-]{87}$' THEN RETURN;END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('scc-routine-deliver:'||p_share::text,0)) THEN RETURN;END IF;
 INSERT INTO scc.gps_routine_push_delivery(notice_id,subscription_id)
 SELECT n.id,s.id FROM scc.gps_routine_notice n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
 JOIN scc."Garage" g ON g.id=h."garageId"
 JOIN scc.gps_routine_push_sub s ON s.revoked_at IS NULL AND s.vapid_key=p_key AND
   ((g.kind='PERSONAL' AND (s.user_id=h."userId" OR s.user_id=h."guestAudienceOwnerId"))
    OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetMembership" m WHERE m."garageId"=g.id AND m."userId"=s.user_id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)))
 WHERE n.share_id=p_share AND n.observed_at>=statement_timestamp()-interval '3 minutes'
 AND scc.gps_routine_notice_owner_v1(s.user_id,n.id) ON CONFLICT DO NOTHING;
 RETURN QUERY WITH chosen AS (
  SELECT d.id FROM scc.gps_routine_push_delivery d JOIN scc.gps_routine_notice n ON n.id=d.notice_id
  JOIN scc.gps_routine_push_sub s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
  WHERE n.share_id=p_share AND n.observed_at>=statement_timestamp()-interval '3 minutes' AND d.attempts<2
  AND (d.status IN ('pending','retry') OR (d.status='claimed' AND d.claim_until<statement_timestamp()))
  AND scc.gps_routine_notice_owner_v1(s.user_id,n.id)
  ORDER BY n.observed_at,d.id LIMIT 6 FOR UPDATE OF d SKIP LOCKED
 ) UPDATE scc.gps_routine_push_delivery d SET status='claimed',attempts=d.attempts+1,claim_until=statement_timestamp()+interval '30 seconds'
 FROM chosen c WHERE d.id=c.id RETURNING d.id;
END $claim$;
ALTER FUNCTION scc.gps_routine_push_claim_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_push_claim_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_routine_push_recheck_v1(p_ticket uuid,p_key text) RETURNS text
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $recheck$
 SELECT s.endpoint FROM scc.gps_routine_push_delivery d JOIN scc.gps_routine_push_sub s ON s.id=d.subscription_id AND s.revoked_at IS NULL AND s.vapid_key=p_key
 WHERE d.id=p_ticket AND d.status='claimed' AND d.claim_until>=statement_timestamp()
 AND scc.gps_routine_notice_owner_v1(s.user_id,d.notice_id);
$recheck$;
ALTER FUNCTION scc.gps_routine_push_recheck_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_push_recheck_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_routine_push_finish_v1(p_ticket uuid,p_outcome text) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $finish$
DECLARE sid uuid;
BEGIN
 IF p_outcome IS NULL OR p_outcome NOT IN ('accepted','retry','expired','rejected') THEN RETURN;END IF;
 UPDATE scc.gps_routine_push_delivery SET status=p_outcome,claim_until=NULL WHERE id=p_ticket AND status='claimed' RETURNING subscription_id INTO sid;
 IF p_outcome='expired' AND sid IS NOT NULL THEN UPDATE scc.gps_routine_push_sub SET revoked_at=clock_timestamp() WHERE id=sid;END IF;
END $finish$;
ALTER FUNCTION scc.gps_routine_push_finish_v1(uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_push_finish_v1(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Preserve both prior batch wrappers; only flag newly accepted recent route alerts.
CREATE FUNCTION scc.gps_routine_batch_v1(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb,p_speed boolean,p_stop_push boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE r jsonb;
BEGIN
 IF p_stop_push THEN r:=scc.gps_mission_batch_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,p_payload,p_speed);
 ELSIF p_speed THEN r:=scc.gps_speed_batch_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,p_payload);
 ELSE r:=scc.gps_edge_batch_v1(p_kind,p_device,p_digest,p_share,p_vehicle,p_period,p_scope,p_payload);END IF;
 IF r->>'status'='ready' AND coalesce((r->>'accepted')::int,0)>0 THEN
  BEGIN
   IF EXISTS(SELECT FROM scc.gps_routine_notice WHERE share_id=p_share AND observed_at>=statement_timestamp()-interval '3 minutes') THEN r:=r||'{"routinePushPending":true}'::jsonb;END IF;
  EXCEPTION WHEN OTHERS THEN RAISE LOG 'Routine alert delivery unavailable';END;
 END IF;
 RETURN r;
END $batch$;
ALTER FUNCTION scc.gps_routine_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb,boolean,boolean) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb,boolean,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;