BEGIN;
-- Derived distance only; no additional location history, no change to GPS ingestion/retention.
CREATE TABLE scc.gps_mileage_round_v1 (
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 anchor_at timestamptz,
 full_m bigint NOT NULL CHECK(full_m>=0), full_intervals integer NOT NULL CHECK(full_intervals>=0),
 after_anchor_m bigint NOT NULL CHECK(after_anchor_m>=0), after_intervals integer NOT NULL CHECK(after_intervals>=0),
 finalized_at timestamptz NOT NULL DEFAULT statement_timestamp()
);
ALTER TABLE scc.gps_mileage_round_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_mileage_round_v1 FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_mileage_round_migration ON scc.gps_mileage_round_v1 FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_mileage_round_v1 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX gps_mileage_share_vehicle_period_time_idx ON scc."PersonalLocationShare"("vehicleId","periodId","startedAt");
CREATE INDEX gps_mileage_share_started_idx ON scc."PersonalLocationShare"("startedAt");
-- Same accepted actual leaf semantics as personal_usage. Never creates an OdometerRecord.
CREATE FUNCTION scc.gps_mileage_actual_v1(p_vehicle uuid,p_period uuid)
RETURNS TABLE(id uuid,at timestamptz,km integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT o.id,o."occurredAt",o."valueKm" FROM scc."OdometerRecord" o
 WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o.source<>'CALCULATED'
 AND o."verificationStatus"<>'REJECTED' AND o."occurredAt"<=statement_timestamp()
 AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
 ORDER BY o."occurredAt" DESC,o."createdAt" DESC,o.id DESC LIMIT 1
$f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_actual_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Every distance is over consecutive accepted fixes in one round, with quality,
-- gap, drift and speed guards. A gap never joins to another round; stationary intervals count as zero.
CREATE FUNCTION scc.gps_mileage_measure_v1(p_share uuid,p_from timestamptz,p_until timestamptz)
RETURNS TABLE(meters bigint,intervals integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH points AS (
 SELECT q."occurredAt" t,q.latitude::double precision lat,q.longitude::double precision lon,q."accuracyMeters"::double precision acc,
   lag(q."occurredAt") OVER w AS earlier,lag(q.latitude::double precision) OVER w AS prior_lat,
   lag(q.longitude::double precision) OVER w AS prior_lon,lag(q."accuracyMeters"::double precision) OVER w AS prior_acc
 FROM scc."PersonalLocationPoint" q
 WHERE q."shareId"=p_share AND q."occurredAt">=p_from AND q."occurredAt"<=p_until AND q."receivedAt"<=p_until
 WINDOW w AS (ORDER BY q."occurredAt",q."eventId")
 ), edges AS (
 SELECT *,extract(epoch from t-earlier)::double precision seconds,
   12742000*asin(sqrt(greatest(0.0,least(1.0,power(sin(radians(lat-prior_lat)/2),2)+cos(radians(lat))*cos(radians(prior_lat))*power(sin(radians(lon-prior_lon)/2),2))))) distance_m
 FROM points WHERE earlier IS NOT NULL
 ), usable AS (
 SELECT *,CASE WHEN distance_m>greatest(20.0,acc,prior_acc) THEN distance_m ELSE 0 END AS counted
 FROM edges WHERE seconds BETWEEN 12 AND 150 AND acc<=35 AND prior_acc<=35 AND distance_m<=seconds*(200.0/3.6)
 )
 SELECT round(coalesce(sum(counted),0))::bigint,count(*)::integer FROM usable
$f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_measure_v1(uuid,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Independent bounded rollup, intended for a separately authorized cron job.
-- Only completed rounds still inside the original seven-day raw window are summarized.
CREATE FUNCTION scc.gps_mileage_finalize_v1()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE n integer;
BEGIN
 WITH candidates AS MATERIALIZED (
   SELECT h.id,h."vehicleId",h."periodId",h."startedAt",least(h."endsAt",h."stoppedAt") end_at
   FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
   WHERE h."startedAt">=statement_timestamp()-interval '168 hours'
     AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
     AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
   ORDER BY h."startedAt",h.id LIMIT 100
 )
 INSERT INTO scc.gps_mileage_round_v1(share_id,anchor_at,full_m,full_intervals,after_anchor_m,after_intervals)
 SELECT c.id,a.at,f.meters,f.intervals,coalesce(p.meters,0),coalesce(p.intervals,0)
 FROM candidates c
 LEFT JOIN LATERAL scc.gps_mileage_actual_v1(c."vehicleId",c."periodId") a ON true
 CROSS JOIN LATERAL scc.gps_mileage_measure_v1(c.id,c."startedAt",c.end_at) f
 LEFT JOIN LATERAL scc.gps_mileage_measure_v1(c.id,greatest(c."startedAt",a.at),c.end_at) p ON a.at IS NOT NULL AND a.at<c.end_at
 ON CONFLICT (share_id) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT; RETURN n;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_finalize_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Only the current actual vehicle owner (personal or organization owner) may read
-- the derived mileage for the same ownership period. Raw GPS authorization is unchanged.
CREATE FUNCTION scc.gps_mileage_estimate_v1(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_baseline uuid)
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
        WHEN h."startedAt">=statement_timestamp()-interval '168 hours' THEN 'raw'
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
REVOKE ALL ON FUNCTION scc.gps_mileage_estimate_v1(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Runtime read grant and independent cron schedule require the separate release operation.
COMMIT;
