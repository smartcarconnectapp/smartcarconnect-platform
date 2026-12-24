BEGIN;
-- Closed until separately authorized API activation; legacy ingestion functions unchanged.
-- Same transaction invokes existing permit RPC, retaining its device/vehicle/admission locks.
-- Each opted-in share records versioned consent; never upgrade an existing legacy share.
CREATE TABLE scc.gps_edge_share_consent (
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 consented_at timestamptz NOT NULL, version integer NOT NULL CHECK(version=1)
);
ALTER TABLE scc.gps_edge_share_consent ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_edge_share_consent FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_edge_consent_migration ON scc.gps_edge_share_consent FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_edge_share_consent FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_edge_start_v1(
 p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $start$
DECLARE result jsonb; clean jsonb;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('personal','personal-guest','company','company-grant') OR p_device IS NULL
  OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_scope IS NULL OR p_digest IS NULL OR
  p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
  OR p_payload->'archiveConsent' IS DISTINCT FROM 'true'::jsonb THEN RETURN '{"status":"denied"}'; END IF;
 clean:=p_payload-'archiveConsent';
 PERFORM 1 FROM scc."DurableAndroidDevice" d WHERE d.id=p_device AND d."credentialDigest"=p_digest AND d."revokedAt" IS NULL
 AND d."enrolledAt"<=clock_timestamp() AND d."expiresAt">clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationShare" WHERE id=p_share) AND
 NOT EXISTS(SELECT 1 FROM scc.gps_edge_share_consent WHERE share_id=p_share)
 THEN RETURN '{"status":"conflict"}'; END IF;
 CASE p_kind
 WHEN 'personal' THEN result:=scc.b09_personal_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean);
 WHEN 'personal-guest' THEN result:=scc.b09_personal_guest_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean);
 WHEN 'company' THEN result:=scc.b09_company_phone_location_for_vehicle(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean);
 WHEN 'company-grant' THEN result:=scc.b09_company_phone_location_grant_compatible(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,clean);
 END CASE;
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RETURN result; END IF;
 INSERT INTO scc.gps_edge_share_consent(share_id,consented_at,version) VALUES(p_share,clock_timestamp(),1) ON CONFLICT DO NOTHING;
 RETURN result;
