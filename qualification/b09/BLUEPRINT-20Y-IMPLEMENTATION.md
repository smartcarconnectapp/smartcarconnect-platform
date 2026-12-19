# Blueprint §20Y: bundled development increment

Source only. Do not deploy an intermediate increment or activate collection.
Baseline: B09 grouped driver/owner candidate and vehicle authority review.

- Authorized homepage: private-only users land directly on their cars without
  context tabs. Authorized business/partner contexts become vehicle-view tabs;
  company/partner selectors appear only for multiple accessible workspaces.
  Fleet drivers retain assigned-car wording. Existing role discovery is the
  source; labels do not confer permissions. Existing family grants and
  revocation remain available under legacy sharing in More; no new legacy
  invite form, no family garage page on Home, no auto-conversion to drivers.
- Company view for a private car exposes an edit shortcut only for the existing
  server-verified actual car owner. It reopens the existing personal car detail
  writer by exact Vehicle.id and current ownership period. No new car or
  company-specific settings store; stale targets cannot fall back to another car.
- Provider workspace displays รถลูกค้า and groups its existing authorized
  portfolio by the stored customer label (a person or company name), with an
  explicit unlabelled group. Labels are not identity, not a merge key and not
  permission. Existing intake/ownership and privacy checks are unchanged.
- B09 linked-private-car GPS details are masked for an admitted company viewer
  who is not also the actual current personal owner. Status/control of one's
  own authorized phone remain distinct. No new cross-context viewer is added.
  The status endpoint remains point-free; the HTTP layer also masks a restricted
  latest result. Existing older B02/B03 gates must stay closed; vehicle-centric
  authorization for those routes and derived views needs separate integration
  before they can be enabled. Do not enable any GPS gate for this increment.

## Evidence

`vehicle-blueprint-web.local.mjs`: React render and focused assertions for
personal, company, driver and provider navigation, grouping, valid canonical
target, and stale/missing/archive target denial. Changed TS/TSX parsed locally.
`owner-ux-contract.local.mjs`: existing disposable PostgreSQL fixture plus
linked-private-car denial, legitimate owner read and HTTP masking. Neither
is a hosted DEV or actual handset acceptance. The exact admission SQL review
and test remain in the preceding review commit.

## Remaining before consolidated product handoff

- Complete and actually qualify the provider-to-company vehicle claim of the
  existing record. The current owner intake flow still targets the personal
  garage; cosmetic grouping does not add company claim or customer identity.
- Wire the existing time-limited personal guest invitation candidate to the
  ordinary owner and driver paths without elevating legacy family grants.
- Qualify canonical write/readback across the real authorized Triton owner
  views and finish coordinate-read scope for a personal owner who is not a
  company member without leaking company records or widening the trial. Keep
  earlier GPS readers closed until their matching rule is verified.
- Only then bundle DEV/field acceptance under the separately authorized scope.
