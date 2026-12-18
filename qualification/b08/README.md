# B08 - Capacity, retention and sustainability
Owner NextAction 18 December 2026; Blueprint sections 21.7 and 21.10. Engineering assumptions are separate from measured fixture capacity and field evidence. Optional GPS must not remove access to core data or require a paid subscription. No real handset battery/network/installation, hardware/SIM, pricing, Production or commercial readiness is claimed.

## Local measured storage fixture
PostgreSQL 17.12, same observation row format and indexes in a temporary clone, 100 synthetic vehicles, 2 work days per vehicle at 5-minute cadence and 8 hours/day. 19200 rows and 12222464 bytes (rounded up to 637 bytes/row); bulk insert 1067.023 ms, 100 scoped latest-row lookups 4.262 ms total. Tested expiry cutoff in the temporary clone: 9700 removed, 9500 retained, 0 non-temporary rows changed; cleanup/rollback successful. Not end-to-end writer, network, contention, hosted throughput or physical retention implementation.

## Sensitivity, not a vendor quote
Assumptions: 8h/day, 30 days/month, 5-minute cadence, 637 measured-format bytes per observation, assumed 1,150 application bytes per attempted request, 5% retries. 7/30 days below are examples only, not retention decisions. No provider quotas or unit costs assumed.

| Vehicles | Points/month | Request bytes/month | 7-day raw footprint | 30-day raw footprint |
| ---: | ---: | ---: | ---: | ---: |
| 10 | 28800 | 34776000 | 4280640 | 18345600 |
| 50 | 144000 | 173880000 | 21403200 | 91728000 |
| 100 | 288000 | 347760000 | 42806400 | 183456000 |

Excludes WAL, queues, control/consent rows, backup, ancillary features, indexes not present in the cloned format, transport overhead, hosting contention, and all real battery or hardware costs. Before any service decision, measure secure writer latency/jitter and phone battery/network under authorized conditions, validate storage provider terms and retention, and retain core workflows when all GPS flags are off. No price, new paid capacity or purchase authorized.
