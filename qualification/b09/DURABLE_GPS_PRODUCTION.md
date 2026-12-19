# Durable phone GPS, closed-gate foundation
Blueprint §21A is the product authority; this candidate is a read-only contract, not a release.

- Reuse SCC's authenticated live session and exact Phase 1 vehicle, scope and ownership period. No trial UUID, manual per-car row, device key, coordinate or user-supplied role participates in this eligibility decision.
- Distinguish eligibility to enroll, an actual enrolled handset, explicit consent to share for this trip, permission to write fresh GPS, and permission to read detailed location. None implies the next.
- The driver can enroll for an assigned vehicle but cannot read precise coordinates. A company context does not gain precise read access to a privately owned vehicle linked for company use. Ownership period and current scope are checked again at each sensitive action.
- Do not grant production traffic to this function or add a writer here. Next integrate protected B01 handset enrollment and revocation, short per-session authority, stop/retry fencing, and role-filtered owner map. Do not reuse B09 pilot credentials or open bypass paths just to preserve a pilot APK.

## PostgreSQL acceptance cases for this contract
1. Owner + live session + current canonical vehicle/scope/period returns exactly one eligible row; precise read allowed only in the actual owning scope.
2. Company owner driving a company-owned car is eligible and may read; a valid company-use link on a private car does not allow precise read in the company context.
3. Assigned driver gets enrollment eligibility and no precise-read privilege. Provider, revoked driver, inactive account, stale session, wrong subject/session pair, wrong vehicle, wrong scope and superseded ownership period return no row.
4. Null identifiers and ambiguous admission return no row. No change to vehicles, business data, handset rows, telemetry, or runtime grants.
5. Run all policy cases against actual PostgreSQL in isolation before wiring an endpoint; reuse the already verified Huawei lock-screen and APK return evidence only for unchanged behavior.
