# M58: Long owner route shapes

The owner can preview and save a road shape of 2–384 vertices (formerly 2–120). Start/destination and optional via points use their existing limits. Completed-trip sampling, five-minute GPS interval, road simplification (~10 m), maximum segment span, corridor tolerance, authorization, and default-off settings are unchanged. An over-budget suggestion fails closed instead of cutting corners or drawing a straight-line substitute.

## Checked with the existing private Thailand regional graph

Public test anchors only. Compiled adapter SHA-256: `48c300b01a4c7c173a40b2ad80f364538c4501d2d3a74cc1d1ea217fb2fa2ea5`. The original [M57 regional qualification](owner-route-thailand-qualification.md) describes the map snapshot and private OSRM setup.

| Route from Nakhon Sawan | Road distance | Draft vertices | Largest sampled road-geometry deviation |
|---|---:|---:|---:|
| Kamphaeng Phet | 120.3 km | 84 | 9.80 m |
| Phitsanulok | 133.7 km | 155 | 9.95 m |
| Bangkok | 239.4 km | 258 | 9.97 m |

These errors measure generated geometry against the router's road geometry, not physical GPS accuracy. Local route, via point, completed-trip draft, incomplete trip rejection and off-network rejection also passed. This is a regional coverage result, not validation of all Thai roads or of production hosting capacity.

## Storage and safety

- M58 replaces only the existing route configuration function's length bound. The already-applied M57 file, trigger and privileges were not changed. Isolated PostgreSQL verified exact 384-point storage/readback, denial at 385, unchanged ownership boundaries and disabled production gates.
- With 384 points, 200 evaluations of the existing distance function took 358.1 ms (~1.8 ms/evaluation) on the local test machine. This is not a production throughput benchmark.
- Actual API HTTP transport accepted preview/save/read for 384 points and rejected 385 before calling the store. API suite: 124 passed, 2 existing skips.
- Browser fixtures use a local build with owner location, route watch and route suggestions enabled and the osm-standard tile layer intercepted. They verify 384-point preview and save on desktop and mobile without calling production APIs.
- No production deployment, real GPS data, paid resource, or phone setting was touched.
