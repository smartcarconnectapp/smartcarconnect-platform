BEGIN;
-- Canonical capture-day retention. Existing private Point table is not Prisma mapped.
ALTER TABLE scc."PersonalLocationPoint"
 ADD COLUMN retention_vehicle_id uuid,
 ADD COLUMN capture_day date GENERATED ALWAYS AS (("occurredAt" AT TIME ZONE 'Asia/Bangkok')::date) STORED;
UPDATE scc."PersonalLocationPoint" q SET retention_vehicle_id=h."vehicleId"
 FROM scc."PersonalLocationShare" h WHERE h.id=q."shareId";
ALTER TABLE scc."PersonalLocationPoint" ALTER COLUMN retention_vehicle_id SET NOT NULL;
CREATE INDEX gps_raw_vehicle_day_idx ON scc."PersonalLocationPoint"(retention_vehicle_id,capture_day DESC);

CREATE FUNCTION scc.gps_raw_pin_vehicle_v1() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $pin$
DECLARE canonical uuid;
BEGIN
 IF TG_OP='UPDATE' AND (NEW."shareId",NEW.retention_vehicle_id) IS DISTINCT FROM (OLD."shareId",OLD.retention_vehicle_id) THEN
  RAISE EXCEPTION 'GPS scope immutable';
 END IF;
 SELECT h."vehicleId" INTO canonical FROM scc."PersonalLocationShare" h WHERE h.id=NEW."shareId";
 IF canonical IS NULL OR (NEW.retention_vehicle_id IS NOT NULL AND NEW.retention_vehicle_id<>canonical) THEN
  RAISE EXCEPTION 'GPS scope mismatch';
 END IF;
 NEW.retention_vehicle_id:=canonical;
 RETURN NEW;
END $pin$;
CREATE TRIGGER gps_raw_pin_vehicle BEFORE INSERT OR UPDATE OF "shareId",retention_vehicle_id ON scc."PersonalLocationPoint"
 FOR EACH ROW EXECUTE FUNCTION scc.gps_raw_pin_vehicle_v1();
CREATE FUNCTION scc.gps_raw_share_vehicle_immutable_v1() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $pin$
BEGIN
 IF NEW."vehicleId" IS DISTINCT FROM OLD."vehicleId" THEN RAISE EXCEPTION 'GPS share vehicle immutable'; END IF;
 RETURN NEW;
END $pin$;
CREATE TRIGGER gps_raw_share_vehicle_immutable BEFORE UPDATE OF "vehicleId" ON scc."PersonalLocationShare"
 FOR EACH ROW EXECUTE FUNCTION scc.gps_raw_share_vehicle_immutable_v1();

-- Seven distinct index seeks; NULL means fewer than seven nonempty capture dates.
CREATE FUNCTION scc.gps_raw_cutoff_day_v1(p_vehicle uuid) RETURNS date
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $cutoff$
 WITH RECURSIVE dates(day,n) AS (
  (SELECT capture_day,1 FROM scc."PersonalLocationPoint"
   WHERE retention_vehicle_id=p_vehicle ORDER BY capture_day DESC LIMIT 1)
  UNION ALL
  SELECT x.capture_day,d.n+1 FROM dates d
  CROSS JOIN LATERAL (SELECT capture_day FROM scc."PersonalLocationPoint"
   WHERE retention_vehicle_id=p_vehicle AND capture_day<d.day ORDER BY capture_day DESC LIMIT 1) x
  WHERE d.n<7
 )
 SELECT day FROM dates WHERE n=7
$cutoff$;
REVOKE ALL ON FUNCTION scc.gps_raw_pin_vehicle_v1(),scc.gps_raw_share_vehicle_immutable_v1(),scc.gps_raw_cutoff_day_v1(uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE TABLE scc.gps_raw_retention_policy_v1 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 enabled boolean NOT NULL DEFAULT false,
 activated_at timestamptz,
 CHECK(enabled=(activated_at IS NOT NULL))
);
INSERT INTO scc.gps_raw_retention_policy_v1(singleton,enabled) VALUES(true,false);
ALTER TABLE scc.gps_raw_retention_policy_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_raw_retention_policy_v1 FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_raw_retention_migration ON scc.gps_raw_retention_policy_v1 FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_raw_retention_policy_v1 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_raw_retention_enabled_v1() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $policy$
 SELECT coalesce((SELECT enabled FROM scc.gps_raw_retention_policy_v1 WHERE singleton),false)
