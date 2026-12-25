BEGIN;
-- Only one accepted terminal GPS endpoint for an active vehicle ownership period.
-- Raw history/purge and public GPS permissions are untouched. New policy opt-in.
ALTER TABLE scc.gps_gap_policy_v1 ADD COLUMN endpoint_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE scc.gps_mileage_round_v1 ADD COLUMN endpoint_checked boolean NOT NULL DEFAULT false,
 ADD COLUMN endpoint_present boolean NOT NULL DEFAULT false,
 ADD CHECK(NOT endpoint_present OR endpoint_checked);
CREATE TABLE scc.gps_mileage_endpoint_v1(
 vehicle_id uuid PRIMARY KEY REFERENCES scc."Vehicle"(id) ON DELETE CASCADE,
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 share_id uuid NOT NULL REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 at timestamptz NOT NULL, lat double precision NOT NULL CHECK(lat BETWEEN -90 AND 90),
 lon double precision NOT NULL CHECK(lon BETWEEN -180 AND 180),
 acc double precision NOT NULL CHECK(acc BETWEEN 0 AND 35)
);
ALTER TABLE scc.gps_mileage_endpoint_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_mileage_endpoint_v1 FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_endpoint_migration ON scc.gps_mileage_endpoint_v1 FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_mileage_endpoint_v1 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Identify the exact M97 elapsed-gap check without assuming its generated name.
DO $m$ DECLARE c text; BEGIN
 SELECT conname INTO STRICT c FROM pg_constraint WHERE conrelid='scc.gps_intershare_distance_v1'::regclass AND contype='c' AND pg_get_constraintdef(oid) LIKE '%30%';
 EXECUTE format('ALTER TABLE scc.gps_intershare_distance_v1 DROP CONSTRAINT %I',c);
