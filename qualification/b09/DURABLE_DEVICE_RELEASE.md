# B09 durable device release candidate — GPS closed

This package is a qualification artifact, not a deploy or a migration. No runtime wiring, DCL grants, feature config, APK, device allowlist, or GPS route is included. The web cache prerequisite is PR #139; the attended Huawei evidence at fcc27e1 is not production evidence.

## Contract

- The signed-in SmartCarConnect session and exact canonical vehicle, scope and ownership period govern initial enrollment. The adapter contains no test account or DEV deadline. SQL owns authorization; APP does not trust role or identity from the payload.
- Once enrolled, a valid existing handset can renew inside the final seven days without pairing again. An expired or revoked credential cannot silently renew. A signed-in account can revoke only its own handset; retry preserves the original revocation time. An organization owner revokes vehicle access separately, not another person's handset.
- Enrollment and renewal do not start sharing or grant access to GPS. Legacy B01/attended GPS switches make this candidate adapter unavailable; production GPS ingestion is outside this candidate.
- Device and proof secrets stay off URLs and logs. The HTTP contract returns only status and expiry when needed. Default database permissions stay closed.

## Evidence and remaining work

- `node --experimental-strip-types --test durable-device-release.test.mjs` covers default-off behavior, authenticated issue binding, authenticated revoke, and cross-account denial forwarding. PostgreSQL fixture exercises issuance, one-time claim, same-device rotation, old/revoked credential denial, cross-account revoke isolation and closed ACLs. The isolated test intentionally substitutes the existing Phase 1 admission interface; do not apply the test SQL to an existing database.
- Qualify the actual main schema dependency by resolving `vehicle-drive-admission-candidate.sql` against the exact migration ledger. Establish dedicated least-privilege service wiring and abuse/retention controls for the new route (enrollment limits, rate limits and expired challenge cleanup).
- Build the real Android app with its approved production package, signing and verified first-party origins; test enrollment, renewal, and revoke on release-candidate Android against isolated staging before any Production enablement. Deploy and verify exact main for frontend and backend separately only within approved scope. No proprietary data or test credentials belong in release configuration.
