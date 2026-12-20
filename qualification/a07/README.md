# A07 personal in-app notifications

Source follows exact b1bb83d3b544800382cf6ce85efdb1233889216f. This is a proposed, separately gated addition. It reads canonical maintenance and current ownership period; a selected vehicle's list is isolated, while category preferences are shared across personal cars on the same account. The panel evaluates reminders on open or refresh (and after a preference/ack change); it does not schedule deliveries or notify when closed. Company and delegated-driver notifications are outside this candidate.

No existing migration, A08 M13, PA02 commerce browser push, worker/cron, Service Worker, or deployment settings changed. Keep both SCC_A07_IN_APP_ENABLED and VITE_SCC_A07_IN_APP_ENABLED unset until separately authorized. Do not run the proposed M45 on a hosted database or enable routes on hosted services without prior approval.

Checks: API npm run build, npm test; web npm run build; isolated PostgreSQL only: apply the original migration ledger unchanged then M44 and M45, and run qualification/a07/personal-notifications.test.sql. Do not run that fixture against a hosted database.
