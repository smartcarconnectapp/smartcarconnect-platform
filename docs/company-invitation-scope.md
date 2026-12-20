# Company invitations and per-vehicle driving

## Approved product rules

- One normal SmartCarConnect login. A person can own personal cars and be a company employee or a driver with the same account.
- A company owner invites an accountant or vehicle manager once to that company. Membership does not confer vehicle ownership, driving, location access, or access to the person's private garage. Owner-configured operation permissions are separate from membership.
- Driving permission is granted and revoked individually per canonical vehicle and ownership period. One driver may hold separate permissions for multiple vehicles in one company. No company-wide automatic driving grant.
- An insurer's customer-vehicle invitation is a separate ownership-confirmation workflow. Creating a customer record is not ownership. Acceptance must not duplicate a vehicle or silently broaden provider access.

## This change

- The existing company membership control separates staff invitations from legacy driver membership and explains the distinction on acceptance. It uses the existing authenticated invitation endpoint, with no car specified for staff.
- Existing per-car driver assignment and all security policies are unchanged. The legacy driver path remains available to existing operators. The existing M51/M52 acceptance scope is not expanded.
- The server presently enforces the existing FINANCE and FLEET_MANAGER role presets. The subsequent M53 foundation implements owner-editable staff grants and an independent per-vehicle invitation lifecycle on the server; the owner and recipient screens use it behind paired flags. M54 connects expense read and append to these permissions; other activity writers are not connected yet.

## M53 backend foundation

- The authenticated fleet endpoint accepts staff read/set/check and targeted driver issue/list/mine/accept/check/close operations only with the server flag `SCC_COMPANY_ACCESS_GRANTS_ENABLED=true`. The flag is off by default. M53 is additive: no GPS or enrollment changes, no rewrite of existing memberships/history, and no new access on Production.
- Staff capabilities are explicit, allowlisted, bound to the current membership acceptance, and apply only to company-owned vehicles with a current ownership period. Rejoining does not revive old permissions. Driver grants are separate rows, targeted to an existing account, and do not create a company membership. The invitation expires in 48 hours; accepted driving permission may be ongoing or end at an explicit timestamp. The staff and driving lifecycles can be revoked independently.
- Native proof: from the repository root run `qualification/personal-location/Run-Isolated-M51.ps1 -CompanyAccess`. This replays the existing approved migration chain plus M53 only on local loopback, then checks denial, isolation, acceptance, and revocation.

## Required integration follow-through

- Use the current company, vehicle, ownership period, and verified user, not a second identity or copy of the vehicle. Keep company staff grants separate from driver grants so the same account can hold both in one company.
- Connect the new grants to per-operation authorization in the same database transaction as the read or write, not as a separate preflight request for evidence view, expense entry, and confirmation independently. No owner or GPS privilege via those grants. A revocation must be enforced at access time, including existing sessions, and must not erase activity already recorded.
- Per-vehicle invitations must bind to the named car/current period through request, confirmation, assignment, and revocation; a transfer must invalidate prior authority. Do not grant access merely by opening a link or by accepting a company membership.
- Before production publication, verify same-account separation, cross-company denial, two independent cars for one driver, private-car denial, and immediate revocation using exact candidate tests. Do not expand the production M52 pilot or enable unrelated features.

## Screen and ledger integration checkpoint

- The gated web UI uses the normal account session to edit company staff capabilities, issue a targeted invitation from an owned company car, and individually accept, reject or close an invitation from the inbox. The legacy assignment list remains available for ending older grants. The old create/assign route is disabled while the new invitation gate is on.
- M54 keeps existing expense categories, amount validation, idempotency and canonical records. Staff expense checks run in the same transaction as the read/write. Append-only users receive no ledger entries, totals or export and cannot submit odometer readings through this path. Staff cannot request an all-vehicle ledger or a personal vehicle by this route.
- The default-off flags are SCC_COMPANY_ACCESS_GRANTS_ENABLED and SCC_COMPANY_LEDGER_PERMISSIONS_ENABLED on the API, and the corresponding VITE_SCC_COMPANY_ACCESS_GRANTS_ENABLED and VITE_SCC_COMPANY_LEDGER_PERMISSIONS_ENABLED on the web. These switches are not permission to deploy migrations. Do not enable this incomplete bundle on Production.
- Still to integrate: company evidence review/confirmation, and activity recording under the independent company-driver grant. Neither a staff membership nor a new driver grant enables location collection.
