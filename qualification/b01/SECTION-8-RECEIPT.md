# B01 Section 8 qualification receipt (isolated)

Base B00: f8d4aa64b7280402f51b3b286c640200957e7d01. Existing M42 checksum verified unchanged. B00 field evidence is reused with its original scope, not re-run or relabeled.

| Targeted check | Observed result |
|---|---|
| PostgreSQL 17.12 clean Prisma replay | 50 applied, zero unfinished, M43 appears exactly once |
| Restricted upgrade from the first 49 | Same ledger; full replay of baseline followed by M43 as non-superuser scc_migration_login; role NOLOGIN afterward |
| Actual role readback | Two restricted SECURITY DEFINER functions with pinned search_path and only the app role among the checked consumers; nine original B00 tables still have RLS |
| Real HTTP-to-PostgreSQL and native SQL | PASS. Post-commit readback, immutable replay, concurrent duplicate, Stop/ingest race, lost Stop and Start ACK, stale fence, explicit same-window restart with no overlap, old session denial, expiry, lost rotation ACK, revoked-key denial, withdrawal and explicit reconsent, rejected-coordinate nonretention. Test identities/work window were synthetic fixtures. |
| Commerce purchase-reporting history | PASS on isolated database after M43 |
| Android package & JVM | PASS compile, DEX, manifest/package inspection, persistent control across process-death simulation, stale ACK, restart, explicit consent withdrawal state, cadence, monotonic deadline, retry and memory cleanup |
| Cleanup | Both temporary PostgreSQL clusters stopped and removed by the successful runner. No hosted writes or phone installation. |

The SQL receipt for each route was 50|0|1|2|9|t (ledger, unfinished, M43, checked functions, B00 RLS tables, restricted role closed). Android unsigned candidate SHA256 when built: BC819BE7E298EDF4F013A98DC22EA8C2918165661B62CD22C3C66B7AB679D154. That hash is an observed output of the local build, not a guarantee of deterministic packaging.

These are engineering tests, not Architect acceptance, a CI claim, an actual Android phone/OAuth test, or an exact-main or DEV delivery. Timed permission/work-break transitions on a physical device and shared-environment activation remain out of scope. No Production, iOS, hardware, or employee tracking.