$policy$;
CREATE FUNCTION scc.gps_raw_retention_sticky_v1() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $policy$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Retention policy immutable'; END IF;
 IF OLD.enabled AND (NEW.enabled IS DISTINCT FROM OLD.enabled OR NEW.activated_at IS DISTINCT FROM OLD.activated_at) THEN
  RAISE EXCEPTION 'Capture-day retention activation is irreversible without controlled migration';
 END IF;
 RETURN NEW;
END $policy$;
CREATE TRIGGER gps_raw_retention_sticky BEFORE UPDATE OR DELETE ON scc.gps_raw_retention_policy_v1 FOR EACH ROW EXECUTE FUNCTION scc.gps_raw_retention_sticky_v1();
CREATE FUNCTION scc.gps_raw_round_available_v1(p_share uuid,p_start timestamptz,p_allow_empty boolean) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $availability$
 SELECT CASE WHEN scc.gps_raw_retention_enabled_v1() THEN
   EXISTS(SELECT FROM scc."PersonalLocationPoint" p WHERE p."shareId"=p_share)
   OR (p_allow_empty AND p_start>=(SELECT activated_at FROM scc.gps_raw_retention_policy_v1 WHERE singleton))
  ELSE p_start>=statement_timestamp()-interval '168 hours' END
$availability$;
REVOKE ALL ON FUNCTION scc.gps_raw_retention_enabled_v1(),scc.gps_raw_retention_sticky_v1(),scc.gps_raw_round_available_v1(uuid,timestamptz,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Keep original cron ABI and ACL. Never purge an unfinalized edge share: M98/M99
-- integration must qualify mileage finalization independent of elapsed 168 hours.
CREATE OR REPLACE FUNCTION scc.b09_expire_personal_location_points()
 RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $retention$
DECLARE affected integer;
BEGIN
 IF NOT scc.gps_raw_retention_enabled_v1() THEN
  WITH due AS (
   SELECT "shareId","eventId" FROM scc."PersonalLocationPoint"
   WHERE "receivedAt" <= statement_timestamp() - interval '168 hours'
   ORDER BY "receivedAt","shareId","eventId" LIMIT 1000 FOR UPDATE SKIP LOCKED
  )
  DELETE FROM scc."PersonalLocationPoint" p USING due
   WHERE p."shareId"=due."shareId" AND p."eventId"=due."eventId";
  GET DIAGNOSTICS affected=ROW_COUNT;
  RETURN affected;
 END IF;
 WITH vehicles AS MATERIALIZED (
  SELECT v.id,scc.gps_raw_cutoff_day_v1(v.id) cutoff
  FROM scc."Vehicle" v
 ), due AS MATERIALIZED (
  SELECT q."shareId",q."eventId"
  FROM vehicles v
  CROSS JOIN LATERAL (
   SELECT p."shareId",p."eventId" FROM scc."PersonalLocationPoint" p
   WHERE p.retention_vehicle_id=v.id AND p.capture_day<v.cutoff
    AND (NOT EXISTS(SELECT FROM scc.gps_edge_share_consent c WHERE c.share_id=p."shareId")
     OR EXISTS(SELECT FROM scc.gps_mileage_round_v1 m WHERE m.share_id=p."shareId"))
   ORDER BY p.capture_day LIMIT 1000 FOR UPDATE OF p SKIP LOCKED
  ) q
  WHERE v.cutoff IS NOT NULL LIMIT 1000
 )
 DELETE FROM scc."PersonalLocationPoint" p USING due
 WHERE p."shareId"=due."shareId" AND p."eventId"=due."eventId";
 GET DIAGNOSTICS affected=ROW_COUNT;
 RETURN affected;
END $retention$;

CREATE OR REPLACE FUNCTION scc.gps_edge_owner_history_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,
 p_company_grant boolean,p_round_key text,p_after timestamptz,p_snapshot timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $history$
WITH instant AS (SELECT statement_timestamp() AS t),
owner_scope AS MATERIALIZED (
 SELECT v.id vehicle_id,g.id garage_id,o.id period_id,u.id owner_id,CASE WHEN scc.gps_raw_retention_enabled_v1() THEN scc.gps_raw_cutoff_day_v1(v.id) END cutoff_day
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
  CASE WHEN ec.share_id IS NOT NULL AND scc.gps_raw_retention_enabled_v1() THEN coalesce(s.cutoff_day::timestamp AT TIME ZONE 'Asia/Bangkok','-infinity'::timestamptz) WHEN ec.share_id IS NOT NULL THEN n.t-interval '168 hours' ELSE n.t-interval '24 hours' END AS lower_bound,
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
 WHERE h."startedAt"<=n.t AND least(h."endsAt",h."stoppedAt",cg.ends_at,cg.closed_at)>CASE WHEN ec.share_id IS NOT NULL AND scc.gps_raw_retention_enabled_v1() THEN coalesce(s.cutoff_day::timestamp AT TIME ZONE 'Asia/Bangkok','-infinity'::timestamptz) WHEN ec.share_id IS NOT NULL THEN n.t-interval '168 hours' ELSE n.t-interval '24 hours' END
 AND (NOT scc.gps_raw_retention_enabled_v1() OR ec.share_id IS NULL OR (h."stoppedAt" IS NULL AND h."endsAt">n.t) OR EXISTS(SELECT FROM scc."PersonalLocationPoint" q WHERE q."shareId"=h.id AND (s.cutoff_day IS NULL OR q.capture_day>=s.cutoff_day)))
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
 WHERE (s.edge OR q."expiresAt">n.t) AND q."occurredAt">=s.lower_bound AND (scc.gps_raw_retention_enabled_v1() OR q."receivedAt">=n.t-interval '168 hours')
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


CREATE OR REPLACE FUNCTION scc.gps_intershare_chord_v2(p_next uuid)
RETURNS TABLE(previous_share_id uuid,from_at timestamptz,until_at timestamptz,meters bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH next AS MATERIALIZED (
 SELECT h.id,h."vehicleId" vid,h."periodId" pid,h."startedAt" start_at,
  least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at
 FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 JOIN scc."Vehicle" v ON v.id=h."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=h."periodId" AND o."vehicleId"=v.id AND o."endedAt" IS NULL AND o."garageId"=v."garageId"
 WHERE h.id=p_next AND scc.gps_endpoint_policy_v1()
 ), prior_candidates AS (
 SELECT h.id,h."startedAt" start_at,least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at,e.at,e.lat,e.lon,e.acc
 FROM next n JOIN scc."PersonalLocationShare" h ON h."vehicleId"=n.vid AND h."periodId"=n.pid
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 CROSS JOIN LATERAL scc.gps_endpoint_raw_v1(h.id,false) e
 WHERE h."startedAt"<n.start_at AND scc.gps_raw_round_available_v1(h.id,h."startedAt",false)
 UNION ALL
 SELECT h.id,h."startedAt",least(h."endsAt",h."stoppedAt",statement_timestamp()),e.at,e.lat,e.lon,e.acc
 FROM next n JOIN scc.gps_mileage_endpoint_v1 e ON e.vehicle_id=n.vid AND e.period_id=n.pid
 JOIN scc."PersonalLocationShare" h ON h.id=e.share_id AND h."vehicleId"=n.vid AND h."periodId"=n.pid
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 WHERE h."startedAt"<n.start_at AND e.at BETWEEN greatest(h."startedAt",c.consented_at) AND least(h."endsAt",h."stoppedAt",statement_timestamp())
 ), prior AS MATERIALIZED (
 SELECT * FROM prior_candidates ORDER BY start_at DESC,at DESC,id DESC LIMIT 1
 ), pair AS (
 SELECT n.*,a.id aid,a.at aa,b.at bb,a.acc aacc,b.acc bacc,
 12742000*asin(sqrt(greatest(0.0,least(1.0,power(sin(radians(b.lat-a.lat)/2),2)+cos(radians(a.lat))*cos(radians(b.lat))*power(sin(radians(b.lon-a.lon)/2),2))))) dm
 FROM next n CROSS JOIN prior a CROSS JOIN LATERAL scc.gps_endpoint_raw_v1(n.id,true) b
 WHERE a.end_at<=n.start_at
 -- No overlapping shares, including an older share overlapping the first endpoint session.
 AND NOT EXISTS (
 SELECT 1 FROM scc."PersonalLocationShare" x
 WHERE x."vehicleId"=n.vid AND x."periodId"=n.pid AND x.id NOT IN(a.id,n.id)
 AND ((x."startedAt"<n.end_at AND least(x."endsAt",x."stoppedAt",statement_timestamp())>n.start_at) OR (x."startedAt"<a.start_at AND least(x."endsAt",x."stoppedAt",statement_timestamp())>a.start_at)
 OR (x."startedAt"=a.start_at OR x."startedAt"=n.start_at)
 OR (x."startedAt">a.start_at AND x."startedAt"<n.start_at AND
   (x."startedAt"<a.end_at OR least(x."endsAt",x."stoppedAt",statement_timestamp())>n.start_at
    OR EXISTS(SELECT 1 FROM scc."PersonalLocationShare" y WHERE y."vehicleId"=n.vid AND y."periodId"=n.pid AND y.id<>x.id
       AND y."startedAt">x."startedAt" AND y."startedAt"<least(x."endsAt",x."stoppedAt",statement_timestamp()))
    OR NOT EXISTS(SELECT 1 FROM scc.gps_edge_share_consent cx WHERE cx.share_id=x.id)
    OR EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 rr WHERE rr.share_id=x.id AND rr.endpoint_present)
    OR (NOT scc.gps_raw_round_available_v1(x.id,x."startedAt",true) AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 rr WHERE rr.share_id=x.id AND rr.endpoint_checked AND NOT rr.endpoint_present))
    OR EXISTS(SELECT 1 FROM scc.gps_endpoint_raw_v1(x.id,false)))))
 )
 )
 SELECT aid,aa,bb,round(CASE WHEN dm>greatest(20.0,aacc,bacc) THEN dm ELSE 0 END)::bigint
 FROM pair WHERE extract(epoch FROM bb-aa)>=12 AND dm<=extract(epoch FROM bb-aa)*(200.0/3.6)
 AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=vid AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt" BETWEEN aa AND bb)
$f$;

CREATE OR REPLACE FUNCTION scc.gps_intershare_sum_v2(p_vehicle uuid,p_period uuid,p_cutoff timestamptz)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH eligible AS MATERIALIZED (
 SELECT h.id,h."startedAt"
 FROM scc."PersonalLocationShare" h
 WHERE h."vehicleId"=p_vehicle AND h."periodId"=p_period AND h."startedAt"<=statement_timestamp()
 AND scc.gps_raw_round_available_v1(h.id,h."startedAt",false)
 AND least(h."endsAt",h."stoppedAt",statement_timestamp())>p_cutoff
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 s WHERE s.share_id=h.id)
 AND NOT EXISTS(SELECT 1 FROM scc.gps_intershare_distance_v1 s WHERE s.next_share_id=h.id)
 ORDER BY h."startedAt" DESC,h.id DESC LIMIT 100
 ), inputs AS (
 SELECT s.from_at a,s.until_at b,s.meters m
 FROM scc.gps_intershare_distance_v1 s
 JOIN scc.gps_edge_share_consent ca ON ca.share_id=s.previous_share_id
 JOIN scc.gps_edge_share_consent cb ON cb.share_id=s.next_share_id
 WHERE s.vehicle_id=p_vehicle AND s.period_id=p_period
 UNION ALL
 SELECT c.from_at,c.until_at,c.meters FROM eligible e
 CROSS JOIN LATERAL scc.gps_intershare_chord_v2(e.id) c
 WHERE NOT EXISTS(SELECT 1 FROM scc.gps_intershare_distance_v1 s WHERE s.previous_share_id=c.previous_share_id)
 )
 SELECT coalesce(sum(m),0)::bigint FROM inputs
 WHERE a>=p_cutoff AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" o JOIN scc."Vehicle" v ON v.id=o."vehicleId" AND v.status='ACTIVE' AND v."garageId"=o."garageId" WHERE o.id=p_period AND o."vehicleId"=p_vehicle AND o."endedAt" IS NULL)
 AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt" BETWEEN a AND b)
