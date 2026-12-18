-- B04 disposable engineering candidate. No hosted migration slot.
BEGIN;
CREATE TABLE scc."RouteReviewProfile"(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 assignment_id uuid NOT NULL REFERENCES scc."FleetDriverAssignment"(id) ON DELETE RESTRICT,
 revision integer NOT NULL CHECK(revision>0),
 mode text NOT NULL CHECK(mode IN ('routine','free')),
 geometry jsonb NOT NULL CHECK(jsonb_typeof(geometry)='array' AND jsonb_array_length(geometry)<=8),
 created_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL,
 UNIQUE(assignment_id,revision)
);
CREATE TABLE scc."RouteReviewException"(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 profile_id uuid NOT NULL REFERENCES scc."RouteReviewProfile"(id) ON DELETE RESTRICT,
 starts_at timestamptz NOT NULL,
 ends_at timestamptz NOT NULL CHECK(ends_at>starts_at AND ends_at<=starts_at+interval '12 hours'),
 created_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT
);
CREATE TABLE scc."RouteReviewIncident"(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 profile_id uuid NOT NULL REFERENCES scc."RouteReviewProfile"(id) ON DELETE RESTRICT,
 opened_at timestamptz NOT NULL,
 last_evidence_at timestamptz NOT NULL CHECK(last_evidence_at>=opened_at),
 clear_since timestamptz,
 resolved_at timestamptz,
 expires_at timestamptz NOT NULL CHECK(expires_at>opened_at)
);
CREATE UNIQUE INDEX route_review_one_open ON scc."RouteReviewIncident"(profile_id) WHERE resolved_at IS NULL;
CREATE INDEX route_review_exception_profile ON scc."RouteReviewException"(profile_id,starts_at);
ALTER TABLE scc."RouteReviewProfile" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."RouteReviewException" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."RouteReviewIncident" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."RouteReviewProfile" OWNER TO scc_migration_login;
ALTER TABLE scc."RouteReviewException" OWNER TO scc_migration_login;
ALTER TABLE scc."RouteReviewIncident" OWNER TO scc_migration_login;
REVOKE ALL ON scc."RouteReviewProfile",scc."RouteReviewException",scc."RouteReviewIncident" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.b04_route_review(p_subject uuid,p_session uuid,p_assignment uuid,p_action text,p_body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz := clock_timestamp();
 a scc."FleetDriverAssignment"%ROWTYPE;
 u uuid;
 profile scc."RouteReviewProfile"%ROWTYPE;
 incident scc."RouteReviewIncident"%ROWTYPE;
 historical jsonb; current_visibility jsonb; exceptions jsonb;
 routes jsonb; rt jsonb; pt jsonb; mode_name text;
 from_time timestamptz; to_time timestamptz; expiration timestamptz;
 first_id uuid; second_id uuid; first_point jsonb; second_point jsonb; finding text;
BEGIN

 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT x.* INTO a FROM scc."FleetDriverAssignment" x
 JOIN scc."FleetMembership" m ON m."garageId"=x."garageId" AND m."userId"=u
   AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."FleetOrganization" org ON org."garageId"=x."garageId" AND org.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=x."periodId" AND op."vehicleId"=x."vehicleId"
   AND op."garageId"=x."ownedPeriodGarageId" AND op."startedAt"<=t AND op."endedAt" IS NULL
 JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."FleetMembership" dm ON dm.id=x."membershipId" AND dm."garageId"=x."garageId"
   AND dm."userId"=x."userId" AND dm.role='DRIVER' AND dm.status='ACTIVE' AND dm."revokedAt" IS NULL
 JOIN scc."AppUser" d ON d.id=x."userId" AND d.status='ACTIVE'
 WHERE x.id=p_assignment AND x."revokedAt" IS NULL AND x."startsAt"<=t
  AND (x."endsAt" IS NULL OR t<x."endsAt")
  AND (x."fleetUseId" IS NULL OR EXISTS (
    SELECT FROM scc."FleetVehicleUse" f WHERE f.id=x."fleetUseId" AND f."garageId"=x."garageId"
      AND f."vehicleId"=x."vehicleId" AND f."periodId"=x."periodId" AND f."revokedAt" IS NULL
      AND f."startsAt"<=t AND (f."endsAt" IS NULL OR t<f."endsAt"))) FOR SHARE OF x,m,org,op,v,dm,d;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('read','configure','exception','inputs','record')
    OR jsonb_typeof(p_body) IS DISTINCT FROM 'object' THEN RETURN '{"status":"invalid"}'; END IF;
 -- One lock for all profile revisions, exceptions and incident transitions of this assignment.
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-b04:'||p_assignment::text,0));
 t:=clock_timestamp();
 SELECT * INTO profile FROM scc."RouteReviewProfile" WHERE assignment_id=a.id ORDER BY revision DESC LIMIT 1;
 IF p_action='configure' THEN
   IF coalesce((p_body->>'expectedRevision')::integer,-1)<>coalesce(profile.revision,0) THEN RETURN '{"status":"conflict"}'; END IF;
   mode_name:=p_body->>'mode'; routes:=p_body->'routes';
   IF mode_name IS NULL OR mode_name NOT IN ('routine','free') OR jsonb_typeof(routes) IS DISTINCT FROM 'array'
     OR octet_length(routes::text)>12000 THEN RETURN '{"status":"invalid"}'; END IF;
   IF jsonb_array_length(routes)>8 OR (mode_name='free' AND jsonb_array_length(routes)<>0)
     OR (mode_name='routine' AND jsonb_array_length(routes)=0) THEN RETURN '{"status":"invalid"}'; END IF;
   FOR rt IN SELECT value FROM jsonb_array_elements(routes) LOOP
    IF jsonb_typeof(rt) IS DISTINCT FROM 'object' OR jsonb_typeof(rt->'coordinates') IS DISTINCT FROM 'array'
       OR coalesce(rt->>'id','') !~ '^[a-zA-Z0-9_-]{1,40}$'
       OR jsonb_typeof(rt->'toleranceMeters') IS DISTINCT FROM 'number'
       OR (rt->>'toleranceMeters')::numeric NOT BETWEEN 25 AND 3000
       OR rt - ARRAY['id','toleranceMeters','coordinates'] <> '{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
    IF jsonb_array_length(rt->'coordinates') NOT BETWEEN 2 AND 40 THEN RETURN '{"status":"invalid"}'; END IF;
    FOR pt IN SELECT value FROM jsonb_array_elements(rt->'coordinates') LOOP
     IF jsonb_typeof(pt) IS DISTINCT FROM 'object' OR pt - ARRAY['latitude','longitude'] <> '{}'::jsonb
       OR jsonb_typeof(pt->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(pt->'longitude') IS DISTINCT FROM 'number'
       OR (pt->>'latitude')::numeric NOT BETWEEN -80 AND 80 OR (pt->>'longitude')::numeric NOT BETWEEN -180 AND 180
     THEN RETURN '{"status":"invalid"}'; END IF;
    END LOOP;
   END LOOP;
   IF (SELECT count(DISTINCT value->>'id') FROM jsonb_array_elements(routes))<>jsonb_array_length(routes)
    THEN RETURN '{"status":"invalid"}'; END IF;
   INSERT INTO scc."RouteReviewProfile"(assignment_id,revision,mode,geometry,created_by,created_at)
     VALUES(a.id,coalesce(profile.revision,0)+1,mode_name,routes,u,t) RETURNING * INTO profile;
   RETURN jsonb_build_object('status','ready','revision',profile.revision);
 END IF;
 IF profile.id IS NULL THEN RETURN jsonb_build_object('status','ready','revision',0); END IF;
 IF p_action IN ('exception','record') AND (p_body->>'profileId')::uuid IS DISTINCT FROM profile.id
   THEN RETURN '{"status":"conflict"}'; END IF;
 IF p_action='exception' THEN
   IF profile.mode<>'routine' THEN RETURN '{"status":"invalid"}'; END IF;
   from_time:=(p_body->>'from')::timestamptz; to_time:=(p_body->>'to')::timestamptz;
   IF from_time IS NULL OR to_time IS NULL OR NOT isfinite(from_time) OR NOT isfinite(to_time)
     OR from_time<t-interval '1 minute' OR from_time>t+interval '7 days' OR to_time<=greatest(t,from_time)
     OR to_time-from_time>interval '12 hours' THEN RETURN '{"status":"invalid"}'; END IF;
   IF EXISTS(SELECT FROM scc."RouteReviewException" e WHERE e.profile_id=profile.id
     AND e.starts_at<to_time AND e.ends_at>from_time) THEN RETURN '{"status":"conflict"}'; END IF;
   IF (SELECT count(*) FROM scc."RouteReviewException" WHERE profile_id=profile.id AND ends_at>t)>=100
   THEN RETURN '{"status":"conflict"}'; END IF;
   INSERT INTO scc."RouteReviewException"(profile_id,starts_at,ends_at,created_by) VALUES(profile.id,from_time,to_time,u);
   RETURN '{"status":"ready"}';
 END IF;
 SELECT * INTO incident FROM scc."RouteReviewIncident"
  WHERE profile_id=profile.id AND resolved_at IS NULL AND expires_at>t;
 IF p_action='read' THEN
   IF incident.id IS NOT NULL AND scc.b02_android_visibility(p_subject,p_session,p_assignment)->>'authority' IS DISTINCT FROM 'active'
    THEN incident.id:=NULL; END IF;
   RETURN jsonb_build_object('status','ready','profileId',profile.id,'revision',profile.revision,'mode',profile.mode,
    'routes',profile.geometry,'openReview',CASE WHEN incident.id IS NULL THEN NULL ELSE jsonb_build_object('openedAt',incident.opened_at,'lastEvidenceAt',incident.last_evidence_at) END);
 END IF;
 IF profile.mode='free' THEN RETURN '{"status":"ready","finding":"free_mode"}'; END IF;
 -- Live review takes only currently admitted phone evidence. Completed and revoked phone
 -- history remains a separate B03 surface, never an excuse to keep alerting after Stop.
 current_visibility:=scc.b02_android_visibility(p_subject,p_session,p_assignment);
 IF current_visibility->>'authority' IS DISTINCT FROM 'active' THEN RETURN '{"status":"ready","finding":"unknown"}'; END IF;
 historical:=scc.b03_android_history(p_subject,p_session,p_assignment,t-interval '20 minutes',t+interval '1 millisecond');
 IF historical->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"ready","finding":"unknown"}'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'profileId',profile_id,
   'fromMs',(extract(epoch FROM starts_at)*1000)::bigint,'toMs',(extract(epoch FROM ends_at)*1000)::bigint)),'[]'::jsonb)
 INTO exceptions FROM scc."RouteReviewException" WHERE profile_id=profile.id AND ends_at>t-interval '20 minutes' AND starts_at<=t;
 IF p_action='inputs' THEN
   RETURN jsonb_build_object('status','ready','profile',jsonb_build_object('id',profile.id,'mode',profile.mode,'routes',profile.geometry,
     'effectiveFromMs',(extract(epoch FROM profile.created_at)*1000)::bigint,'effectiveToMs',8640000000000000),
     'exceptions',exceptions,'points',historical->'points','serverNow',t);
 END IF;
 -- Only the internal HTTP service calls record; no public request accepts proposed decisions or IDs.
 -- Recheck that both observations are currently eligible and remain the latest samples on that same source.
 finding:=p_body->>'finding'; first_id:=(p_body->>'firstId')::uuid; second_id:=(p_body->>'secondId')::uuid;
 IF finding IS NULL OR finding NOT IN ('review','within','exception','unknown') THEN RETURN '{"status":"invalid"}'; END IF;
 first_point:=current_visibility#>'{points,1}'; second_point:=current_visibility#>'{points,0}';
 IF first_id IS NULL OR second_id IS NULL OR first_point->>'id' IS DISTINCT FROM first_id::text
   OR second_point->>'id' IS DISTINCT FROM second_id::text
   OR NOT EXISTS(SELECT FROM jsonb_array_elements(historical->'points') h WHERE h->>'id'=first_id::text)
   OR NOT EXISTS(SELECT FROM jsonb_array_elements(historical->'points') h WHERE h->>'id'=second_id::text)
   THEN RETURN '{"status":"conflict"}'; END IF;
 from_time:=(first_point->>'occurredAt')::timestamptz; to_time:=(second_point->>'occurredAt')::timestamptz;
 IF to_time<=from_time OR t-to_time>interval '7 minutes' OR to_time-from_time NOT BETWEEN interval '3 minutes' AND interval '7 minutes'
   OR from_time<profile.created_at THEN RETURN '{"status":"conflict"}'; END IF;
 IF finding IN ('review','exception') THEN
  IF EXISTS(SELECT FROM scc."RouteReviewException" WHERE profile_id=profile.id AND starts_at<=from_time AND ends_at>to_time)
   THEN finding:='exception';
  ELSIF finding='exception' THEN RETURN '{"status":"conflict"}'; END IF;
 END IF;
 SELECT min("expiresAt") INTO expiration FROM scc."TelemetryObservation" WHERE id IN (first_id,second_id);
 IF expiration<=t OR expiration IS NULL THEN RETURN '{"status":"conflict"}'; END IF;
 IF incident.id IS NULL AND finding='review' THEN
   -- Old expired incident no longer occupies the partial unique index. Keep no opaque observation IDs.
   UPDATE scc."RouteReviewIncident" SET resolved_at=expires_at WHERE profile_id=profile.id AND resolved_at IS NULL AND expires_at<=t;
   INSERT INTO scc."RouteReviewIncident"(profile_id,opened_at,last_evidence_at,expires_at)
      VALUES(profile.id,to_time,to_time,least(expiration,to_time+interval '24 hours'));
 ELSIF incident.id IS NOT NULL AND to_time>incident.last_evidence_at THEN
   IF finding='within' THEN
     IF incident.clear_since IS NULL OR from_time>incident.last_evidence_at THEN incident.clear_since:=to_time; END IF;
   ELSE incident.clear_since:=NULL; END IF;
   UPDATE scc."RouteReviewIncident" SET last_evidence_at=to_time,clear_since=incident.clear_since,
     resolved_at=CASE WHEN incident.clear_since IS NOT NULL AND to_time-incident.clear_since>=interval '5 minutes' THEN to_time ELSE NULL END
     WHERE id=incident.id;
 END IF;
 RETURN jsonb_build_object('status','ready','finding',finding);
EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format OR datetime_field_overflow
  THEN RETURN '{"status":"invalid"}';
END $body$;
ALTER FUNCTION scc.b04_route_review(uuid,uuid,uuid,text,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b04_route_review(uuid,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b04_route_review(uuid,uuid,uuid,text,jsonb) TO scc_app_login;
COMMIT;