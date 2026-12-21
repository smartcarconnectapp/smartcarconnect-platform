# Private Thailand routing qualification

Date: 2026-12-21 ICT. Candidate adapter: c08afa2dc5314d5747f281c04d3865a97ceeeff4. Compiled adapter SHA-256: f3d172b3c9efb872489cba6861b88976dcb27dd9a16ede01de1fc2efeac43a08.
No Production deploy, new paid infrastructure, or queries using a real user's vehicle/GPS.

## Repeatable setup

- Public [OpenStreetMap Thailand extract from Geofabrik](https://download.geofabrik.de/asia/thailand.html): thailand-261219.osm.pbf, SHA-256 f1bc66184c00ef29d2ff998335d0379999e629ae108a344018ed0b452c28d446.
- Whole-country build was killed by the isolated executor during extraction after successful OSM parsing. Do not infer whole-country graph support from the regional result.
- [Osmium Tool](https://osmcode.org/osmium-tool/) 1.18.0: crop to 99.35,13.55,100.86,16.98 using smart extraction (multipolygons/restrictions); keep highway, ferry ways/relations and turn restriction relations. Result SHA-256 ccd407d2b0cf484008d54e691a7964e71414364f68422cf4a377a61b2a9d44c9.
- [OSRM](https://github.com/Project-OSRM/osrm-backend) v6.0.0 Linux release plus v6 car profile. Extract, partition and customize (MLD), two threads. Run osrm-routed using --mmap, two threads, --ip 127.0.0.1, --port 5000, --max-viaroute-size 100, --verbosity WARNING. Verified the bind is loopback only and no request lines were logged during sample queries. Exit-stop the router after verification. Reproduce with qualification/route-watch/verify-thai-routing.mjs while the private graph is already running. Do not run this private route adapter against a public demo or include production history.
- Data © OpenStreetMap contributors, [ODbL attribution](https://www.openstreetmap.org/copyright). Use existing visible attribution wherever map/route data are displayed. The profile is for cars; no verified truck clearance/restrictions or navigation guarantees.

## Measurements

| Scenario | Distance | Draft |
|---|---:|---|
| Public test anchors inside Nakhon Sawan | 5.3 km | 17 vertices, keeps bends |
| Public test anchors with a waypoint | 10.3 km | 40 vertices |
| Completed synthetic trip on real roads | 6 simulated five-minute observations | 17 vertices; missing observation rejected |
| Nakhon Sawan–Kamphaeng Phet | 120.3 km | 84 vertices |
| Nakhon Sawan–Phitsanulok | 133.7 km | Router succeeds; app correctly rejects 155 vertices at 10 m precision against its 120-vertex ceiling |
| Nakhon Sawan–Bangkok | 239.4 km | Router succeeds; app correctly rejects 258 vertices at 10 m precision against its 120-vertex ceiling |
| Off-network public test coordinates | n/a | Rejected, no straight-line substitute |

- Runs took 48–61 ms in this small local sample. Not a throughput benchmark.
- Peak regional build RAM: 2,429,898,752 bytes for extraction; ~778 MB for partition/customize. Graph files total 1,036.8 MiB. Peak resident routing process memory with mmap: 363,076 kB in this small sample, excluding the main Node process and general cache pressure. No safe capacity claim for the existing free API host.
- Sensitivity with higher simplification errors: Phitsanulok 109 vertices at 20 m; Bangkok still 177 at 20 m, 135 at 40 m and 123 at 50 m. Widening approximation to fit 120 is not an acceptable general fix for narrow deviation corridors. Recommend a bounded larger shape budget (e.g. 384), preserving ~10 m error; qualify SQL read/write, proximity runtime, payload budgets, API projection and map rendering together before making a new closed release.
- Keep routing first-party. Existing public tile provider (optional map preview) is separate. Before live activation, choose authorized capacity and coverage, inspect trunk route samples and load-test, then test scoped consent and route rules. No deployment and no billing change were authorized by this qualification.
