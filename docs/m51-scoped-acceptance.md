# M51 — Scoped Production acceptance

This candidate is closed by default. M52 updates only the existing accountant invitation RPC so a pilot can bind a token lookup to a particular vehicle and current ownership period. Existing session, owner, collaborator and disclosure rules still apply; no new privileges, accounts, or data are created by M52. The regular product stays multi-vehicle.

## Before activation
- Confirm the owner's chosen existing vehicle, current ownership period and the willing owner/driver/accountant accounts. Auth subject IDs are resolved privately from verified accounts; do not put them in source control or a public link. Do not send invitations on behalf of the Owner unless requested.
- Before rollout, perform the normal scoped migration preflight and verify a restorable backup matching the starting schema. Apply only M52 and keep all M51 switches closed until matched web/API revision passes isolation and health checks.
- Configure `SCC_VEHICLE_EVIDENCE_PILOT_ONLY=true` together with `SCC_VEHICLE_EVIDENCE_PILOT_VEHICLE`, `SCC_VEHICLE_EVIDENCE_PILOT_PERIOD`, `SCC_VEHICLE_EVIDENCE_PILOT_SUBJECTS` and `SCC_VEHICLE_EVIDENCE_PILOT_UNTIL` (UTC whole seconds, at most four hours ahead). Set these before enabling the API evidence permissions and photo flags. On web, set `VITE_SCC_VEHICLE_EVIDENCE_PILOT_ONLY=true` alongside its evidence flags. The server enforces scope; the browser only hides controls. Verify outside accounts and other vehicles remain denied. Do not change GPS, enrollment, APK, A07/M45 or cost.

## One real acceptance sequence
1. The Owner opens the chosen vehicle, enables accounting confirmation, gives the existing driver photo submission (not confirmation), and shares the accountant invitation directly with the consenting account. The Owner approves the specific applicant and only the required writer permission.
2. The driver records one actual event on that vehicle. Prefer a cropped image of the relevant evidence; no customer data, payment credentials or unrelated information. Never invent an expense or history entry.
3. The accountant reviews the same evidence and confirms one canonical record. Check the Owner's history shows exactly one entry and the temporary photo is no longer accessible. Preserve the original business document outside the temporary queue if required.
4. Close the invitation and review or revoke trial-only rights before ending the window. Verify no temporary photos remain in the live queue. Do not delete a valid history entry. Disable evidence flags when the trial ends; elapsed expiry also denies server requests.
5. If a confirmation fails, do not retry a different payload or remove the photo outside the approved workflow. Review the existing job and stop opening new work until resolved. Live photo removal does not remove historical copies from backup/WAL; verify their retention before inviting testers.

Targeted evidence: API scope tests; exact-schema local SQL for wrong vehicle/period, correct token, compatibility with ordinary token requests, owner/family access and canonical record/photo cleanup.
