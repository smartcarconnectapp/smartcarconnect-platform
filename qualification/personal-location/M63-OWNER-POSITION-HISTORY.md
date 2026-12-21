# M63 — Owner GPS point history

This is a read-only history panel on a canonical owned vehicle. It does not change GPS ingestion, sharing consent, retention, driver access, routes, alerts, or the Android package.

- Fetch only after an owner explicitly opens history; do not cache values outside the panel.
- Use the existing samples for the exact current vehicle/ownership period. Show up to 100 unexpired samples from the previous 24 hours, including stopped shares with retained data and authorized reporters.
- Show each actual sample as a point and time. Never draw a road route or interpolate a missing point. A different share or interval over seven minutes marks a gap; stationary reports remain separate records in the timeline.
- Gate the web with `VITE_SCC_OWNER_POSITION_HISTORY_ENABLED` and the API with `SCC_OWNER_POSITION_HISTORY_ENABLED`. Both default closed; M63 does not grant execution to any runtime role. A separate authorized rollout is required before granting execution of only `scc.owner_position_history(uuid,uuid,uuid,uuid,uuid,text)` to the trusted application login. Keep GPS writers and route/alert features unchanged.

Verification: `qualification/personal-location/m63-owner-position-history.test.sql` (isolated loopback only), `apps/api/tests/owner-position-history.test.mjs`, and `apps/web/tests/owner-position-history.spec.ts` (with the local UI and tiles flags).