END $m$;
ALTER TABLE scc.gps_intershare_distance_v1 ADD CONSTRAINT gps_intershare_increasing_endpoints CHECK(next_share_id<>previous_share_id AND until_at>from_at);
CREATE FUNCTION scc.gps_endpoint_policy_v1() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT coalesce((SELECT endpoint_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false)
$f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_policy_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Select accepted raw endpoint only; never obtain a new fix or invent an endpoint.
CREATE FUNCTION scc.gps_endpoint_raw_v1(p_share uuid,p_first boolean)
RETURNS TABLE(at timestamptz,lat double precision,lon double precision,acc double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT q."occurredAt",q.latitude::double precision,q.longitude::double precision,q."accuracyMeters"::double precision
 FROM scc."PersonalLocationPoint" q
 JOIN scc."PersonalLocationShare" h ON h.id=q."shareId"
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 WHERE h.id=p_share AND q."occurredAt">=greatest(h."startedAt",c.consented_at)
 AND q."occurredAt"<=least(h."endsAt",h."stoppedAt",statement_timestamp())
 AND q."receivedAt"<=least(h."endsAt",h."stoppedAt",statement_timestamp())
 AND q."accuracyMeters" BETWEEN 0 AND 35
 ORDER BY CASE WHEN p_first THEN q."occurredAt" END ASC, CASE WHEN NOT p_first THEN q."occurredAt" END DESC,
 CASE WHEN p_first THEN q."eventId" END ASC,CASE WHEN NOT p_first THEN q."eventId" END DESC LIMIT 1
$f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_raw_v1(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Only one current ownership row; never overwrite newer endpoint on replay.
CREATE FUNCTION scc.gps_endpoint_capture_v1(p_share uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE v record; e record;
BEGIN
 IF NOT scc.gps_endpoint_policy_v1() THEN RETURN false; END IF;
 SELECT h.id,h."vehicleId" vid,h."periodId" pid INTO v FROM scc."PersonalLocationShare" h
 JOIN scc."Vehicle" car ON car.id=h."vehicleId" AND car.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=h."periodId" AND o."vehicleId"=car.id AND o."endedAt" IS NULL AND o."garageId"=car."garageId"
 WHERE h.id=p_share AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes' FOR SHARE OF car,o;
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT * INTO e FROM scc.gps_endpoint_raw_v1(p_share,false);
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO scc.gps_mileage_endpoint_v1 AS old(vehicle_id,period_id,share_id,at,lat,lon,acc)
 VALUES(v.vid,v.pid,v.id,e.at,e.lat,e.lon,e.acc)
 ON CONFLICT(vehicle_id) DO UPDATE SET period_id=excluded.period_id,share_id=excluded.share_id,
 at=excluded.at,lat=excluded.lat,lon=excluded.lon,acc=excluded.acc
 WHERE old.period_id<>excluded.period_id OR old.at<excluded.at;
 RETURN true;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_capture_v1(uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_endpoint_clear_period_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF NEW."endedAt" IS NOT NULL THEN DELETE FROM scc.gps_mileage_endpoint_v1 WHERE period_id=NEW.id; END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_clear_period_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER gps_endpoint_clear_period AFTER UPDATE OF "endedAt" ON scc."VehicleOwnershipPeriod"
 FOR EACH ROW EXECUTE FUNCTION scc.gps_endpoint_clear_period_v1();
CREATE FUNCTION scc.gps_endpoint_clear_vehicle_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF NEW."garageId" IS DISTINCT FROM OLD."garageId" OR NEW.status<>'ACTIVE' THEN
 DELETE FROM scc.gps_mileage_endpoint_v1 WHERE vehicle_id=NEW.id; END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_clear_vehicle_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER gps_endpoint_clear_vehicle AFTER UPDATE OF "garageId",status ON scc."Vehicle"
 FOR EACH ROW EXECUTE FUNCTION scc.gps_endpoint_clear_vehicle_v1();
CREATE FUNCTION scc.gps_endpoint_clear_consent_v1() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN DELETE FROM scc.gps_mileage_endpoint_v1 WHERE share_id=OLD.share_id; RETURN OLD; END $f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_clear_consent_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER gps_endpoint_clear_consent AFTER DELETE ON scc.gps_edge_share_consent FOR EACH ROW EXECUTE FUNCTION scc.gps_endpoint_clear_consent_v1();
CREATE FUNCTION scc.gps_mileage_recovery_v2(p_share uuid,p_from timestamptz,p_until timestamptz)
RETURNS TABLE(meters bigint,intervals integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH points AS (
 SELECT q."occurredAt" t,q.latitude::double precision lat,q.longitude::double precision lon,q."accuracyMeters"::double precision acc,
   row_number() OVER(ORDER BY q."occurredAt",q."eventId") AS ordinal
 FROM scc."PersonalLocationPoint" q
 JOIN scc."PersonalLocationShare" h ON h.id=q."shareId"
 JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
 WHERE q."shareId"=p_share
   AND q."occurredAt">=greatest(p_from,h."startedAt",c.consented_at)
   AND q."occurredAt"<=least(p_until,h."endsAt",h."stoppedAt",statement_timestamp())
   AND q."receivedAt"<=least(p_until,h."endsAt",h."stoppedAt",statement_timestamp())
 ), reliable AS (
 SELECT *,lag(t) OVER w earlier,lag(lat) OVER w prior_lat,lag(lon) OVER w prior_lon,
   lag(acc) OVER w prior_acc,lag(ordinal) OVER w prior_ordinal
 FROM points WHERE acc BETWEEN 0 AND 35
 WINDOW w AS (ORDER BY ordinal)
 ), edges AS (
 SELECT *,extract(epoch from t-earlier)::double precision seconds,
   12742000*asin(sqrt(greatest(0.0,least(1.0,power(sin(radians(lat-prior_lat)/2),2)+cos(radians(lat))*cos(radians(prior_lat))*power(sin(radians(lon-prior_lon)/2),2))))) distance_m
 FROM reliable WHERE earlier IS NOT NULL
 ), usable AS (
 SELECT CASE WHEN distance_m>greatest(20.0,acc,prior_acc) THEN distance_m ELSE 0 END counted
 FROM edges WHERE seconds>=12 AND (seconds>150 OR ordinal>prior_ordinal+1)
 AND distance_m<=seconds*(200.0/3.6)
 )
 SELECT round(coalesce(sum(counted),0))::bigint,count(*)::integer FROM usable
$f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_recovery_v2(uuid,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Find the last reliable endpoint preceding the selected next share. A retained point is
-- usable only in the same current period and while its original consent/share survives.
CREATE FUNCTION scc.gps_intershare_chord_v2(p_next uuid)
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
 WHERE h."startedAt"<n.start_at AND h."startedAt">=statement_timestamp()-interval '168 hours'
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
    OR (x."startedAt"<statement_timestamp()-interval '168 hours' AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 rr WHERE rr.share_id=x.id AND rr.endpoint_checked AND NOT rr.endpoint_present))
    OR EXISTS(SELECT 1 FROM scc.gps_endpoint_raw_v1(x.id,false)))))
 )
 )
 SELECT aid,aa,bb,round(CASE WHEN dm>greatest(20.0,aacc,bacc) THEN dm ELSE 0 END)::bigint
 FROM pair WHERE extract(epoch FROM bb-aa)>=12 AND dm<=extract(epoch FROM bb-aa)*(200.0/3.6)
 AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=vid AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt" BETWEEN aa AND bb)
$f$;
REVOKE ALL ON FUNCTION scc.gps_intershare_chord_v2(uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_intershare_sum_v2(p_vehicle uuid,p_period uuid,p_cutoff timestamptz)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH eligible AS MATERIALIZED (
 SELECT h.id,h."startedAt"
 FROM scc."PersonalLocationShare" h
 WHERE h."vehicleId"=p_vehicle AND h."periodId"=p_period AND h."startedAt"<=statement_timestamp()
 AND h."startedAt">=statement_timestamp()-interval '168 hours'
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
REVOKE ALL ON FUNCTION scc.gps_intershare_sum_v2(uuid,uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_mileage_recovery_policy_v1(p_share uuid,p_from timestamptz,p_until timestamptz,p_unbounded boolean)
RETURNS TABLE(meters bigint,intervals integer) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF p_unbounded THEN RETURN QUERY SELECT * FROM scc.gps_mileage_recovery_v2(p_share,p_from,p_until);
 ELSE RETURN QUERY SELECT * FROM scc.gps_mileage_recovery_v1(p_share,p_from,p_until); END IF;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_recovery_policy_v1(uuid,timestamptz,timestamptz,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_intershare_sum_policy_v1(p_vehicle uuid,p_period uuid,p_cutoff timestamptz)
RETURNS bigint LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF scc.gps_endpoint_policy_v1() THEN RETURN scc.gps_intershare_sum_v2(p_vehicle,p_period,p_cutoff); END IF;
 RETURN scc.gps_intershare_sum_v1(p_vehicle,p_period,p_cutoff);
END $f$;
REVOKE ALL ON FUNCTION scc.gps_intershare_sum_policy_v1(uuid,uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Finalization capture runs once per newly qualified row, after bridge calculation.
CREATE FUNCTION scc.gps_endpoint_after_rollup_v1() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF NEW.endpoint_present THEN PERFORM scc.gps_endpoint_capture_v1(NEW.share_id); END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_after_rollup_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER gps_endpoint_after_rollup AFTER INSERT ON scc.gps_mileage_round_v1
 FOR EACH ROW EXECUTE FUNCTION scc.gps_endpoint_after_rollup_v1();
-- Explicit one-time activation seed only from latest currently retained closed-share
-- raw endpoint. No historical distance or rollup update and no data when gate closed.
CREATE FUNCTION scc.gps_endpoint_seed_v1() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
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
 WHERE h."startedAt">=statement_timestamp()-interval '168 hours' AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
 ORDER BY h."vehicleId",e.at DESC,h.id DESC
 LOOP
 IF scc.gps_endpoint_capture_v1(row.id) THEN n:=n+1; END IF;
 END LOOP;
 RETURN n;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_endpoint_seed_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE OR REPLACE FUNCTION scc.gps_current_distance_v2(p_vehicle uuid,p_period uuid,p_base_at timestamptz)
RETURNS TABLE(meters bigint,intervals bigint,missing_rounds bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH policy AS MATERIALIZED (SELECT coalesce((SELECT enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS enabled,coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS cross_enabled), rounds AS MATERIALIZED (
 SELECT h.id,h."startedAt" start_at,least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at,
   p_base_at base_at, s.anchor_at,s.full_m,s.full_intervals,s.after_anchor_m,s.after_intervals,s.share_id finalized_share_id,s.full_gap_m,s.full_gap_intervals,s.after_anchor_gap_m,s.after_anchor_gap_intervals,s.endpoint_checked,
   CASE WHEN s.share_id IS NOT NULL AND h."startedAt">=p_base_at THEN 'full'
        WHEN s.share_id IS NOT NULL AND s.anchor_at=p_base_at THEN 'partial'
        WHEN h."startedAt">=statement_timestamp()-interval '168 hours' THEN 'raw'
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
REVOKE ALL ON FUNCTION scc.gps_current_distance_v2(uuid,uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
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
 WHERE h."startedAt">=statement_timestamp()-interval '168 hours'
 AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
 ORDER BY h."startedAt",h.id LIMIT 100) c
 CROSS JOIN LATERAL scc.gps_intershare_chord_v2(c.id) b ON CONFLICT DO NOTHING;
 ELSIF coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) THEN
 INSERT INTO scc.gps_intershare_distance_v1(previous_share_id,next_share_id,vehicle_id,period_id,from_at,until_at,meters)
 SELECT p.id,c.id,c."vehicleId",c."periodId",b.from_at,b.until_at,b.meters
 FROM (SELECT h.id,h."vehicleId",h."periodId",h."startedAt"
 FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent cc ON cc.share_id=h.id
 WHERE h."startedAt">=statement_timestamp()-interval '168 hours'
 AND least(h."endsAt",h."stoppedAt")<=statement_timestamp()-interval '2 minutes'
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
 ORDER BY h."startedAt",h.id LIMIT 100) c
 CROSS JOIN LATERAL (SELECT h.id,h."startedAt" FROM scc."PersonalLocationShare" h WHERE h."vehicleId"=c."vehicleId" AND h."periodId"=c."periodId"
 AND (h."startedAt",h.id)<(c."startedAt",c.id) ORDER BY h."startedAt" DESC,h.id DESC LIMIT 1) p
 CROSS JOIN LATERAL scc.gps_intershare_chord_v1(p.id,c.id) b
 WHERE p."startedAt">=statement_timestamp()-interval '168 hours'
 ON CONFLICT DO NOTHING;
 END IF;

 WITH policy AS MATERIALIZED (SELECT coalesce((SELECT enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS enabled), candidates AS MATERIALIZED (
   SELECT h.id,h."vehicleId",h."periodId",h."startedAt",least(h."endsAt",h."stoppedAt") end_at
   FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
   WHERE h."startedAt">=statement_timestamp()-interval '168 hours'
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
REVOKE ALL ON FUNCTION scc.gps_mileage_finalize_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
