BEGIN;
-- M97 closed by default. Normal M91 measures and every existing numeric summary remain immutable.
CREATE TABLE scc.gps_gap_policy_v1 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton), enabled boolean NOT NULL DEFAULT false
);
INSERT INTO scc.gps_gap_policy_v1(singleton,enabled) VALUES(true,false);
ALTER TABLE scc.gps_gap_policy_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_gap_policy_v1 FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_gap_policy_migration ON scc.gps_gap_policy_v1 FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_gap_policy_v1 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- NULL on earlier or disabled finalizations means recovery not measured; never backfill.
ALTER TABLE scc.gps_mileage_round_v1 ADD COLUMN full_gap_m bigint CHECK(full_gap_m>=0),
 ADD COLUMN full_gap_intervals integer CHECK(full_gap_intervals>=0),
 ADD COLUMN after_anchor_gap_m bigint CHECK(after_anchor_gap_m>=0),
 ADD COLUMN after_anchor_gap_intervals integer CHECK(after_anchor_gap_intervals>=0),
 ADD CONSTRAINT gps_gap_rollup_presence CHECK (num_nonnulls(full_gap_m,full_gap_intervals,after_anchor_gap_m,after_anchor_gap_intervals) IN (0,4));
-- Chord lower bound only, no inferred route/intermediate locations; never cross consent/share/cutoff.
-- Raw ordinal detects skipped inaccurate fixes. A normal accepted M91 edge cannot also be recovery.
CREATE FUNCTION scc.gps_mileage_recovery_v1(p_share uuid,p_from timestamptz,p_until timestamptz)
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
 FROM edges WHERE seconds BETWEEN 12 AND 1800 AND (seconds>150 OR ordinal>prior_ordinal+1)
 AND distance_m<=seconds*(200.0/3.6)
 )
 SELECT round(coalesce(sum(counted),0))::bigint,count(*)::integer FROM usable
