# B09: Phase 1 account and vehicle to Phase 2 GPS

This is a local engineering candidate based on 222c1f3. Do not run its SQL in shared DEV or Production. The original B01 Android source, schema migration M42 and schema migration M43 remain unchanged. The B09 routes and web flow remain off unless their B01 and B09 gates are on.

## Single user journey
- Owner uses the existing signed-in fleet workspace to assign the existing driver and vehicle. Owner sets a bounded GPS work window on the assignment; the backend requires an existing organization tracking policy and never silently creates one.
- Driver taps the sign-in button in Android. The same SmartCarConnect website authenticates the existing account and shows only its live driver assignments. Driver chooses the vehicle and expressly consents. No code, QR, USB or VPN is part of the user journey.
- A one-time two-minute grant returns via the verified Android HTTPS App Link. Browser receives only a SHA-256 challenge, not the native verifier or device secret. Native verifies the return state, redeems with verifier and binds the existing B01 device credential. The same grant cannot bind a different device and can acknowledge a retransmission by the same device. The browser session is rechecked on redemption; an existing active phone cannot silently be replaced.
- Native has explicit work Start/Stop, not an automatic start. Existing M43 work authority, revocation, work windows and tenant scope remain in force. The owner views points in the same vehicle/assignment scope.

## Local qualification
- In the separate Windows worktree, run apps/api npm build and qualification/b09/Run-Isolated-ProtectedIngress.ps1 -Mode AccountNative.
- Local synthetic identity adapter with actual PostgreSQL 17; original ledger remains 50. The real Phase 1 fleet API assigns an existing car. Real driver/owner/other-tenant calls verify scope, provider-session binding, explicit consent, verifier checks, one phone, bounded scheduling from existing policy, idempotency, deduplication, owner history, stop and withdrawal. The isolated cluster is removed afterward. This is not a signed-in live Google or physical handset receipt.
- Web typecheck/build with both VITE flags stated below; existing scoped service and saved-product API regression tests. No claim that every Phase 1 production journey was re-exercised.
- Android overlay is in qualification/b09/account-android; rebuild with Build-Account-Android.ps1. Earlier B00/B01 and Wi-Fi receipts remain separate.

## Gate before actual hosted acceptance
1. Prepare isolated HTTPS web/login + API/PostgreSQL. Existing live DEV and Production assets and data must stay unchanged. Use named staging-only accounts that first establish their normal Phase 1 role; reuse the same accounts for Phase 2.
2. Bind the return origin and signed package app.smartcarconnect.b09accountcandidate with /.well-known/assetlinks.json for the chosen signing key. The predeclared test web hostname is not assumed live; the existing online staging gateway does not yet serve this integrated web/API. Verify Android opens the App Link on the actual Huawei without a fallback clipboard path. Do not expose or log grant URL fragments, bearer values, or real coordinates.
3. Install candidate SQL only through the isolated staging deployment path. Configure the staging-only identity provider allowlist; set SCC_B01_ANDROID_ENABLED, SCC_B09_ACCOUNT_ENROLL_ENABLED and matching VITE flags for the integrated rehearsal only; configure the existing B02/B03 owner panel gates. Verify writer closed on all non-staging destinations.
4. Run synthetic identity and GPS proof on the exact hosted pair first. Then the owner can repeat the same journey on an actual Huawei over SIM without USB, Wi-Fi or VPN. Keep screen-off settings explicit, no employee tracking, enforce a stop deadline, purge test points and revoke test access afterward.
5. Leave unresolved production release, real employee monitoring, iOS, GPS hardware, and commercial acceptance out of scope.
