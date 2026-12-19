# B09 bundled owner + assigned-driver GPS UX

This is a source candidate, not a deployment. Keep the owner switch beside the GPS
pin and release the driver workspace in the same batch. Do not enable location
capture, extend a past test, or deploy any intermediate commit.

## User paths

- Driver: enter the existing company context, choose an assigned vehicle, connect
  the phone once, then use the share switch from that vehicle. Shows confirmed
  ON/OFF, pending state and delivery warning only. No coordinates, map, or
  coordinate copy action. Existing trip records and other allowed tasks stay.
- Owner: can view position for the current authorized vehicle/context. When
  viewing a driver's session rather than their own, controls are read-only;
  the owner cannot start, stop or enroll the driver's phone.
- The company assignment may cover a company car or a private car shared with
  the company under the existing valid shared-use grant. No permissions are
  inferred merely from a personal family share; personal guest invitation
  integration is not included in this batch.

## Pairing, consent and data boundaries

- Both roles reuse the same sign-in, one-tap Android handoff and verified
  phone credential. No background capture without an explicit share ON.
- Driver only calls the authenticated status endpoint. That SQL branch does
  not build coordinates. A direct request to the position-detail endpoint
  as a driver is denied, not merely hidden from the UI.
- Latest position is restricted to an admitted owner in the exact current
  context. Other drivers, workspaces and revoked assignments are denied.
  Revocation blocks new data but an existing handset can still stop.
- Driver app download is separately default-off. If included in an approved
  release, supply the exact signed one-tap APK and configured digest before
  enabling download; never distribute an older artifact as the new release.

## Delivery gates

- Keep the applied migration ledger and previous GPS safety gates unchanged.
- owner-attended-trial-candidate.sql is for a disposable fixture only. For an
  authorized closed DEV change use driver-role-dev-overlay.sql (function
  replacement only; no grants, sample rows, or capture activation). Inspect
  exact existing definitions and ACLs, back them up, verify no active trial,
  rehearse in a rollback transaction, and then deploy the matched API/web
  candidate. Keep the exact runtime trial UUID gate closed until scoped consent.
- Reuse earlier physical owner warning/recovery/stop and pairing evidence.
  For this batch, target the changed owner toolbar and a specifically
  authorized actual driver account/assignment; prove the API denies detail
  reads for that driver. No Production or tracking real staff by default.
