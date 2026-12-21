# M59 scoped owner route-watch pilot, closed release candidate

- No open pilot is installed. The existing watcher trigger remains disabled and no role is granted access. Do not run this on a hosted database before explicit exact-main release approval.
- One server-side lease at a time for at most 30 minutes. It ties the existing owner login subject to the canonical personal vehicle, active ownership period, garage and linked owner Android device. No vehicle or account identifiers are hard-coded.
- A pilot route is stored separately from ordinary routes. New windows require fresh consent and a new registration. One browser endpoint only. The ingestion trigger and queue recheck consult the lease; expiry or revocation blocks processing and delivery. A notification already handed to the external provider cannot be recalled.
- Verify locally with qualification/personal-location/Run-Isolated-M51.ps1 -RouteWatchPilot from the repository root. This exercises isolated PostgreSQL and rolls back fixtures. It does not send physical-device push.
- Production, stable hosting and Huawei field acceptance require distinct approval. For the real round confirm current ownership, linked phone and opt-in first; restore trigger, flags and runtime grants after the test. Do not reuse real locations in the temporary tunnel.

## Required before any real pilot: M60 GPS cutoff

M59 expires route processing and queued alerts but the ordinary location share can have a longer lifetime. M60 caps the underlying pilot Share.endsAt as part of the start transaction, returns the cap explicitly to RC4, and uses the existing permit/ingest expiry guards. Revoking or removing the window also stops only that pilot's shares. It does not convert, shorten or revoke a prior ordinary share. Local command: Run-Isolated-M51.ps1 -RouteWatchPilotGpsCap. No runtime grant or pilot activation is part of the migration.
