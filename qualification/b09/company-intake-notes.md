# §20Y: accept provider intake against an existing company vehicle

Candidate only. No changes to any environment, migration ledger, database data,
privileges, or release gates. This is an additive scope within the existing A16
authenticated flow: provider drafts and invites a verified account; the recipient
may attach those facts to a car the recipient already owns, including an exact
company-owned car, without creating another vehicle.

- The authenticated inbox lists active company-owned vehicles only for the
  recipient's explicitly owned organizations, using existing A17 current
  ownership semantics. Vehicle ID, company ID, and current ownership-period ID
  are all bound on claim; mixed-use private cars are not company-owned choices.
- Explicitly choose the company car. On the server require recipient match,
  live session, active company/owner/vehicle, and current exact ownership period.
  The company path cannot create a car and never matches names or plates.
- Default company sharing is BASIC in the UI. The server requires an explicit
  list of BASIC, ODOMETER, SERVICE, and/or COMPLIANCE; it never grants FUEL,
  expenses, or location on this path. Canonical import remains separately
  opt-in, with original A16 conflict and atomicity behavior. An existing active
  provider relationship is not widened or replaced; revocation is not reversed.
- The inbox list is capped at 250 and the UI warns when not complete; no fallback
  creates or picks a different target. Larger listings need scoped pagination.

The SQL uses a function replacement candidate and does not run as a migration.
Do not apply it until the same-commit app has a closed-by-default company-intake
gate in front of new company claim fields and inbox projection. The intake action
is still `claim`; `companyId` and `periodId` are present only for company
claim; do not accept either without gating. Keep A16 personal path online.
Before approved delivery, review the deployed A16 definition and its ACL against
source, rehearse rollback and actual canonical writes on a full disposable Phase
1 schema, then verify selected scopes, legacy intake, and UI under verified
separate accounts. Do not apply this candidate through DEV in isolation.

## Evidence

- `company-intake-local.mjs`: run with PGlite in disposable local PG-WASM. Uses
  the actual candidate function and original A17 owner-authority helper with
  representative synthetic tables and strict fixture writers. Checks authority
  resolution, forged/stale and cross-company choices, provider scope, canonical
  vehicle/period and prior history, imports, immutable active link scope,
  conflict rollback, retry, revocation, and legacy personal existing-car claim.
- Changed TSX parsed successfully. Not a full migrated-native PostgreSQL test,
  hosted acceptance, browser interaction, or proof of real customer data.
