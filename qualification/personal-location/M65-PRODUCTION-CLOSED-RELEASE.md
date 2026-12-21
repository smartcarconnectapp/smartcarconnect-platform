# M65 production release: notifications closed

- Application source: a4cbfce7e15eb03f0e00aae1f58e10a50597e5f1. This follow-up records the production release; it does not modify application or migration files.
- Supabase core confirmed 71 applied migrations, zero pending. The M65 migration checksum is 8f5c467f19b2fcfeeb1201b01bbc92114fc87c98c0ac75c3f7e347b331a04a0b. Do not rerun the migration.
- Render is live on the application source revision: readiness returns 200; unauthenticated location history returns 401; M65 alert requests return 404.
- Keep the API and browser alert flags unset or false. Leave the M65 trigger disabled with no signal-gap scheduler and no application role grants for M65. Do not change existing sharing or the 30-day retention job.
- For web release approval: verify the Vercel Git deployment is READY on the approved release commit, both live web aliases resolve to that deployment, and the live frontend still proxies the existing health and authorization checks. Leave Render on its verified application revision.
