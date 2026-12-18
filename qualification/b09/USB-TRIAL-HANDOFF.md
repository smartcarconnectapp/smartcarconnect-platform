# B09 USB-only handset trial candidate

This is a private, temporary engineering fixture. It does not qualify a mobile
internet/LAN field trial, production, employee tracking, provider sign-in, or
B09 product acceptance. No hosted DNS, Supabase, deployed application, firewall
exception, or real employee identity is needed. Do not run UsbSession unattended.
The actual Android installation and consented GPS run remain pending.

## Verified before handset use

- Source baseline: 0db0ee11f331ec408b74a81d55e294fe5a2a1fd0. The USB-only
  packaging step leaves the shared B01 build and M43 unchanged.
- Distinct app ID app.smartcarconnect.b09usbtrial; compile-time-only origin
  http://127.0.0.1:27841 for enrollment and API, with no hosted origins in DEX.
  Cleartext is enabled only for exact IPv4 loopback in the USB test package.
  The package is not the deployable app and must not be distributed to staff.
- APK SHA256: 3de1263653ddd87175dee9bdd65145e66b3f7cff4c53768db2aca2eaaff6eed7
  for the locally verified artifact. An ephemeral test key is used for each
  build, so a locally rebuilt copy may require removal of the test package
  before installation; never remove the regular app. v3 signature verified.
- Real disposable PostgreSQL: 50 migrations, 1 M43, 2 narrow functions and all
  9 telemetry tables under RLS. USB fixture self-test passed with synthetic
  coordinates: wrong/reused pair ticket rejected, private origin enforced,
  300-second cadence, one persisted point and an idempotent retry, no new
  point after Stop, and withdrawal hides old history. Cluster shut down.
  The test used the actual protected HTTP/PostgreSQL
  route with fixture identities, not an actual identity-provider sign-in.

## Attended handset session, separate from acceptance

1. Use the consenting owner's phone only. Start the isolated fixture on the
   Windows computer, compare the approved APK SHA256 and package ID, and
   explicitly select exactly one authorized ADB device. Use ADB reverse to
   forward only tcp:27841 to tcp:27841, and install only the USB test APK.
   Do not activate GPS if anything refers to hosted DEV or another device.
2. Open the temporary pairing screen via the app; the one-use ticket expires
   using the existing B01 rule. Use the private operator path for the ticket,
   not chat or exported logs. Pair one fixture company/assignment. Confirm the
   phone shows pairing, does not collect before Start, and permits stopping.
3. Press Start with owner consent. Lock the screen for at least three sampling
   cycles. See timestamps/counts on the fixture, not raw coordinates. Exercise
   missed-network behavior by dropping just the USB reverse test route:
   USB is not dependent on the phone's mobile data or Wi-Fi settings. Confirm
   skipped unauthorized slots, bounded recovery and no duplicate locations.
   This does not prove battery consumption or untethered network behavior.
4. Stop, reopen the app and verify no new observations. Withdraw and verify
   historical points become unavailable. End the fixture, stop the temporary
   database and remove the selected reverse rule and only the test app after
   checking operator intent. Retain sanitized counts and outcomes only.
5. If setup, consent, scope, fixture TTL or cleanup cannot be verified, stop.
   In the event of an abnormal host shutdown, confirm there is no live test
   listener/cluster before resuming; verify cleanup of the designated temporary
   test fixture only. No GPS collection outside the test work window.

The phone fixture expires after at most 55 minutes. This engineering evidence
does not resolve the road map, retention, or other remaining B09 gates.

## Huawei Android 10 compatibility finding

The handset reached the USB-only endpoint, completed actual ticket redemption
via exact-text clipboard pickup, and received HTTP 200 for device verification.
Chromium handoff through simulated key input had altered a ticket, so the
test fixture uses a same-origin, one-use pickup capability instead.

A temporary Android runtime probe confirmed Instant.parse rejects a PostgreSQL
numeric-offset timestamp ending in +00:00 on EVR-L29/API29, but accepts the
same instant with Z. The B01 API candidate now serializes exactly the public
response timestamp fields in canonical UTC Z form. Disposable PostgreSQL proof
covers the verify, start and permit timestamp contracts; build passed. No
migration changed. Previously attempted real phone session was stopped and
cleaned with zero stored locations. Retest handset verification before starting
any real GPS collection; still no hosted or product acceptance claim.