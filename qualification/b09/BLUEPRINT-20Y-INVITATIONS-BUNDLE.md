# Blueprint §20Y: bundled owner/driver and invitation candidate

This increment closes the invitation paths in engineering scope. Neither SQL
overlay, grants, flags, hosted changes, actual invitations nor live GPS
collections are authorized by this engineering result.

- Personal guest invitation: explicit owner, existing vehicle and current
  ownership period, intended existing account, bounded expiry and explicit
  acceptance/revocation. Separate from legacy family permissions and GPS.
- Company recipient can accept a provider invitation against the selected
  existing company-owned vehicle and current ownership period. No inferred
  match, copy, ownership transfer or wider existing provider grant.
- Company UI uses authorized lists and the authenticated existing partner intake.
  With `SCC_B09_COMPANY_INTAKE_ENABLED` not true in DEV, API denies claims
  containing either company target key and suppresses company inbox choices.
  The previously running API does not have this guard: any approved rollout
  must deploy/verify the closed-gate API first, then apply the exact scoped
  overlay and verify gates and legacy personal flow before enabling anything.
- Personal guest route is DEV-only and default off
  (`SCC_B09_PERSONAL_DRIVE_ENABLED` and matching frontend flag). The optional
  execution grant is one action only. Prior GPS gates must remain closed.

Engineering verification: the individual synthetic SQL/HTTP suites and default-
closed projection test are included. Before consolidated owner acceptance run
the full Phase 1 schema rehearsal with real canonical write routines, verify
precise eligibility and provider fields, then exercise both flows on authorized
test accounts on DEV. No browser/handset or production acceptance is implied.
See the two individual handoff notes for remaining release boundaries.
