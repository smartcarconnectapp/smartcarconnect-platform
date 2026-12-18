# B01 Android protected GPS: private candidate

Base: `f8d4aa64b7280402f51b3b286c640200957e7d01`. Android scheduling, bounded location callbacks, fresh-fix gates and ephemeral queue are adopted from field reference `7f97344f482a5d77428f7b0e6550cf2835695a66`. The 0.4 pilot app, public tunnel, pilot credentials and field workflow are **not** used. The new app ID is `app.smartcarconnect.b01candidate`.

## What it does

1. An authenticated company owner selects the existing driver assignment and issues a one-use, ten-minute ticket. An Android device generates a secret and encrypts it with Android Keystore. Only a source/assignment-bound digest reaches the website; Supabase identity and live driver/assignment checks gate redemption. Neither the browser nor enrollment response receives the Android device secret.
2. The driver explicitly starts or stops, with a visible Android foreground notification and notification Stop action. A server work window, effective policy, active assignment, ownership period, device and valid consent are all required. The one-time ticket is not involved in a normal daily Start.
3. Following the prior five-minute cadence, a new slot needs a fresh server permit before the app requests a location. Without connectivity before permission, that slot is skipped, not collected. A single accepted fix can be retried unchanged from RAM after a transient network fault, bounded by server max delay, work deadline and the monotonic clock. The ACK includes the same event ID; immutable exact replays return the same receipt. The phone clears the queue immediately on local Stop and never persists coordinates.
4. The scoped database transaction serializes start, ingest, rotation, stop and device revocation by source. It derives tenant/vehicle/window/consent from live PostgreSQL records and rejects caller-supplied scope and inaccurate/stale/out-of-window traffic before any observation insert. Endpoint errors do not echo input. The API role can only call two narrow functions and cannot read or write the GPS tables directly.

## Reproduce the candidate checks

- `qualification/b01/Run-Isolated-Native.ps1`: fresh PostgreSQL 17 on a random loopback port, pinned Prisma replay (49 baseline history entries), isolated role parity and candidate SQL, new B01 native + real HTTP-to-PostgreSQL checks, and the targeted Commerce history check. No Supabase connectivity or keys required. Auth in the HTTP fixture supplies test identities and PostgreSQL still verifies live fixture sessions.
- `qualification/b01/Build-Android-Candidate.ps1`: offline Java/DEX/APK assembly using the installed Android SDK and JDK, plus the local JVM deadline, queue and cadence proof. The unsigned package is not an installed or field-tested release.
- For the browser fixture: build web with `VITE_SCC_B01_ANDROID_ENABLED=true` locally, then `npx --no-install playwright test b01-pairing.spec.ts` from `apps/web`. This synthetic fixture verifies one-time consent, existing account auth, the URL fragment is removed and no ticket is written to browser storage.

## Deliberately excluded from this handoff

- No shared Prisma migration, no hosted grants, no enabled DEV writer and no actual handset or employee data. API and web gates are off by default; the web gate only exposes the candidate UI, not access. No Production, iOS, dedicated GPS hardware, new paid resource, or commercial readiness claim.
- Scoped B01 writer SQL is stored only in qualification pending Architect coordination on the shared migration. The existing nine tables are unchanged; policy and work-window fixture values are not seeded or treated as approved live policy. A real DEV trial needs an explicitly authorized test company/driver/device, a bounded owner-approved window and retention policy (and separate deployment and handset authorization).
- Android code was compiled and its core clocks/queue tested on JVM. The complete OAuth/browser-to-physical-device journey, screen-off and background behavior on the new package, physical OS lifecycle and remote revocation under real network changes are still field acceptance checks; previous B00 field proofs stand, and are not relabeled B01 results. A disconnected phone cannot receive an immediate remote stop; it does not start a new sample without fresh authority, and server denial cannot persist a rejected fix.