$f$;

CREATE OR REPLACE FUNCTION scc.gps_endpoint_seed_v1() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE n integer:=0; row record;
BEGIN
 IF NOT scc.gps_endpoint_policy_v1() THEN RAISE EXCEPTION 'M98 endpoint policy closed'; END IF;
 FOR row IN
 SELECT DISTINCT ON(h."vehicleId") h.id
 FROM scc."PersonalLocationShare" h
 JOIN scc."Vehicle" v ON v.id=h."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=h."periodId" AND o."vehicleId"=v.id AND o."endedAt" IS NULL AND o."garageId"=v."garageId"
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 CROSS JOIN LATERAL scc.gps_endpoint_raw_v1(h.id,false) e
 WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",false) AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
 ORDER BY h."vehicleId",e.at DESC,h.id DESC
 LOOP
 IF scc.gps_endpoint_capture_v1(row.id) THEN n:=n+1; END IF;
 END LOOP;
 RETURN n;
END $f$;

CREATE OR REPLACE FUNCTION scc.gps_current_distance_v2(p_vehicle uuid,p_period uuid,p_base_at timestamptz)
RETURNS TABLE(meters bigint,intervals bigint,missing_rounds bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH policy AS MATERIALIZED (SELECT coalesce((SELECT enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS enabled,coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS cross_enabled), rounds AS MATERIALIZED (
 SELECT h.id,h."startedAt" start_at,least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at,
   p_base_at base_at, s.anchor_at,s.full_m,s.full_intervals,s.after_anchor_m,s.after_intervals,s.share_id finalized_share_id,s.full_gap_m,s.full_gap_intervals,s.after_anchor_gap_m,s.after_anchor_gap_intervals,s.endpoint_checked,
   CASE WHEN s.share_id IS NOT NULL AND h."startedAt">=p_base_at THEN 'full'
        WHEN s.share_id IS NOT NULL AND s.anchor_at=p_base_at THEN 'partial'
        WHEN scc.gps_raw_round_available_v1(h.id,h."startedAt",true) THEN 'raw'
        ELSE 'missing' END kind
 FROM scc."PersonalLocationShare" h
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 LEFT JOIN scc.gps_mileage_round_v1 s ON s.share_id=h.id
 WHERE h."vehicleId"=p_vehicle AND h."periodId"=p_period AND h."startedAt"<=statement_timestamp() AND least(h."endsAt",h."stoppedAt",statement_timestamp())>p_base_at
 ), bounded AS MATERIALIZED (
 SELECT r.*,count(*) FILTER(WHERE kind='raw') OVER(ORDER BY start_at DESC,id DESC) raw_order,
 max(end_at) OVER(ORDER BY start_at,id ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) prior_end
 FROM rounds r
 ), measures AS (
 SELECT b.id,
 CASE WHEN b.start_at<b.prior_end THEN NULL WHEN kind='full' THEN full_m+CASE WHEN policy.enabled THEN coalesce(full_gap_m,0) ELSE 0 END WHEN kind='partial' THEN after_anchor_m+CASE WHEN policy.enabled THEN coalesce(after_anchor_gap_m,0) ELSE 0 END WHEN kind='raw' AND raw_order<=100 THEN x.meters+coalesce(gap.meters,0) END meters,
 CASE WHEN b.start_at<b.prior_end THEN 0 WHEN kind='full' THEN full_intervals+CASE WHEN policy.enabled THEN coalesce(full_gap_intervals,0) ELSE 0 END WHEN kind='partial' THEN after_intervals+CASE WHEN policy.enabled THEN coalesce(after_anchor_gap_intervals,0) ELSE 0 END WHEN kind='raw' AND raw_order<=100 THEN coalesce(x.intervals,0)+coalesce(gap.intervals,0) ELSE 0 END intervals
 FROM bounded b CROSS JOIN policy
 LEFT JOIN LATERAL scc.gps_mileage_measure_v1(CASE WHEN kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end) THEN b.id END,greatest(b.start_at,b.base_at),b.end_at) x ON kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end)
 LEFT JOIN LATERAL scc.gps_mileage_recovery_policy_v1(CASE WHEN policy.enabled AND (b.finalized_share_id IS NULL OR b.full_gap_m IS NOT NULL) AND kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end) THEN b.id END,greatest(b.start_at,b.base_at),b.end_at, scc.gps_endpoint_policy_v1() AND (b.finalized_share_id IS NULL OR b.endpoint_checked)) gap ON policy.enabled AND (b.finalized_share_id IS NULL OR b.full_gap_m IS NOT NULL) AND kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end)
 ), total AS (
 SELECT coalesce(sum(meters),0)::bigint meters,coalesce(sum(intervals),0)::bigint intervals,
 count(*) FILTER(WHERE meters IS NULL OR intervals=0) missing_rounds FROM measures
 )
 SELECT total.meters+CASE WHEN policy.cross_enabled THEN scc.gps_intershare_sum_policy_v1(p_vehicle,p_period,p_base_at) ELSE 0 END,total.intervals,total.missing_rounds FROM total CROSS JOIN policy
