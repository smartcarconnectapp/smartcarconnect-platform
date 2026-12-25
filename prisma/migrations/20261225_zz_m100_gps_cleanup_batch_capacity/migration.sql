-- Increase only the existing enabled capture-day cleanup batch capacity.
BEGIN;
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
   ORDER BY p.capture_day LIMIT 10000 FOR UPDATE OF p SKIP LOCKED
  ) q
  WHERE v.cutoff IS NOT NULL LIMIT 10000
 )
 DELETE FROM scc."PersonalLocationPoint" p USING due
 WHERE p."shareId"=due."shareId" AND p."eventId"=due."eventId";
 GET DIAGNOSTICS affected=ROW_COUNT;
 RETURN affected;
END $retention$;
COMMIT;