$f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_recovery_v1(uuid,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;


-- Independent closed gate for distance-only transitions between consented vehicle shares.
ALTER TABLE scc.gps_gap_policy_v1 ADD COLUMN cross_enabled boolean NOT NULL DEFAULT false;
CREATE TABLE scc.gps_intershare_distance_v1 (
 previous_share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 next_share_id uuid NOT NULL UNIQUE REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE CASCADE,
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 from_at timestamptz NOT NULL, until_at timestamptz NOT NULL,
 meters bigint NOT NULL CHECK(meters>=0),
 CHECK(next_share_id<>previous_share_id AND until_at>from_at AND until_at<=from_at+interval '30 minutes')
);
ALTER TABLE scc.gps_intershare_distance_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_intershare_distance_v1 FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_intershare_migration ON scc.gps_intershare_distance_v1 FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_intershare_distance_v1 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Numeric chord only between two adjacent, individually authorized, nonoverlapping shares.
CREATE FUNCTION scc.gps_intershare_chord_v1(p_previous uuid,p_next uuid)
RETURNS TABLE(from_at timestamptz,until_at timestamptz,meters bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH pair AS MATERIALIZED (
 SELECT a.id a_id,b.id b_id,a."vehicleId" vid,a."periodId" pid,
 greatest(a."startedAt",ca.consented_at) a_start,least(a."endsAt",a."stoppedAt",statement_timestamp()) a_end,
 greatest(b."startedAt",cb.consented_at) b_start,least(b."endsAt",b."stoppedAt",statement_timestamp()) b_end
 FROM scc."PersonalLocationShare" a JOIN scc."PersonalLocationShare" b ON b.id=p_next AND b."vehicleId"=a."vehicleId" AND b."periodId"=a."periodId"
 JOIN scc.gps_edge_share_consent ca ON ca.share_id=a.id JOIN scc.gps_edge_share_consent cb ON cb.share_id=b.id
 JOIN scc."Vehicle" v ON v.id=a."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=a."periodId" AND o."vehicleId"=v.id AND o."endedAt" IS NULL AND o."garageId"=v."garageId"
 WHERE a.id=p_previous AND a."startedAt"<b."startedAt" AND least(a."endsAt",a."stoppedAt",statement_timestamp())<=b."startedAt"
 AND NOT EXISTS(SELECT 1 FROM scc."PersonalLocationShare" x WHERE x."vehicleId"=a."vehicleId" AND x."periodId"=a."periodId" AND x.id NOT IN(a.id,b.id)
   AND ((x."startedAt">=a."startedAt" AND x."startedAt"<=b."startedAt") OR (x."startedAt"<a."startedAt" AND least(x."endsAt",x."stoppedAt",statement_timestamp())>a."startedAt")))
 ), endpoints AS (
 SELECT pair.*,a."occurredAt" aa,b."occurredAt" bb,a."accuracyMeters"::double precision aacc,b."accuracyMeters"::double precision bacc,
   12742000*asin(sqrt(greatest(0.0,least(1.0,power(sin(radians((b.latitude-a.latitude)::double precision)/2),2)+cos(radians(a.latitude::double precision))*cos(radians(b.latitude::double precision))*power(sin(radians((b.longitude-a.longitude)::double precision)/2),2))))) dm
 FROM pair
 CROSS JOIN LATERAL (SELECT * FROM scc."PersonalLocationPoint" q WHERE q."shareId"=pair.a_id AND q."occurredAt" BETWEEN pair.a_start AND pair.a_end AND q."receivedAt"<=pair.a_end AND q."accuracyMeters" BETWEEN 0 AND 35 ORDER BY q."occurredAt" DESC,q."eventId" DESC LIMIT 1) a
 CROSS JOIN LATERAL (SELECT * FROM scc."PersonalLocationPoint" q WHERE q."shareId"=pair.b_id AND q."occurredAt" BETWEEN pair.b_start AND pair.b_end AND q."receivedAt"<=pair.b_end AND q."accuracyMeters" BETWEEN 0 AND 35 ORDER BY q."occurredAt",q."eventId" LIMIT 1) b
 )
 SELECT aa,bb,round(CASE WHEN dm>greatest(20.0,aacc,bacc) THEN dm ELSE 0 END)::bigint
 FROM endpoints WHERE extract(epoch from bb-aa) BETWEEN 12 AND 1800
 AND dm<=extract(epoch from bb-aa)*(200.0/3.6)
 AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=vid AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt" BETWEEN aa AND bb)
$f$;
REVOKE ALL ON FUNCTION scc.gps_intershare_chord_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_intershare_sum_v1(p_vehicle uuid,p_period uuid,p_cutoff timestamptz)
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
 CASE WHEN p.stored_id IS NULL AND p.finalized_id IS NULL AND p.raw_order<=100 AND p.previous_start>=statement_timestamp()-interval '168 hours' THEN p.previous_id END,p.id) c
 ON p.stored_id IS NULL AND p.finalized_id IS NULL AND p.raw_order<=100 AND p.previous_start>=statement_timestamp()-interval '168 hours'
 )
 SELECT coalesce(sum(m),0)::bigint FROM inputs
 WHERE a>=p_cutoff AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt" BETWEEN a AND b)
