# Render closed-gate road bundle handoff

Use the existing SmartCarConnect backend service only. No second service, runtime-type switch, new volume, plan change, migration, or mobile release. Normal `build` and `start` remain unchanged. Proposed explicit configuration for an approved closed rollout:

- Build: `npm ci && npm run build:road-ready`
- Start: `npm run start:road-ready`
- Keep the OSRM process and estimates off: do not set `SCC_ROUTER_PROCESS_ENABLED=true` or `SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED=true`. Leave the web gate off and do not change route-alert, GPS, or APK settings. If a flag is already set unexpectedly, stop and reconcile before changing anything.
- Build verifies the public graph input, native release and profile SHA-256, and retains attribution and license notices. No runtime downloads or separate provider. The optional process is bound only to 127.0.0.1:5000, logs no queries, and receives no API secrets. A missing/stopped process is not an API health dependency.
- Validate exact commit, public API health plus GPS regression with an authorized real receipt if a share is already active. Do not start or extend a share on the owner's behalf. Keep the owner request gate closed and confirm the road endpoint returns 404 while gated off. If build/health fails, retain the previous live deploy; if traffic moved and GPS health regresses, restore previous exact deployment and original build/start commands.
- Closed-gate deployment does not authorize later feature activation. Activation needs separate confirmation and a bounded pilot of this regional graph; no extrapolation to all Thailand.

## Linux package proof
- Rebuilt the exact pinned regional input using OSRM 6.0.0; bundle 44 MiB on disk. Package smoke observed API healthy without a router when closed; with test-only local gates, engine opened on localhost only and responded; after stopping engine the API was still healthy, and estimate remained unavailable without an owner history store.
- Exact packaged runtime mixed load: 122/122 fixture GPS requests and 25/25 authenticated route estimates accepted; 12 GPS requests ran after stopping the router. Peak sampled combined RSS 124.9 MiB. This was Linux isolated load with no production DB or enforced Render cgroup; the live check remains required.
