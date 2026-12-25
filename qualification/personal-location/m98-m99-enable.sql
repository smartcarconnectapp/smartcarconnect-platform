BEGIN;
DO $g$ DECLARE n int; BEGIN
 UPDATE scc.gps_gap_policy_v1 SET endpoint_enabled=true WHERE singleton AND enabled AND cross_enabled AND NOT endpoint_enabled;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'M98 exact closed endpoint gate expected'; END IF;
END $g$;
SELECT scc.gps_endpoint_seed_v1();
DO $g$ DECLARE n int; BEGIN
 UPDATE scc.gps_raw_retention_policy_v1 SET enabled=true,activated_at=statement_timestamp() WHERE singleton AND NOT enabled AND activated_at IS NULL;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'M99 exact closed data-day gate expected'; END IF;
END $g$;
COMMIT;