END $start$;
REVOKE ALL ON FUNCTION scc.gps_edge_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_edge_batch_v1(
 p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE permit jsonb; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 t timestamptz; until_at timestamptz; item jsonb; normalized jsonb:='[]'; ids jsonb:='[]'; n int; added int:=0;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); previous timestamptz;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('personal','personal-guest','company','company-grant') OR
 p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_scope IS NULL OR
 p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_payload))<>1 OR jsonb_typeof(p_payload->'events') IS DISTINCT FROM 'array'
 THEN RETURN '{"status":"invalid"}'; END IF;
 n:=jsonb_array_length(p_payload->'events');
 IF n NOT BETWEEN 1 AND 16 THEN RETURN '{"status":"invalid"}'; END IF;
 CASE p_kind
 WHEN 'personal' THEN permit:=scc.b09_personal_phone_location(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'personal-guest' THEN permit:=scc.b09_personal_guest_phone_location(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'company' THEN permit:=scc.b09_company_phone_location_for_vehicle(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'company-grant' THEN permit:=scc.b09_company_phone_location_grant_compatible(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 END CASE;
 IF permit->>'status' IS DISTINCT FROM 'ready' OR permit->>'sharingState' IS DISTINCT FROM 'sharing'
 THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp(); until_at:=(permit->>'endsAt')::timestamptz;
 SELECT * INTO s FROM scc."PersonalLocationShare" WHERE id=p_share AND "deviceId"=p_device AND "vehicleId"=p_vehicle AND "periodId"=p_period;
 IF NOT FOUND OR s."stoppedAt" IS NOT NULL OR until_at IS NULL OR t>=least(until_at,s."endsAt") THEN RETURN '{"status":"denied"}'; END IF;
 IF NOT EXISTS(SELECT 1 FROM scc.gps_edge_share_consent WHERE share_id=p_share AND version=1) OR EXISTS(SELECT 1 FROM scc.route_watch_consent WHERE share_id=p_share) THEN RETURN '{"status":"denied"}'; END IF;
 -- Validate all, including exact normalized replay; no writes until every sample qualified.
 FOR item IN SELECT value FROM jsonb_array_elements(p_payload->'events') LOOP
   IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN RETURN '{"status":"invalid"}'; END IF;
   IF (SELECT count(*) FROM jsonb_object_keys(item))<>5 OR NOT item ?& ARRAY['eventId','occurredAt','latitude','longitude','accuracyMeters']
    OR jsonb_typeof(item->'eventId') IS DISTINCT FROM 'string' OR item->>'eventId' !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
    OR jsonb_typeof(item->'occurredAt') IS DISTINCT FROM 'string' OR item->>'occurredAt' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
    OR jsonb_typeof(item->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(item->'longitude') IS DISTINCT FROM 'number'
    OR jsonb_typeof(item->'accuracyMeters') IS DISTINCT FROM 'number'
    THEN RETURN '{"status":"invalid"}'; END IF;
   evt:=(item->>'eventId')::uuid; occurred:=(item->>'occurredAt')::timestamptz;
   IF occurred<s."startedAt" OR occurred>t OR t-occurred>interval '10 minutes' OR occurred>=least(until_at,s."endsAt")
    THEN RETURN '{"status":"denied"}'; END IF;
   IF (item->>'latitude')::numeric NOT BETWEEN -90 AND 90 OR (item->>'longitude')::numeric NOT BETWEEN -180 AND 180
    OR (item->>'accuracyMeters')::numeric NOT BETWEEN 0 AND 10000 THEN RETURN '{"status":"invalid"}'; END IF;
   IF ids ? evt::text THEN RETURN '{"status":"invalid"}'; END IF;
   -- Time ordered per batch; 12s floor allows only bounded jitter around 15s cadence.
   IF previous IS NOT NULL AND occurred-previous<interval '12 seconds' THEN RETURN '{"status":"rate_limited"}'; END IF;
   previous:=occurred; ids:=ids||jsonb_build_array(evt);
   lat:=(item->>'latitude')::numeric; lng:=(item->>'longitude')::numeric; acc:=(item->>'accuracyMeters')::numeric;
   SELECT * INTO old FROM scc."PersonalLocationPoint" WHERE "shareId"=p_share AND "eventId"=evt;
   IF FOUND THEN
    IF (old."occurredAt",old.latitude,old.longitude,old."accuracyMeters") IS DISTINCT FROM (occurred,lat,lng,acc)
     THEN RETURN '{"status":"conflict"}'; END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=p_share AND q."occurredAt">occurred-interval '12 seconds' AND q."occurredAt"<occurred+interval '12 seconds')
     THEN RETURN '{"status":"rate_limited"}'; END IF;
    normalized:=normalized||jsonb_build_array(jsonb_build_object('eventId',evt,'occurredAt',occurred,'latitude',lat,'longitude',lng,'accuracyMeters',acc));
    added:=added+1;
   END IF;
 END LOOP;
 -- A new batch cannot flood writes by rapidly slicing the backlog; exact replays remain safe.
 IF added>0 AND EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=p_share AND q."receivedAt">t-interval '10 seconds')
 THEN RETURN '{"status":"rate_limited"}'; END IF;
 IF clock_timestamp()>=least(until_at,s."endsAt") THEN RETURN '{"status":"denied"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT p_share,(x->>'eventId')::uuid,(x->>'occurredAt')::timestamptz,t,t+interval '24 hours',
 (x->>'latitude')::numeric,(x->>'longitude')::numeric,(x->>'accuracyMeters')::numeric FROM jsonb_array_elements(normalized) x;
 RETURN jsonb_build_object('status','ready','eventIds',ids,'accepted',added,'replayed',n-added);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN '{"status":"invalid"}';
END $batch$;
REVOKE ALL ON FUNCTION scc.gps_edge_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Closed DB function: future authorized publication may grant only runtime execute through controlled release.
-- Closed, session-bound round catalogue and bounded keyset pages. Legacy 24h visibility remains;
-- opted-in edge shares have 7d server visibility, still within existing raw retention.
CREATE FUNCTION scc.gps_edge_owner_history_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,
 p_company_grant boolean,p_round_key text,p_after timestamptz,p_snapshot timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $history$
WITH instant AS (SELECT statement_timestamp() AS t),
owner_scope AS MATERIALIZED (
 SELECT v.id vehicle_id,g.id garage_id,o.id period_id,u.id owner_id
 FROM scc."AppUser" u
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=v."garageId"
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
 CROSS JOIN instant n
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
 AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 AND o."endedAt" IS NULL AND o."startedAt"<=n.t
 AND ((p_kind='PERSONAL' AND g.kind='PERSONAL' AND g.id=p_scope AND EXISTS(
   SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id
     AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL))
  OR (p_kind='COMPANY' AND g.kind='ORGANIZATION' AND EXISTS(
   SELECT 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId"
   WHERE f.id=p_scope AND f."garageId"=g.id AND f.status='ACTIVE' AND m."userId"=u.id
     AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL)))
),
authorized_shares AS MATERIALIZED (
 SELECT h.id,h."startedAt",h."endsAt",h."stoppedAt",least(h."endsAt",h."stoppedAt",i.ends_at,a."endsAt",cg.ends_at,cg.closed_at,d."expiresAt",n.t) AS end_at,
  n.t-CASE WHEN ec.share_id IS NOT NULL THEN interval '168 hours' ELSE interval '24 hours' END AS lower_bound,
  (ec.share_id IS NOT NULL) AS edge,
  least(cg.ends_at,cg.closed_at) AS company_grant_cutoff
 FROM owner_scope s
 JOIN scc."PersonalLocationShare" h ON h."vehicleId"=s.vehicle_id AND h."periodId"=s.period_id AND h."garageId"=s.garage_id
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL AND d."enrolledAt"<=h."startedAt"
 JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
 LEFT JOIN scc.b09_personal_drive_invitation i ON i.id=h."guestInvitationId" AND i.owner_id=s.owner_id
  AND i.invitee_id=h."userId" AND i.vehicle_id=s.vehicle_id AND i.period_id=s.period_id AND i.garage_id=s.garage_id
  AND i.revoked_at IS NULL AND i.accepted_at<=h."startedAt" AND i.starts_at<=h."startedAt"
  AND (i.ends_at IS NULL OR h."startedAt"<i.ends_at)
 LEFT JOIN scc."FleetDriverAssignment" a ON a.id=h."companyDriverAssignmentId" AND a."userId"=h."userId"
  AND a."vehicleId"=s.vehicle_id AND a."periodId"=s.period_id AND a."garageId"=s.garage_id
  AND a."ownedPeriodGarageId"=s.garage_id AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
  AND a."startsAt"<=h."startedAt" AND (a."endsAt" IS NULL OR h."startedAt"<a."endsAt")
 LEFT JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=s.garage_id AND m."userId"=h."userId"
  AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=h."startedAt"
 LEFT JOIN scc."FleetMembership" om ON om.id=h."companyOwnerMembershipId" AND om."garageId"=s.garage_id AND om."userId"=h."userId"
  AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL AND om."joinedAt"<=h."startedAt"
 LEFT JOIN scc."FleetOrganization" co ON co.id=p_scope AND co."garageId"=s.garage_id AND co.status='ACTIVE' AND p_kind='COMPANY'
 LEFT JOIN scc.company_vehicle_driver_grant cg ON p_company_grant IS TRUE AND cg.id=h."companyVehicleDriverGrantId" AND cg.organization_id=co.id
  AND cg.recipient_id=h."userId" AND cg.vehicle_id=h."vehicleId" AND cg.period_id=h."periodId"
  AND cg.accepted_at IS NOT NULL AND cg.accepted_at<=h."startedAt"
  AND (cg.ends_at IS NULL OR h."startedAt"<cg.ends_at) AND (cg.closed_at IS NULL OR h."startedAt"<cg.closed_at)
 LEFT JOIN scc.gps_edge_share_consent ec ON ec.share_id=h.id
 CROSS JOIN instant n
 WHERE h."startedAt"<=n.t AND least(h."endsAt",h."stoppedAt",cg.ends_at,cg.closed_at)>n.t-CASE WHEN ec.share_id IS NOT NULL THEN interval '168 hours' ELSE interval '24 hours' END
 AND ((p_kind='PERSONAL' AND h."companyDriverAssignmentId" IS NULL AND h."companyOwnerMembershipId" IS NULL AND h."companyVehicleDriverGrantId" IS NULL
   AND ((h."userId"=s.owner_id AND h."guestInvitationId" IS NULL) OR i.id IS NOT NULL))
  OR (p_kind='COMPANY' AND h."guestInvitationId" IS NULL AND num_nonnulls(m.id,om.id,cg.id)=1))
),
eligible_rounds AS MATERIALIZED (
 SELECT a.*,encode(sha256(convert_to(p_session::text||':'||a.id::text||':'||p_vehicle::text,'UTF8')),'hex') AS round_key
 FROM authorized_shares a WHERE a."startedAt"<=coalesce(p_snapshot,date_trunc('milliseconds',statement_timestamp()))
),
chosen AS MATERIALIZED (SELECT * FROM eligible_rounds WHERE round_key=p_round_key),
page AS MATERIALIZED (
 SELECT q.* FROM chosen s JOIN scc."PersonalLocationPoint" q ON q."shareId"=s.id CROSS JOIN instant n
 WHERE (s.edge OR q."expiresAt">n.t) AND q."occurredAt">=s.lower_bound AND q."receivedAt">=n.t-interval '168 hours'
 AND (s.company_grant_cutoff IS NULL OR (q."occurredAt"<s.company_grant_cutoff AND q."receivedAt"<s.company_grant_cutoff))
 AND q."occurredAt">=s."startedAt" AND q."occurredAt"<=s.end_at AND q."occurredAt"<=q."receivedAt"
 AND q."receivedAt"<=coalesce(p_snapshot,date_trunc('milliseconds',n.t)) AND (p_after IS NULL OR q."occurredAt">p_after)
 ORDER BY q."occurredAt",q."receivedAt",q."eventId" LIMIT 501
),
catalog AS MATERIALIZED (SELECT * FROM eligible_rounds WHERE p_after IS NULL OR "startedAt"<p_after ORDER BY "startedAt" DESC,id DESC LIMIT 101),
ordered AS (SELECT q.*,lag(q."occurredAt") OVER(ORDER BY q."occurredAt",q."receivedAt",q."eventId") prior_time FROM page q ORDER BY q."occurredAt",q."receivedAt",q."eventId" LIMIT 500)
SELECT CASE WHEN (SELECT count(*) FROM owner_scope)<>1 THEN '{"status":"denied"}'::jsonb
 WHEN p_snapshot IS NOT NULL AND (p_snapshot>statement_timestamp() OR p_snapshot<statement_timestamp()-interval '15 minutes') THEN '{"status":"invalid"}'::jsonb
 WHEN p_round_key IS NOT NULL AND (p_round_key !~ '^[a-f0-9]{64}$' OR (SELECT count(*) FROM chosen)<>1) THEN '{"status":"denied"}'::jsonb
 ELSE jsonb_build_object('status','ready','scope',jsonb_build_object('kind',p_kind,'vehicleId',p_vehicle,'periodId',p_period,'scopeId',p_scope),
 'snapshotAt',to_char(coalesce(p_snapshot,date_trunc('milliseconds',statement_timestamp())) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'rounds',CASE WHEN p_round_key IS NULL THEN coalesce((SELECT jsonb_agg(jsonb_build_object(
   'roundKey',r.round_key,'startedAt',to_char(r."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'endedAt',CASE WHEN r."stoppedAt"=r.end_at OR r.end_at<statement_timestamp() THEN to_char(r.end_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') ELSE NULL END,
   'state',CASE WHEN r."stoppedAt"=r.end_at AND r."stoppedAt"<r."endsAt" THEN 'stopped' WHEN r.end_at<statement_timestamp() OR r."endsAt"<=statement_timestamp() THEN 'ended_without_stop' ELSE 'active' END,
   'partial',r."startedAt"<r.lower_bound,'edge',r.edge
   ) ORDER BY r."startedAt" DESC,r.id DESC) FROM (SELECT * FROM catalog ORDER BY "startedAt" DESC,id DESC LIMIT 100) r),'[]'::jsonb)
 ELSE '[]'::jsonb END,
 'roundKey',p_round_key,'points',coalesce((SELECT jsonb_agg(jsonb_build_object(
 'latitude',q.latitude,'longitude',q.longitude,'accuracyMeters',q."accuracyMeters",
 'occurredAt',to_char(q."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'receivedAt',to_char(q."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'segmentStart',q.prior_time IS NULL OR q."occurredAt"-q.prior_time>interval '7 minutes') ORDER BY q."occurredAt",q."receivedAt",q."eventId") FROM ordered q),'[]'::jsonb),
 'hasMore',CASE WHEN p_round_key IS NULL THEN (SELECT count(*) FROM catalog)>100 ELSE (SELECT count(*) FROM page)>500 END,
 'nextAfter',CASE WHEN p_round_key IS NULL THEN (SELECT to_char(min("startedAt") AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') FROM (SELECT "startedAt" FROM catalog ORDER BY "startedAt" DESC,id DESC LIMIT 100) z)
 ELSE (SELECT to_char(max("occurredAt") AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') FROM ordered) END) END;
$history$;
REVOKE ALL ON FUNCTION scc.gps_edge_owner_history_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,text,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Same-device archive access is a one-use, live-session-bound capability, not a remote pull.
CREATE TABLE scc.gps_edge_archive_request (
 id uuid PRIMARY KEY, subject uuid NOT NULL, session_id uuid NOT NULL, owner_id uuid NOT NULL,
 device_id uuid, vehicle_id uuid NOT NULL, period_id uuid NOT NULL, scope_id uuid NOT NULL,
 kind text NOT NULL CHECK(kind IN ('PERSONAL','COMPANY')), issued_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL, claimed_at timestamptz,
 CHECK(expires_at>issued_at)
);
ALTER TABLE scc.gps_edge_archive_request ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_edge_archive_request FORCE ROW LEVEL SECURITY;
CREATE POLICY edge_archive_migration ON scc.gps_edge_archive_request FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_edge_archive_request FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX gps_edge_archive_expiry ON scc.gps_edge_archive_request(expires_at);
CREATE FUNCTION scc.gps_edge_archive_issue_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_device uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $issue$
DECLARE actor uuid; device uuid; total int; t timestamptz:=clock_timestamp(); rid uuid:=gen_random_uuid();
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT scc.stationary_owner_scope(actor,p_vehicle,p_period,p_scope,p_kind) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT count(*),(array_agg(z.id))[1] INTO total,device FROM (
  SELECT d.id FROM scc."DurableAndroidDevice" d WHERE d."userId"=actor AND d."revokedAt" IS NULL
  AND d."enrolledAt"<=t AND d."expiresAt">t AND (p_device IS NULL OR d.id=p_device) LIMIT 2) z;
 IF total=0 OR (p_device IS NOT NULL AND total<>1) THEN RETURN '{"status":"device_unavailable"}'; END IF;
 IF p_device IS NULL THEN device:=NULL; END IF; -- Bind to the current owner handset at claim, never another user.
 DELETE FROM scc.gps_edge_archive_request WHERE id IN (SELECT id FROM scc.gps_edge_archive_request WHERE expires_at<=t ORDER BY expires_at LIMIT 100);
 INSERT INTO scc.gps_edge_archive_request VALUES(rid,p_subject,p_session,actor,device,p_vehicle,p_period,p_scope,p_kind,t,t+interval '60 seconds',NULL);
 RETURN jsonb_build_object('status','ready','requestId',rid);
END $issue$;
CREATE FUNCTION scc.gps_edge_archive_claim_v1(p_request uuid,p_device uuid,p_digest text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $claim$
DECLARE q scc.gps_edge_archive_request%ROWTYPE; t timestamptz:=clock_timestamp(); start_at timestamptz; exp timestamptz;
BEGIN
 IF p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' THEN RETURN '{"status":"denied"}'; END IF;
 SELECT "expiresAt" INTO exp FROM scc."DurableAndroidDevice" WHERE id=p_device AND "credentialDigest"=p_digest
  AND "revokedAt" IS NULL AND "enrolledAt"<=t AND "expiresAt">t FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO q FROM scc.gps_edge_archive_request WHERE id=p_request AND (device_id IS NULL OR device_id=p_device) FOR UPDATE;
 IF NOT FOUND OR q.claimed_at IS NOT NULL OR q.expires_at<=t
 OR NOT coalesce(scc_auth_private.is_live_session(q.subject,q.session_id),false)
 OR NOT EXISTS(SELECT FROM scc."AppUser" u JOIN scc."DurableAndroidDevice" d ON d."userId"=u.id WHERE d.id=p_device AND u.id=q.owner_id AND u."authSubject"=q.subject AND u.status='ACTIVE')
 OR NOT scc.stationary_owner_scope(q.owner_id,q.vehicle_id,q.period_id,q.scope_id,q.kind)
 THEN RETURN '{"status":"denied"}'; END IF;
 SELECT "startedAt" INTO start_at FROM scc."VehicleOwnershipPeriod" WHERE id=q.period_id AND "vehicleId"=q.vehicle_id AND "endedAt" IS NULL FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(q.subject,q.session_id),false) OR NOT scc.stationary_owner_scope(q.owner_id,q.vehicle_id,q.period_id,q.scope_id,q.kind)
 THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF t>=least(q.expires_at,exp) THEN RETURN '{"status":"denied"}'; END IF;
 UPDATE scc.gps_edge_archive_request SET claimed_at=t,device_id=p_device WHERE id=q.id;
 RETURN jsonb_build_object('status','ready','scope',jsonb_build_object('kind',q.kind,'vehicleId',q.vehicle_id,'periodId',q.period_id,'scopeId',q.scope_id),
 'from',to_char(greatest(start_at,t-interval '30 days') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'through',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'viewSeconds',least(120,floor(extract(epoch FROM exp-t))::integer));
END $claim$;
REVOKE ALL ON FUNCTION scc.gps_edge_archive_issue_v1(uuid,uuid,uuid,uuid,uuid,text,uuid),scc.gps_edge_archive_claim_v1(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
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

CREATE OR REPLACE FUNCTION scc.stationary_scan_signal_gaps() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $scan$
DECLARE n integer; t timestamptz:=statement_timestamp();
BEGIN
 WITH active AS MATERIALIZED (
  SELECT h.id,h."startedAt" FROM scc."PersonalLocationShare" h
  JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL AND t<d."expiresAt"
  JOIN scc."AppUser" u ON u.id=h."userId" AND u.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=h."vehicleId" AND v.status='ACTIVE' AND v."garageId"=h."garageId"
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=h."periodId" AND o."vehicleId"=v.id AND o."garageId"=v."garageId" AND o."endedAt" IS NULL
  JOIN scc."Garage" g ON g.id=h."garageId"
  WHERE h."stoppedAt" IS NULL AND h."startedAt"<=t-interval '20 minutes' AND t<h."endsAt"
  AND ((g.kind='PERSONAL' AND
    ((h."guestInvitationId" IS NULL AND EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
     OR (h."guestInvitationId" IS NOT NULL AND EXISTS(SELECT FROM scc.b09_personal_drive_invitation i
      JOIN scc."GarageMembership" m ON m."garageId"=i.garage_id AND m."userId"=i.owner_id
       AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
      WHERE i.id=h."guestInvitationId" AND i.owner_id=h."guestAudienceOwnerId" AND i.invitee_id=u.id
       AND i.vehicle_id=v.id AND i.period_id=o.id AND i.garage_id=g.id AND i.revoked_at IS NULL
       AND i.accepted_at<=t AND i.starts_at<=t AND (i.ends_at IS NULL OR i.ends_at>t)))))
   OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetOrganization" f WHERE f."garageId"=g.id AND f.status='ACTIVE')
    AND ((h."companyOwnerMembershipId" IS NOT NULL AND EXISTS(SELECT FROM scc."FleetMembership" om
     WHERE om.id=h."companyOwnerMembershipId" AND om."garageId"=g.id AND om."userId"=u.id
       AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL))
    OR (h."companyDriverAssignmentId" IS NOT NULL AND EXISTS(SELECT FROM scc."FleetDriverAssignment" a
     JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=g.id AND m."userId"=u.id
       AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
     WHERE a.id=h."companyDriverAssignmentId" AND a."userId"=u.id AND a."vehicleId"=v.id AND a."periodId"=o.id
       AND a."ownedPeriodGarageId"=g.id AND a."garageId"=g.id AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
       AND a."startsAt"<=t AND (a."endsAt" IS NULL OR a."endsAt">t)))
    OR (h."companyVehicleDriverGrantId" IS NOT NULL AND EXISTS(SELECT 1 FROM scc.gps_edge_share_consent WHERE share_id=h.id)
      AND scc.b09_company_grant_only(u.id,v.id,o.id,g.id)=h."companyVehicleDriverGrantId"))))
  -- Stop/expiry are checked on the authoritative share, not inferred from the last marker.
  FOR SHARE OF h SKIP LOCKED
 ), silent AS MATERIALIZED (
  SELECT a.id,greatest(a."startedAt",(SELECT max(CASE WHEN EXISTS(SELECT 1 FROM scc.gps_edge_share_consent WHERE share_id=a.id) THEN p."occurredAt" ELSE p."receivedAt" END) FROM scc."PersonalLocationPoint" p WHERE p."shareId"=a.id)) AS last_signal
  FROM active a
 )
 INSERT INTO scc.location_gap_notice(share_id,silence_from,observed_at,observed_minutes)
 SELECT s.id,s.last_signal,t,least(480,floor(extract(epoch FROM t-s.last_signal)/60)::integer)
 FROM silent s WHERE s.last_signal<=t-interval '20 minutes'
 ON CONFLICT(share_id,silence_from) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;
 DELETE FROM scc.location_gap_notice g WHERE g.id IN (
  SELECT id FROM scc.location_gap_notice WHERE observed_at<t-interval '720 hours' ORDER BY observed_at LIMIT 1000
 );
 -- Alerts retain their own 30-day window, independent of GPS points.
 DELETE FROM scc.stationary_notice g WHERE g.id IN (
  SELECT id FROM scc.stationary_notice WHERE observed_at<t-interval '720 hours' ORDER BY observed_at LIMIT 1000
 );
 RETURN n;
END $scan$;
COMMIT;