$f$;
REVOKE ALL ON FUNCTION scc.gps_intershare_sum_v1(uuid,uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Durable high-water of the rounded advisory current value, separately from manual observations.
CREATE TABLE scc.gps_current_floor_v1 (
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE CASCADE,
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 anchor_id uuid NOT NULL REFERENCES scc."OdometerRecord"(id) ON DELETE CASCADE,
 cutoff_at timestamptz NOT NULL,
 same_enabled boolean NOT NULL,cross_enabled boolean NOT NULL,
 estimated_km bigint NOT NULL CHECK(estimated_km>=0),
 PRIMARY KEY(vehicle_id,period_id)
);
ALTER TABLE scc.gps_current_floor_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.gps_current_floor_v1 FORCE ROW LEVEL SECURITY;
CREATE POLICY gps_current_floor_migration ON scc.gps_current_floor_v1 FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON scc.gps_current_floor_v1 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.gps_current_distance_v2(p_vehicle uuid,p_period uuid,p_base_at timestamptz)
RETURNS TABLE(meters bigint,intervals bigint,missing_rounds bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH policy AS MATERIALIZED (SELECT coalesce((SELECT enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS enabled,coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS cross_enabled), rounds AS MATERIALIZED (
 SELECT h.id,h."startedAt" start_at,least(h."endsAt",h."stoppedAt",statement_timestamp()) end_at,
   p_base_at base_at, s.anchor_at,s.full_m,s.full_intervals,s.after_anchor_m,s.after_intervals,s.share_id finalized_share_id,s.full_gap_m,s.full_gap_intervals,s.after_anchor_gap_m,s.after_anchor_gap_intervals,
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
 LEFT JOIN LATERAL scc.gps_mileage_recovery_v1(CASE WHEN policy.enabled AND (b.finalized_share_id IS NULL OR b.full_gap_m IS NOT NULL) AND kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end) THEN b.id END,greatest(b.start_at,b.base_at),b.end_at) gap ON policy.enabled AND (b.finalized_share_id IS NULL OR b.full_gap_m IS NOT NULL) AND kind='raw' AND raw_order<=100 AND (b.prior_end IS NULL OR b.start_at>=b.prior_end)
 ), total AS (
 SELECT coalesce(sum(meters),0)::bigint meters,coalesce(sum(intervals),0)::bigint intervals,
 count(*) FILTER(WHERE meters IS NULL OR intervals=0) missing_rounds FROM measures
 )
 SELECT total.meters+CASE WHEN policy.cross_enabled THEN scc.gps_intershare_sum_v1(p_vehicle,p_period,p_base_at) ELSE 0 END,total.intervals,total.missing_rounds FROM total CROSS JOIN policy
$f$;
REVOKE ALL ON FUNCTION scc.gps_current_distance_v2(uuid,uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.gps_mileage_finalize_v1()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE n integer;
BEGIN

 -- Finalize a bridge only for a not-yet-finalized next round. Already-finalized legacy rows are never revisited.
 IF coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) THEN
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
 INSERT INTO scc.gps_mileage_round_v1(share_id,anchor_at,full_m,full_intervals,after_anchor_m,after_intervals,full_gap_m,full_gap_intervals,after_anchor_gap_m,after_anchor_gap_intervals)
 SELECT c.id,a.at,f.meters,f.intervals,coalesce(p.meters,0),coalesce(p.intervals,0),
 CASE WHEN policy.enabled THEN coalesce(g.meters,0) END,CASE WHEN policy.enabled THEN coalesce(g.intervals,0) END,
 CASE WHEN policy.enabled THEN coalesce(gp.meters,0) END,CASE WHEN policy.enabled THEN coalesce(gp.intervals,0) END
 FROM candidates c CROSS JOIN policy
 LEFT JOIN LATERAL scc.gps_current_anchor_v2(c."vehicleId",c."periodId",NULL) a ON true
 CROSS JOIN LATERAL scc.gps_mileage_measure_v1(c.id,c."startedAt",c.end_at) f
 LEFT JOIN LATERAL scc.gps_mileage_measure_v1(c.id,greatest(c."startedAt",a.at),c.end_at) p ON a.at IS NOT NULL AND a.at<c.end_at
 LEFT JOIN LATERAL scc.gps_mileage_recovery_v1(CASE WHEN policy.enabled THEN c.id END,c."startedAt",c.end_at) g ON policy.enabled
 LEFT JOIN LATERAL scc.gps_mileage_recovery_v1(CASE WHEN policy.enabled AND a.at IS NOT NULL AND a.at<c.end_at THEN c.id END,greatest(c."startedAt",a.at),c.end_at) gp ON policy.enabled AND a.at IS NOT NULL AND a.at<c.end_at
 ON CONFLICT (share_id) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT; RETURN n;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_mileage_finalize_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.gps_current_promote_v2() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE prior record; dist record; cutoff timestamptz; chosen uuid; current_km bigint;
BEGIN
 IF NEW.source='CALCULATED' OR NEW."verificationStatus"='REJECTED' OR NEW."occurredAt">statement_timestamp()+interval '1 minute' THEN RETURN NEW; END IF;
 -- The original event write stays a single transaction; never fabricate or rewrite it.
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW."vehicleId"::text||':'||NEW."periodId"::text,92024));
 SELECT * INTO prior FROM scc.gps_current_anchor_v2(NEW."vehicleId",NEW."periodId",NEW.id);
 IF prior.id IS NULL THEN
  chosen:=NEW.id;cutoff:=NEW."occurredAt";
 ELSIF NEW."correctionOfId"=prior.id THEN
  -- Explicit correction of the current reading preserves GPS elapsed since its anchor.
  chosen:=NEW.id;cutoff:=prior.at;
 ELSIF NEW."correctionOfId" IS NOT NULL THEN
  -- Correction to a historical observation does not reset the current value.
  chosen:=prior.id;cutoff:=prior.at;
 ELSIF NEW."resetReason" IS NOT NULL AND NEW."occurredAt">=prior.event_at THEN
  chosen:=NEW.id;cutoff:=greatest(NEW."occurredAt",statement_timestamp());
 ELSE
  SELECT * INTO dist FROM scc.gps_current_distance_v2(NEW."vehicleId",NEW."periodId",prior.at);
  current_km:=prior.km+round(coalesce(dist.meters,0)::numeric/1000)::bigint;
  SELECT greatest(current_km,coalesce((SELECT q.estimated_km FROM scc.gps_current_floor_v1 q CROSS JOIN scc.gps_gap_policy_v1 f WHERE f.singleton AND (f.enabled OR f.cross_enabled) AND q.vehicle_id=NEW."vehicleId" AND q.period_id=NEW."periodId" AND q.anchor_id=prior.id AND q.cutoff_at=prior.at AND q.same_enabled=f.enabled AND q.cross_enabled=f.cross_enabled),current_km)) INTO current_km;
  IF NEW."valueKm">current_km THEN
   chosen:=NEW.id;cutoff:=greatest(NEW."occurredAt",statement_timestamp());
  ELSE
   chosen:=prior.id;cutoff:=prior.at;
  END IF;
 END IF;
 INSERT INTO scc.gps_current_odometer_v2(vehicle_id,period_id,anchor_id,cutoff_at)
 VALUES(NEW."vehicleId",NEW."periodId",chosen,cutoff)
 ON CONFLICT(vehicle_id,period_id) DO UPDATE SET anchor_id=excluded.anchor_id,cutoff_at=excluded.cutoff_at,updated_at=statement_timestamp()
 WHERE scc.gps_current_odometer_v2.anchor_id IS DISTINCT FROM excluded.anchor_id OR scc.gps_current_odometer_v2.cutoff_at IS DISTINCT FROM excluded.cutoff_at;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION scc.gps_current_promote_v2() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.gps_current_mileage_calculate_v2(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_observed uuid)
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
  SELECT a.* FROM owner_scope o CROSS JOIN LATERAL scc.gps_current_anchor_v2(o.vehicle_id,o.period_id,NULL) a
  JOIN LATERAL scc.gps_mileage_actual_v1(o.vehicle_id,o.period_id) observed ON observed.id=p_observed
 )
 SELECT CASE WHEN (SELECT count(*) FROM owner_scope)<>1 THEN '{"status":"denied"}'::jsonb
 WHEN a.id IS NULL THEN '{"status":"unknown"}'::jsonb
 ELSE jsonb_build_object('status','ready','policyVersion',2,'observedRecordId',p_observed,
 'baselineRecordId',a.id,'baselineAt',a.at,'baselineKm',a.km,'estimatedKm',a.km+round(coalesce(d.meters,0)::numeric/1000),
 'recordedDistanceKm',round(coalesce(d.meters,0)::numeric/1000,2),'missingRounds',coalesce(d.missing_rounds,0),
 'approximate',coalesce(d.meters,0)>0,'asOf',statement_timestamp()) END
 FROM (SELECT 1) z LEFT JOIN anchor a ON true
 LEFT JOIN LATERAL scc.gps_current_distance_v2(p_vehicle,p_period,a.at) d ON a.id IS NOT NULL
