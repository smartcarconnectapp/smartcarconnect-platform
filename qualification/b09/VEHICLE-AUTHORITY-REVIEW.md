# B09 vehicle rights review before bundled handoff

Review of baseline `78294dd74abed7af3df7ccd4902c411b028c36e8`. Local engineering
review only. No DEV change, location collection or Production action.

## User flow to retain

1. Sign in to SmartCarConnect once. Show eligible vehicles, grouped by private
   and company context. A linked private car is the same car, not a duplicate
   registration or transfer of ownership. Never silently choose a context.
2. Select a vehicle. Driving eligibility, permission to report from one's
   own phone, and permission to read coordinates are separate decisions.
3. Reuse the linked phone; sharing defaults off. Show its switch and the
   server-confirmed status on the selected vehicle. Only the reporter turns
   their own sharing on/off; respect OS permission, explicit consent and stop.
4. Drivers see only their current assigned vehicles and sharing state, not
   coordinates. An eligible owner can both drive and view their own eligible
   vehicle. The owner can remove authority but cannot start another phone.
5. Check active identity, current ownership period, selected context, applicable
   grant/assignment and consent on the server. Expiry, revocation, unlinking
   and ownership changes must stop new ingestion and remove current access;
   native stop may still acknowledge after revocation. Do not reuse an old
   session across ownership periods.

## What the candidate actually does

| Case | Current source |
|---|---|
| Private owner | Admitted in own personal garage without a driver assignment. |
| Company owner | Admitted in company scope for company cars and currently linked private cars. |
| Company driver | Needs an accepted active driver membership and a live per-car assignment for exactly that scope/use/ownership period. Multiple assigned drivers can be eligible for one car; this is not proof of production support for simultaneous reporting. |
| Fleet manager/finance, family viewer/editor, outsider | Role alone does not admit driving in B09. Fleet management privileges are separate. |
| Personal borrower | Time-bounded invitation logic exists separately; not wired into the bundled B09 Android enrollment/work flow. Family sharing must not substitute for accepting an invitation or starting GPS. |

## Resolve before enabling real-location access beyond the owner trial

- **Visibility on linked private cars:** existing B09 authorization admits
  company owners in company scope, including read access for an assigned
  reporter in that context, while the private vehicle owner does not
  automatically get a company-scope view. The current link confirmation says
  it shares vehicle history/expenses, not precise GPS. Preserve operational
  access but do not treat that link as permission to see location. Recommended
  default: the registered private vehicle owner alone gets detailed location;
  allow a company owner to see coordinates on its own company vehicles, not
  a linked private car unless a separate explicit grant and reporter consent
  are designed and accepted. Apply that rule consistently to B09 current view
  and any activation of B02 current view, B03 history, and derived outputs.
- Keep the household/borrower case visible as a separate product path, not a
  company role. Reuse the existing invitation candidate when wiring this up.
- Keep the owner’s scope and the reporter’s control separate in the UI.
  Match the vehicle, ownership period and current context on all reads/writes.
  Decide which owner surface shows company-trip location for a privately owned
  vehicle before broadening access. Do not bridge both contexts implicitly.

## Evidence

`review-vehicle-access.local.mjs`: 20/20 in disposable local PostgreSQL
(PGlite) against the exact B09 admission helper and A17 current-use helper,
with minimized synthetic Phase 1 tables. Tests company and personal owners,
two drivers on the same car, one driver eligible for two cars, wrong roles,
other context, expiry, revocation, unlinking and ended ownership. This tests
driving admission, not hosted RLS, hardware, or the proposed new visibility
rule. B09 latest/status/handset control evidence inherits the existing bundle
tests; no repeat of physical GPS trials was needed for this review.
