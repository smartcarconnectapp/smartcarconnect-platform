# Stop recording before account closure: release boundary

This is a separate action under a pending deletion request. It does **not** erase accounts, change retention durations, transfer vehicles, or export files.

1. In the account request screen review a pending deletion. Select transfer or stop recording for each current personal vehicle. No default applies. A choice is not execution. A pending transfer, an active organization tie, an unconfirmed choice, or unresolved transfer evidence holds the action for review.
2. Preview the full current set, including the requester's own unclaimed intake records. A new preview replaces the session-bound five-minute challenge. Only a live authenticated requester who still has authority may confirm. Re-read under locks, compare the snapshot, and roll back the entire action on error.
3. Retain history. Archive current personal vehicles, revoke sharing and pending links and stop active shares. Cancel unclaimed drafts only for their original recorder. Never act on a completed transfer to another owner.
4. Reopening the screen shows a receipt, not a transfer or deletion claim. The account remains active, the deletion request pending. A receipt is evidence only for the set acted on, not permission to purge data. Review any new or restored records separately. Cancelling the account request does not reverse the stop.

## Staged rollout (requires separate approval)

- No automatic migration, app grants or feature activation in this candidate. Verify base SHA and database version, approved encrypted backup and isolated restore. Require the existing M102 scope reviewer and role boundary. Check native function signatures, role ownership, client grants and isolation on the restored copy before production.
- In one controlled transaction under the restricted migration owner, install account-vehicle-intent.candidate.sql then account-stop.candidate.sql. Validate RLS and ownership on both new tables and functions, no table grants to application, no public or guest function grants. Only with explicit approval, allow the existing restricted application role to execute account_vehicle_intent_v1 and account_stop_v1. No new direct table access. Before activation verify negative and positive authorization in an isolated database.
- Publish the checked API before the web build. Independent, default-off settings: SCC_ACCOUNT_VEHICLE_INTENT_ENABLED and SCC_ACCOUNT_STOP_RECORDING_ENABLED; their web equivalents have the VITE_ prefix. Keep the second switch off unless the first is active. Verify both runtime revisions, UI labels, receipt and denial of unauthenticated access without using live records.
- Stop rollout on any mismatch. Disable API action first, then web controls; revoke only the new function grants. Preserve all receipts and history. Do not bulk restore old grants, replay real deletion requests, revert other work or overwrite the live database. Never infer account closure from archival.

## Verification

Use only a disposable authenticated PostgreSQL loopback cluster with the approved migration set and synthetic marker. Run account-stop-isolated.mjs with a clean API build and a web build with both test flags on. Requires local Chromium and both lockfile installations. The test mounts the real account endpoints with a synthetic login, substitutes unrelated shell data, and exercises the SQL functions via the restricted runtime role inside a rollback transaction. No external messaging, identity deletion or external provider proof. Run account-stop-holders.test.sql for each ServiceProviderKind plus LEGACY_UNSPECIFIED using the provider_type psql variable. The SQL fixture uses a synthetic administrator to create records, not a live operator.
