BEGIN;
DO $g$ DECLARE n int; BEGIN
 UPDATE scc.gps_gap_policy_v1 SET enabled=true,cross_enabled=true WHERE singleton AND enabled=false AND cross_enabled=false;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'M97 exact closed gate expected'; END IF;
END $g$;
COMMIT;
