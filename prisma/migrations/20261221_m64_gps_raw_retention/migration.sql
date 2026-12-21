BEGIN;
-- Raw phone GPS stays private for 30 days from server receipt.
-- Keep expiresAt (24-hour visibility), the history query, and all writer grants unchanged.
SET LOCAL lock_timeout = '5s';
CREATE INDEX IF NOT EXISTS "PersonalLocationPoint_retention_30d_idx"
 ON scc."PersonalLocationPoint" ("receivedAt","shareId","eventId");
CREATE OR REPLACE FUNCTION scc.b09_expire_personal_location_points()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $retention$
DECLARE affected integer;
BEGIN
 WITH due AS (
   SELECT "shareId","eventId" FROM scc."PersonalLocationPoint"
   WHERE "receivedAt" <= statement_timestamp() - interval '720 hours'
   ORDER BY "receivedAt","shareId","eventId" LIMIT 1000 FOR UPDATE SKIP LOCKED
 )
 DELETE FROM scc."PersonalLocationPoint" p USING due
 WHERE p."shareId"=due."shareId" AND p."eventId"=due."eventId";
 GET DIAGNOSTICS affected=ROW_COUNT;
 RETURN affected;
END $retention$;
ALTER FUNCTION scc.b09_expire_personal_location_points() OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_expire_personal_location_points()
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
