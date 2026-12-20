# M57: owner maps and notifications, closed release

## What this delivers
Promote the qualified source and one additive migration without enrolling devices, enabling GPS, exposing map history, or sending notifications. Existing GPS and vehicle behavior stay as-is. M57 builds six private SQL-owned metadata tables (profiles, runs, incidents, consent, subscriptions, deliveries) and a private view; the raw position store stays canonical. No start/stop or recipient change occurs with all new switches off. No new Staging service, cost change, or public APK upload.

- Base: e9013173bfcad9c6cd43a5f0ffe3114b85af77fd, verify live GitHub main and both deployment revisions before publication.
- M57: prisma/migrations/20261220_m57_owner_route_watch_closed/migration.sql. Its trigger is installed disabled; RLS is enabled with no public or runtime application grants. It does not transform or backfill business rows.
- Use an exact migration set: 62 currently applied, 63 after this change, with no pending migration in the closed package. M45 is intentionally parked; never apply it through an unfiltered Prisma deploy.
- Keep SCC_OWNER_ROUTE_WATCH_ENABLED and SCC_OWNER_ROUTE_PUSH_ENABLED off; no route push keys configured. Keep VITE_SCC_OWNER_ROUTE_WATCH_ENABLED, VITE_SCC_OWNER_ROUTE_PUSH_ENABLED, and VITE_SCC_ROUTE_WATCH_NATIVE_CONSENT off. Do not modify existing GPS, commerce, or evidence flags. Preserve existing signed APK/asset links and download behavior. No replacement APK is required while the native route opt-in marker is off.

## Evidence already qualified
2026-12-20 23:27 ICT: Huawei on Android received one real SmartCarConnect Web Push while asleep, using the USB-only fixture and a fabricated incident. Tap led to the authenticated fixture inbox and synthetic map. The trigger and its ACLs are tested separately on loopback; this is not a Production or real-driver route trial. The fixture service and USB port mapping were removed. In that run the last UI opt-out was attempted but not confirmed by the device; the local service held no persistent subscription after teardown. The server-side revoke and no-send behavior is covered by regression tests. Do not retest existing five-minute GPS cadence for closed publication.

## Before publishing (separate approval)
Confirm exact approved changes and no unrelated pending migration. Use the existing encrypted backup + isolated restore path and a fresh read-only check on the current hosted database. Prepare a restricted migration role for the exact sequence, close the role after use, and prove the database is still closed with qualification/route-watch/m57-closed.test.sql. Before updating main, verify both live deployment revisions and the existing APK binding remain known. Advance main non-force; publish the exact new main on Vercel and Render; compare actual public revisions to main and readiness. The new read and notification endpoints must return 404 while gates are off. If checks fail, hold publication and preserve earlier app revisions; the additive, disabled M57 schema is not a reason to roll back data destructively.

## Later activation is not in this release
A signed, higher-version Android build with the new consent disclosure and a new narrowly scoped, explicitly authorized Production trial are required. Ensure race-safe recheck and rollback of live grants and trigger state, no monitoring without consent, and protected cleanup for route data. Do not turn on the current system-wide flags for a one-car scope without implementing and verifying that scope at server and database boundaries first.
