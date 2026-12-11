-- A07 operator-only activation template. Do not run until separate exact DEV authority,
-- worker credential/role/TLS, VAPID config, plan headroom and provider gate are verified.
-- Install pg_cron and pg_net only under approved provider operation. Provision a random
-- SCC_PUSH_CRON_SECRET in Render and a Vault secret named scc_a07_cron_secret out of band.
DO $a07$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_extension WHERE extname='pg_cron') OR NOT EXISTS(SELECT 1 FROM pg_extension WHERE extname='pg_net') THEN RAISE EXCEPTION 'qualified extensions required';END IF;
 IF (SELECT count(*) FROM vault.decrypted_secrets WHERE name='scc_a07_cron_secret' AND length(decrypted_secret)>=43)<>1 THEN RAISE EXCEPTION 'qualified scheduler secret required';END IF;
 IF EXISTS(SELECT 1 FROM cron.job WHERE jobname='scc-a07-notification-dev') THEN RAISE EXCEPTION 'existing scheduler requires reconciliation';END IF;
END $a07$;
SELECT cron.schedule('scc-a07-notification-dev','17 * * * *',$job$
 SELECT net.http_post(url:='https://smartcarconnect-platform.onrender.com/internal/notifications/tick',
 headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='scc_a07_cron_secret')),
 body:='{}'::jsonb,timeout_milliseconds:=120000);
$job$);
-- Stop: SELECT cron.unschedule('scc-a07-notification-dev'); disable worker separately.
