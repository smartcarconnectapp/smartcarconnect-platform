# Blueprint §20Y: full PostgreSQL qualification receipt

2026-12-19 ICT. Source bundle `e0c8f945062892dc9797e531806413004d976c64` plus the
read-scope checkbox correction and test source in this commit. No protected
branch moved. No hosted database, real account, real GPS, deployment, or APK
operation was used. Fixture cluster and database were disposable, loopback-only,
run under a non-root user, and stopped and removed after qualification.

## Actual native PostgreSQL 17.12

- GitHub object identity and byte counts checked for 66 source files. Replayed
  all 50 exact SQL migration files in source order (through M43) on native
  PostgreSQL after the existing A01 provider fixture. This was SQL replay,
  not a Prisma deploy or hosted ledger check.
- Verified 141/141 SCC base tables with RLS enabled before candidate overlays;
  added one RLS-protected invitation table in the isolated candidate. Mirrored
  DEV migration-owner object ownership, applied scoped source as that role,
  verified the existing A16 function owner and ACL did not change, and
  separately proved closed visitor/app permissions before the optional grant.
- Personal-driver invitations: actual `personal-drive-invitation-native.test.sql`
  with full schema passed, including session/account, family non-promotion,
  period-bound driver admission, multiple invitees, expiry window, and revocation.
- Existing A16 regression suite passed: two-way invitations, category isolation,
  independent revocation, canonical claim/writes, and 2,000 synthetic links with
  safe filters.
- New `company-intake-full-native.test.sql` used actual Phase 1 writers:
  verified owner claims existing company car/period, real insurance-expiry and
  service rows, audit attribution, exact retry without duplicate car/facts,
  denied wrong recipient, wrong/old period, wrong/private vehicle and fuel.
  Older service outside verified company ownership was rejected atomically, with
  no partial expiry write and the pending source invitation left intact.
  Candidate runtime grants were checked; no observations or mobile tracking
  sessions were created.
- Checkbox regression reproduced by code review: first company choice used
  legacy broad category defaults. Fixed it to preserve exactly the checked
  authorized categories; the focused test covers opt-in, toggle off, forbidden
  groups, and preserving legacy personal behavior. Server default-closed
  company-intake guard test remains passing.

## Delivery boundary

This is engineering qualification, not DEV or physical acceptance. Before an
authorized bundled DEV trial, verify exact deployed baseline/ACLs, deploy and
confirm the closed-gate application before applying overlays, then exercise both
invitation flows with authorized test accounts. Keep real-location collection
and GPS gates closed unless separately approved. Preserve previous valid GPS
evidence rather than repeating it for this qualification.
