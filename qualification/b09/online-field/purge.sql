-- This file is only run against this fresh disposable cluster.
DO $purge$ BEGIN
 IF current_database() <> 'scc' OR inet_server_addr() <> inet '127.0.0.1' OR inet_server_port() <> 5434
 THEN RAISE EXCEPTION 'Not the disposable database'; END IF;
END $purge$;
TRUNCATE TABLE auth.users, scc."AppUser" CASCADE;
DO $verify$ BEGIN
 IF EXISTS (SELECT FROM scc."Garage") OR EXISTS (SELECT FROM scc."TelemetryObservation")
 THEN RAISE EXCEPTION 'Disposable database is not empty'; END IF;
END $verify$;
