# M88 — Provider renewal notice and explicit acknowledgement

Owner approved the product flow on 24 December 2026. Existing deployed source: `c96e60d48b165a433682166e0658fb78cda3e6b1`. This is an additive candidate, not a production activation.

## Observable workflow
- The registered vehicle owner opens Alerts or the completed owner invitation, explicitly selects "เปิดรับแจ้งเตือนต่ออายุ" and grants browser/OS permission once on a supported device.
- A provider owner sees the current 90-day tasks in the existing customer table (50 rows/page). Send per task, not bulk. Tax and compulsory insurance with equal dates share a batch; voluntary insurance is independent. A provisional or unconsented account cannot receive push.
- Delivery request is deduplicated by provider + canonical ownership period + document type + actual expiry. One batch can cover the two missing documents. Internal dispatch claims once, checks the live provider, current consent/session, ownership and current canonical expiry immediately before sending. Up to three opted-in current devices, no background poll, no automatic retry. Unknown transport results remain unconfirmed; manual contact remains a separate action.
- The lock-screen message is generic; no names, plates, expiry, link or customer details in the push payload. A click opens the authenticated Alerts inbox, but does not acknowledge anything. Only explicit "รับทราบ" by the exact current owner saves server timestamp and single audit event. Replay returns the original timestamp. Provider refresh shows acknowledgement (the DB updates immediately; no live polling). No promise that provider acceptance proves device display or reading.
- Renewal changes the expiry and starts a new dedupe cycle; revoked rights/ended periods hide the old notice; historical evidence is retained. Provider and GPS permissions are unchanged.

## Deployment gates
New isolated scope `/renewal-push/sw.js` and `/api/partners/renewal-notices`. Render needs its own `SCC_RENEWAL_PUSH_ENABLED=true`, persistent EC P-256 `SCC_RENEWAL_PUSH_PRIVATE_KEY` and valid `SCC_RENEWAL_PUSH_SUBJECT`. No existing commerce/GPS key, config, or worker changed. Without the new enablement and key the API is closed and provider row UI is projected back to legacy. Never expose private VAPID material or endpoint in client responses/logs; provision only on authorized publication. No LINE OA, no paid per-message transport, no additional service; existing hosting capacity limits still apply. M45 explicitly excluded.

## Qualification
- Existing physical Huawei EVR-L29 pilot: actual isolated Web Push accepted by provider and owner reported receiving system notification; this is a transport qualification only.
- M88 HTTP/isolated PostgreSQL: 52 requests, 4 mocked transport calls. Real canonical personal + organization flows, exact expiry, concurrent duplicate protection, opt-in, separate insurance, failed send, explicit owner acknowledgement, replay/audit, foreign identity, revoked rights, registration and table/function ACL.
- Native M86 + M87 + multi-organization isolation regression passes (initial regression from copying M86 projection corrected by using exact M87 projection; retained M87 invitation-state projection).
- API unit 161 PASS / 5 previous SKIP; Playwright 10/10 desktop/mobile mocked endpoints including two-account acknowledgement and existing provider/invite UX.
- Production actual invitation/registration, recipient phone end-to-end acknowledgement and provider readback still require owner acceptance. iPhone Home Screen Web Push and other Android devices not physically verified.