$f$;
REVOKE ALL ON FUNCTION scc.gps_current_mileage_calculate_v2(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.gps_current_mileage_admitted_v2(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_observed uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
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
  SELECT a.* FROM owner_scope o CROSS JOIN LATERAL scc.gps_current_anchor_v2(o.vehicle_id,o.period_id,NULL) a
  JOIN LATERAL scc.gps_mileage_actual_v1(o.vehicle_id,o.period_id) observed ON observed.id=p_observed
 )
 SELECT (SELECT count(*) FROM owner_scope)=1 AND EXISTS(SELECT 1 FROM anchor)
$f$;
REVOKE ALL ON FUNCTION scc.gps_current_mileage_admitted_v2(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE OR REPLACE FUNCTION scc.gps_current_mileage_v2(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_observed uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE j jsonb; same_on boolean:=false; cross_on boolean:=false; anchor uuid; cutoff timestamptz; km bigint; floor_km bigint; baseline bigint;
BEGIN
 SELECT enabled,cross_enabled INTO same_on,cross_on FROM scc.gps_gap_policy_v1 WHERE singleton;
 IF NOT (coalesce(same_on,false) OR coalesce(cross_on,false)) THEN RETURN scc.gps_current_mileage_calculate_v2(p_subject,p_session,p_vehicle,p_period,p_observed); END IF;
 -- Cheap same owner/observed-anchor guard avoids a full GPS sum and prevents unauthorized vehicle locks.
 IF NOT coalesce(scc.gps_current_mileage_admitted_v2(p_subject,p_session,p_vehicle,p_period,p_observed),false)
 THEN RETURN scc.gps_current_mileage_calculate_v2(p_subject,p_session,p_vehicle,p_period,p_observed); END IF;
 -- The M92 promotion trigger takes this exact vehicle-period lock.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_vehicle::text||':'||p_period::text,92024));
 SELECT enabled,cross_enabled INTO same_on,cross_on FROM scc.gps_gap_policy_v1 WHERE singleton FOR SHARE;
 j:=scc.gps_current_mileage_calculate_v2(p_subject,p_session,p_vehicle,p_period,p_observed);
 IF j->>'status' IS DISTINCT FROM 'ready' OR NOT (coalesce(same_on,false) OR coalesce(cross_on,false)) THEN RETURN j; END IF;
 anchor:=(j->>'baselineRecordId')::uuid;cutoff:=(j->>'baselineAt')::timestamptz;
 km:=(j->>'estimatedKm')::bigint;baseline:=(j->>'baselineKm')::bigint;
 SELECT estimated_km INTO floor_km FROM scc.gps_current_floor_v1
 WHERE vehicle_id=p_vehicle AND period_id=p_period AND anchor_id=anchor AND cutoff_at=cutoff AND same_enabled=same_on AND cross_enabled=cross_on;
 -- No write on unchanged/lower reads. A new legitimate manual anchor has a distinct key.
 IF km>baseline AND (floor_km IS NULL OR km>floor_km) THEN
  INSERT INTO scc.gps_current_floor_v1 AS f(vehicle_id,period_id,anchor_id,cutoff_at,same_enabled,cross_enabled,estimated_km)
  VALUES(p_vehicle,p_period,anchor,cutoff,same_on,cross_on,km)
  ON CONFLICT(vehicle_id,period_id) DO UPDATE SET anchor_id=excluded.anchor_id,cutoff_at=excluded.cutoff_at,same_enabled=excluded.same_enabled,cross_enabled=excluded.cross_enabled,estimated_km=excluded.estimated_km WHERE (f.anchor_id,f.cutoff_at,f.same_enabled,f.cross_enabled) IS DISTINCT FROM (excluded.anchor_id,excluded.cutoff_at,excluded.same_enabled,excluded.cross_enabled) OR excluded.estimated_km>f.estimated_km;
 ELSIF floor_km>km THEN
  j:=j||jsonb_build_object('estimatedKm',floor_km,'approximate',true);
 END IF;
 RETURN j;
END $f$;

COMMIT;
