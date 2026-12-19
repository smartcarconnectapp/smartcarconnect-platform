# §20Y signed-in screen acceptance: closed, time-bounded pilot

Engineering preparation only. No user account, company car, live invitation,
configuration or rollout has been added by this source change.

The DEV-only invitation pilot is independently gated and fail-closed. An exact
configuration window must be ongoing and no longer than 90 minutes. Both
feature flags remain false unless explicitly paired with that configuration.
The personal-car path binds the existing owner and driver identities, driver
account, vehicle, ownership period, personal scope and one invitation. It can
neither issue for another car/account nor act on another invitation. The company
pilot binds the verified owner identity to one invitation, exact company,
existing company-owned vehicle and ownership period. Unrelated providers and
legacy personal claims retain existing behavior. No GPS, mobile pairing,
location, recipient details from another profile, Production, or `main` change
belongs to this pilot.

## Acceptance inputs

1. Verify the existing DEV operator account to use as owner; verify an existing,
   consented secondary account for the provider/driver. Never ask for a
   password or session token in chat. The same second account may play both
   parts. Do not invent or silently create accounts.
2. Pick an authorized company-owned test car (a personal car linked to a company
   does not qualify) and a separately authorized personal test car. Keep their
   existing car IDs and ownership periods; do not alter an actual vehicle to
   manufacture this condition. For provider acceptance, create/select the
   identified invitation through the normal owner-authorized DEV test workflow.
3. Use only the verified intended Preview and exact Render DEV build. Confirm
   both location gates and test GPS data remain closed. Rehearse/apply only the
   authorized SQL overlays with the existing restricted PostgreSQL role after
   checking exact baseline and recovery. Feature gates stay closed until account,
   scope, release and start/stop checks are verified.
4. Test in one session: company vehicle stays the same through claim, no
   duplicate, wrong or stale target rejected; owner issues personal invitation,
   second account accepts, owner revokes, no third account or other car exposed.
   No GPS label implies access. Close flags and verify cleanup after expiration;
   never activate this configuration on Production.

## Qualification

The exact-scope and expiry test, company inbox projection test, and authenticated personal invite/accept/revoke HTTP test ran against disposable PGlite. The HTTP test uses `node --import tsx` to load the source modules. No hosted rollout or user session was enabled by these tests.
