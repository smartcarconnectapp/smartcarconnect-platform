-- Separate publication operation, after the Owner authorizes M91 and backup/restore passes.
-- Do not alter or replace the existing raw retention job.
BEGIN;
DO $guard$
DECLARE j record; cmd text:='SELECT scc.gps_mileage_finalize_v1();';
BEGIN
 IF current_user<>'postgres' OR NOT pg_has_role(current_user,'scc_migration_login','USAGE') THEN RAISE EXCEPTION 'approved cron administrator required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_extension WHERE extname='pg_cron') OR to_regprocedure('scc.gps_mileage_finalize_v1()') IS NULL THEN RAISE EXCEPTION 'M91 or cron missing'; END IF;
 IF NOT has_function_privilege(current_user,'scc.gps_mileage_finalize_v1()','EXECUTE') THEN RAISE EXCEPTION 'cron finalize inaccessible'; END IF;
 SELECT jobname,schedule,command,active,username INTO j FROM cron.job WHERE jobname='scc-gps-mileage-finalize-v1';
 IF FOUND THEN
  IF j.schedule<>'2-59/5 * * * *' OR j.command<>cmd OR j.username<>current_user OR NOT j.active THEN RAISE EXCEPTION 'unexpected mileage job existing'; END IF;
 ELSE
  PERFORM cron.schedule('scc-gps-mileage-finalize-v1','2-59/5 * * * *',cmd);
 END IF;
END $guard$;
COMMIT;