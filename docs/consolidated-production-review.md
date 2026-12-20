# SmartCarConnect — Consolidated Production review

Production source is GitHub main. Do not merge historical experiments wholesale: earlier phases were often carried forward as integrated successor commits.

| Work | Review status |
| --- | --- |
| UX02–UX14 draft PRs | Integrated UX15 successor `1850322` is already an ancestor of main. Review present screens rather than importing outdated forms, navigation or database instructions. PR #104 is a proof-only branch (DO NOT MERGE). |
| B09 #139 | Preserve the exact compatibility URL with no-store and no-referrer. Current Android returns to existing vehicle routes; no APK, new login flow, or GPS activation is needed for this compatibility change. |
| B09 #140 | Durable device and background maintenance implementation is in main. Its outstanding branch-only material is old qualification evidence and candidate scripts, not a second release path. |
| A07 / M45 | Runtime source is in main. M45 was intentionally excluded from live migration scope and its reminders stay closed until separately delivered. |
| M50 | Standing driver invitations are live. The Owner approves access to each car, and can revoke it. |
| M51 | Permissions and evidence code and database schema are on Production. The feature flags are still off; source delivery is not usage acceptance. |
| Timed personal borrowing | Current invitations provide the basis for driver authorization, not a finished duration/pricing/payment flow. Treat as new product work. |

Start product review at https://smartcarconnect.vercel.app with the existing account. Confirm existing garage/vehicle history and an approved driver's vehicle card before considering any feature activation. For an M51 acceptance pass, use only a willing participant and an agreed test vehicle; confirm separate driver/accountant rights and deletion of temporary photos after the record is saved. Do not alter GPS, the APK, enrollment, or infrastructure spending as part of this review.
