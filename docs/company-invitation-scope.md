# Company invitations and per-vehicle driving

## Approved product rules

- One normal SmartCarConnect login. A person can own personal cars and be a company employee or a driver with the same account.
- A company owner invites an accountant or vehicle manager once to that company. Membership does not confer vehicle ownership, driving, location access, or access to the person's private garage. Owner-configured operation permissions are separate from membership.
- Driving permission is granted and revoked individually per canonical vehicle and ownership period. One driver may hold separate permissions for multiple vehicles in one company. No company-wide automatic driving grant.
- An insurer's customer-vehicle invitation is a separate ownership-confirmation workflow. Creating a customer record is not ownership. Acceptance must not duplicate a vehicle or silently broaden provider access.

## This change

- The existing company membership control separates staff invitations from legacy driver membership and explains the distinction on acceptance. It uses the existing authenticated invitation endpoint, with no car specified for staff.
- Existing per-car driver assignment and all security policies are unchanged. The legacy driver path remains available to existing operators. The existing M51/M52 acceptance scope is not expanded.
- The server presently enforces the existing FINANCE and FLEET_MANAGER role presets. Owner-editable operation-level capabilities, dual staff-and-driver permissions for the same company, and individual company driver invitation/acceptance are not delivered by the UI change.

## Required backend follow-through

- Use the current company, vehicle, ownership period, and verified user, not a second identity or copy of the vehicle. Keep company staff grants separate from driver grants so the same account can hold both in one company.
- Apply per-operation authorization in the API/database for evidence view, expense entry, and confirmation independently. No owner or GPS privilege via those grants. A revocation must be enforced at access time, including existing sessions, and must not erase activity already recorded.
- Per-vehicle invitations must bind to the named car/current period through request, confirmation, assignment, and revocation; a transfer must invalidate prior authority. Do not grant access merely by opening a link or by accepting a company membership.
- Before production publication, verify same-account separation, cross-company denial, two independent cars for one driver, private-car denial, and immediate revocation using exact candidate tests. Do not expand the production M52 pilot or enable unrelated features.

