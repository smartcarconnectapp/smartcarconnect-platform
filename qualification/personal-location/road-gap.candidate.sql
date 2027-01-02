-- Local candidate only, scoped to confirmed cross-share gaps, not same-share offline data.
-- Keep direct meters as the canonical fallback. No line or coordinates persisted.
ALTER TABLE scc.gps_intershare_distance_v1 ADD COLUMN road_meters bigint,
 ADD CONSTRAINT road_gap_plausible CHECK(road_meters IS NULL OR
  (meters>0 AND road_meters>=meters AND road_meters<=greatest(4*meters,meters+350)
   AND road_meters*3.6<=130*extract(epoch from until_at-from_at)));

CREATE FUNCTION scc.road_gap_review_v1(sub uuid,sid uuid,vid uuid,pid uuid,observed uuid,
 expected text DEFAULT NULL,proposed bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $review$
DECLARE r record; stamp text; elapsed double precision;
BEGIN
 IF scc.gps_current_mileage_admitted_v2(sub,sid,vid,pid,observed) IS DISTINCT FROM true
   OR NOT EXISTS(SELECT FROM scc.gps_gap_policy_v1 WHERE singleton AND cross_enabled AND endpoint_enabled)
   OR (expected IS NULL)<>(proposed IS NULL)
 THEN RETURN NULL;END IF;
 -- One bounded candidate. Only finalized intervals; no projections while a queue is draining.
 SELECT b.previous_share_id,b.next_share_id,b.from_at,b.until_at,b.meters,
        a.lat AS lat0,a.lon AS lon0,z.lat AS lat1,z.lon AS lon1 INTO r
 FROM scc.gps_intershare_distance_v1 b
 JOIN scc.gps_mileage_round_v1 f ON f.share_id=b.next_share_id
 JOIN scc."PersonalLocationShare" ha ON ha.id=b.previous_share_id
 JOIN scc."PersonalLocationShare" hz ON hz.id=b.next_share_id
 JOIN scc."AppUser" ua ON ua.id=ha."userId" AND ua.status='ACTIVE'
 JOIN scc."AppUser" uz ON uz.id=hz."userId" AND uz.status='ACTIVE'
 CROSS JOIN LATERAL scc.gps_current_anchor_v2(vid,pid,NULL) anchor
 CROSS JOIN LATERAL scc.gps_endpoint_raw_v1(b.previous_share_id,false) a
 CROSS JOIN LATERAL scc.gps_endpoint_raw_v1(b.next_share_id,true) z
 CROSS JOIN LATERAL scc.gps_intershare_chord_v2(b.next_share_id) bridge
 WHERE b.vehicle_id=vid AND b.period_id=pid AND b.from_at>=anchor.at
   AND b.meters>0 AND b.road_meters IS NULL
   AND ha."periodId"=pid AND hz."periodId"=pid AND ha."vehicleId"=vid AND hz."vehicleId"=vid
   AND a.at=b.from_at AND z.at=b.until_at
   AND (bridge.previous_share_id,bridge.from_at,bridge.until_at,bridge.meters)
      =(b.previous_share_id,b.from_at,b.until_at,b.meters)
 ORDER BY b.until_at DESC,b.next_share_id LIMIT 1 FOR UPDATE OF b;
 IF NOT FOUND THEN RETURN NULL; END IF;
 elapsed:=extract(epoch from r.until_at-r.from_at);
 stamp:=encode(sha256(convert_to(jsonb_build_array(sub,sid,vid,pid,observed,r.previous_share_id,
   r.next_share_id,extract(epoch from r.from_at),extract(epoch from r.until_at),r.meters,
   r.lat0,r.lon0,r.lat1,r.lon1)::text,'UTF8')),'hex');
 IF expected IS NULL THEN
  RETURN jsonb_build_object('key',stamp,'direct',r.meters,'seconds',elapsed,
     'anchors',jsonb_build_array(jsonb_build_array(r.lat0,r.lon0),jsonb_build_array(r.lat1,r.lon1)));
 END IF;
 IF expected<>stamp OR proposed<r.meters OR proposed>greatest(4*r.meters,r.meters+350)
    OR proposed*3.6>130*elapsed
    OR scc.gps_current_mileage_admitted_v2(sub,sid,vid,pid,observed) IS DISTINCT FROM true
 THEN RETURN NULL; END IF;
 UPDATE scc.gps_intershare_distance_v1 SET road_meters=proposed
 WHERE previous_share_id=r.previous_share_id AND next_share_id=r.next_share_id AND road_meters IS NULL;
 IF NOT FOUND THEN RETURN NULL;END IF;
 RETURN '{"applied":true}'::jsonb;
END $review$;
REVOKE ALL ON FUNCTION scc.road_gap_review_v1(uuid,uuid,uuid,uuid,uuid,text,bigint)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- M99 definition, changing just the selected measure on an already-finalized gap.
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
 SELECT s.from_at a,s.until_at b,coalesce(s.road_meters,s.meters) m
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