$f$;

CREATE OR REPLACE FUNCTION scc.gps_mileage_finalize_v1()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE n integer;
BEGIN

 -- Finalize a bridge only for a not-yet-finalized next round. Already-finalized legacy rows are never revisited.
 IF coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AND scc.gps_endpoint_policy_v1() THEN
 INSERT INTO scc.gps_intershare_distance_v1(previous_share_id,next_share_id,vehicle_id,period_id,from_at,until_at,meters)
 SELECT b.previous_share_id,c.id,c."vehicleId",c."periodId",b.from_at,b.until_at,b.meters
 FROM (SELECT h.id,h."vehicleId",h."periodId",h."startedAt"
 FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent cc ON cc.share_id=h.id
 WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",true)
 AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
 ORDER BY h."startedAt",h.id LIMIT 100) c
 CROSS JOIN LATERAL scc.gps_intershare_chord_v2(c.id) b ON CONFLICT DO NOTHING;
 ELSIF coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) THEN
 INSERT INTO scc.gps_intershare_distance_v1(previous_share_id,next_share_id,vehicle_id,period_id,from_at,until_at,meters)
 SELECT p.id,c.id,c."vehicleId",c."periodId",b.from_at,b.until_at,b.meters
 FROM (SELECT h.id,h."vehicleId",h."periodId",h."startedAt"
 FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent cc ON cc.share_id=h.id
 WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",true)
 AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
 ORDER BY h."startedAt",h.id LIMIT 100) c
 CROSS JOIN LATERAL (SELECT h.id,h."startedAt" FROM scc."PersonalLocationShare" h WHERE h."vehicleId"=c."vehicleId" AND h."periodId"=c."periodId"
 AND (h."startedAt",h.id)<(c."startedAt",c.id) ORDER BY h."startedAt" DESC,h.id DESC LIMIT 1) p
 CROSS JOIN LATERAL scc.gps_intershare_chord_v1(p.id,c.id) b
 WHERE scc.gps_raw_round_available_v1(p.id,p."startedAt",false)
 ON CONFLICT DO NOTHING;
 END IF;

 WITH policy AS MATERIALIZED (SELECT coalesce((SELECT enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS enabled), candidates AS MATERIALIZED (
   SELECT h.id,h."vehicleId",h."periodId",h."startedAt",least(h."endsAt",h."stoppedAt") end_at
   FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
   WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",true)
     AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
     AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
   ORDER BY h."startedAt",h.id LIMIT 100
 )
 INSERT INTO scc.gps_mileage_round_v1(share_id,anchor_at,full_m,full_intervals,after_anchor_m,after_intervals,full_gap_m,full_gap_intervals,after_anchor_gap_m,after_anchor_gap_intervals,endpoint_checked,endpoint_present)
 SELECT c.id,a.at,f.meters,f.intervals,coalesce(p.meters,0),coalesce(p.intervals,0),
 CASE WHEN policy.enabled THEN coalesce(g.meters,0) END,CASE WHEN policy.enabled THEN coalesce(g.intervals,0) END,
 CASE WHEN policy.enabled THEN coalesce(gp.meters,0) END,CASE WHEN policy.enabled THEN coalesce(gp.intervals,0) END,scc.gps_endpoint_policy_v1(),scc.gps_endpoint_policy_v1() AND EXISTS(SELECT 1 FROM scc.gps_endpoint_raw_v1(c.id,false))
 FROM candidates c CROSS JOIN policy
 LEFT JOIN LATERAL scc.gps_current_anchor_v2(c."vehicleId",c."periodId",NULL) a ON true
 CROSS JOIN LATERAL scc.gps_mileage_measure_v1(c.id,c."startedAt",c.end_at) f
 LEFT JOIN LATERAL scc.gps_mileage_measure_v1(c.id,greatest(c."startedAt",a.at),c.end_at) p ON a.at IS NOT NULL AND a.at<c.end_at
 LEFT JOIN LATERAL scc.gps_mileage_recovery_policy_v1(CASE WHEN policy.enabled THEN c.id END,c."startedAt",c.end_at,scc.gps_endpoint_policy_v1()) g ON policy.enabled
 LEFT JOIN LATERAL scc.gps_mileage_recovery_policy_v1(CASE WHEN policy.enabled AND a.at IS NOT NULL AND a.at<c.end_at THEN c.id END,greatest(c."startedAt",a.at),c.end_at,scc.gps_endpoint_policy_v1()) gp ON policy.enabled AND a.at IS NOT NULL AND a.at<c.end_at
 ON CONFLICT (share_id) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT; RETURN n;
END $f$;

CREATE OR REPLACE FUNCTION scc.gps_intershare_sum_v1(p_vehicle uuid,p_period uuid,p_cutoff timestamptz)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH ordered AS MATERIALIZED (
 SELECT h.id,h."startedAt" start_at,least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at,
 lag(h.id) OVER w previous_id,lag(h."startedAt") OVER w previous_start,
 max(least(h."endsAt",h."stoppedAt",statement_timestamp())) OVER(ORDER BY h."startedAt",h.id ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) prior_end
 FROM scc."PersonalLocationShare" h
 WHERE h."vehicleId"=p_vehicle AND h."periodId"=p_period AND h."startedAt"<=statement_timestamp() AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" op JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v.status='ACTIVE' AND v."garageId"=op."garageId" WHERE op.id=p_period AND op."vehicleId"=p_vehicle AND op."endedAt" IS NULL)
 WINDOW w AS (ORDER BY h."startedAt",h.id)
 ), pairs AS MATERIALIZED (
 SELECT o.*,prev.prior_end previous_prior_end,s.previous_share_id stored_id,s.from_at,s.until_at,s.meters,sr.share_id finalized_id,
 count(*) FILTER(WHERE s.previous_share_id IS NULL AND sr.share_id IS NULL) OVER(ORDER BY o.start_at DESC,o.id DESC) raw_order
 FROM ordered o JOIN ordered prev ON prev.id=o.previous_id
 JOIN scc.gps_edge_share_consent ca ON ca.share_id=o.previous_id JOIN scc.gps_edge_share_consent cb ON cb.share_id=o.id
 LEFT JOIN scc.gps_intershare_distance_v1 s ON s.previous_share_id=o.previous_id AND s.next_share_id=o.id AND s.vehicle_id=p_vehicle AND s.period_id=p_period
 LEFT JOIN scc.gps_mileage_round_v1 sr ON sr.share_id=o.id
 WHERE o.start_at>=o.prior_end AND (prev.prior_end IS NULL OR prev.start_at>=prev.prior_end)
 AND o.end_at>p_cutoff
 ), inputs AS (
 SELECT CASE WHEN p.stored_id IS NOT NULL THEN p.from_at ELSE c.from_at END a,
 CASE WHEN p.stored_id IS NOT NULL THEN p.until_at ELSE c.until_at END b,
 CASE WHEN p.stored_id IS NOT NULL THEN p.meters ELSE c.meters END m
 FROM pairs p LEFT JOIN LATERAL scc.gps_intershare_chord_v1(
 CASE WHEN p.stored_id IS NULL AND p.finalized_id IS NULL AND p.raw_order<=100 AND scc.gps_raw_round_available_v1(p.previous_id,p.previous_start,false) THEN p.previous_id END,p.id) c
 ON p.stored_id IS NULL AND p.finalized_id IS NULL AND p.raw_order<=100 AND scc.gps_raw_round_available_v1(p.previous_id,p.previous_start,false)
 )
 SELECT coalesce(sum(m),0)::bigint FROM inputs
 WHERE a>=p_cutoff AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt" BETWEEN a AND b)
$f$;

CREATE OR REPLACE FUNCTION scc.gps_mileage_estimate_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_baseline uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH owner_scope AS MATERIALIZED (
 SELECT v.id vehicle_id,o.id period_id
 FROM scc."AppUser" u
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=v."garageId"
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
   AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
   AND ((g.kind='PERSONAL' AND EXISTS(SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
    OR (g.kind='ORGANIZATION' AND EXISTS(SELECT 1 FROM scc."FleetMembership" m JOIN scc."FleetOrganization" f ON f."garageId"=m."garageId" AND f.status='ACTIVE' WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)))
 ), anchor AS MATERIALIZED (
 SELECT a.* FROM owner_scope o CROSS JOIN LATERAL scc.gps_mileage_actual_v1(o.vehicle_id,o.period_id) a WHERE a.id=p_baseline
 ), rounds AS MATERIALIZED (
 SELECT h.id,h."startedAt" start_at,least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at,
   a.at base_at, s.anchor_at,s.full_m,s.full_intervals,s.after_anchor_m,s.after_intervals,
   CASE WHEN s.share_id IS NOT NULL AND h."startedAt">=a.at THEN 'full'
        WHEN s.share_id IS NOT NULL AND s.anchor_at=a.at THEN 'partial'
        WHEN scc.gps_raw_round_available_v1(h.id,h."startedAt",true) THEN 'raw'
        ELSE 'missing' END kind
 FROM anchor a JOIN scc."PersonalLocationShare" h ON h."vehicleId"=p_vehicle AND h."periodId"=p_period
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 LEFT JOIN scc.gps_mileage_round_v1 s ON s.share_id=h.id
 WHERE h."startedAt"<=statement_timestamp() AND least(h."endsAt",h."stoppedAt",statement_timestamp())>a.at
 ), bounded AS MATERIALIZED (
 SELECT r.*,count(*) FILTER(WHERE kind='raw') OVER(ORDER BY start_at DESC,id DESC) raw_order,
 max(end_at) OVER(ORDER BY start_at,id ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) prior_end
 FROM rounds r
 ), measures AS (
 SELECT b.id,
 CASE WHEN b.start_at<b.prior_end THEN NULL WHEN kind='full' THEN full_m WHEN kind='partial' THEN after_anchor_m WHEN kind='raw' AND raw_order<=100 THEN x.meters END meters,
 CASE WHEN b.start_at<b.prior_end THEN 0 WHEN kind='full' THEN full_intervals WHEN kind='partial' THEN after_intervals WHEN kind='raw' AND raw_order<=100 THEN coalesce(x.intervals,0) ELSE 0 END intervals
 FROM bounded b
 LEFT JOIN LATERAL scc.gps_mileage_measure_v1(CASE WHEN kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end) THEN b.id END,greatest(b.start_at,b.base_at),b.end_at) x ON kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end)
 ), total AS (
 SELECT coalesce(sum(meters),0)::bigint meters,coalesce(sum(intervals),0)::bigint intervals,
 count(*) FILTER(WHERE meters IS NULL OR intervals=0) missing_rounds FROM measures
 )
 SELECT CASE WHEN (SELECT count(*) FROM owner_scope)<>1 THEN '{"status":"denied"}'::jsonb
 WHEN NOT EXISTS(SELECT 1 FROM anchor) OR total.intervals=0 THEN '{"status":"unknown"}'::jsonb
 ELSE jsonb_build_object('status','ready','baselineRecordId',a.id,'baselineAt',a.at,'baselineKm',a.km,
   'estimatedKm',a.km+round(total.meters::numeric/1000),'recordedDistanceKm',round(total.meters::numeric/1000,2),
   'missingRounds',total.missing_rounds,'asOf',statement_timestamp()) END
 FROM total LEFT JOIN anchor a ON true
$f$;
COMMIT;
