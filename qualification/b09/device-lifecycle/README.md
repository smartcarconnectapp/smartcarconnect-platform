# B09 persistent handset enrollment candidate

Scope: source and closed-gate qualification only. Never merge the Staging working tree wholesale. Keep DEV, Production, GPS and the archived Vigo test closed.

- The handset record stays linked until revocation; a renewable 30-day transport credential is not a UI expiration for the handset.
- Android uses a persisted, network-only JobScheduler job to refresh before expiry when the OS permits; the ordinary vehicle-to-companion action also maintains the credential. No location, foreground service, or notification is added.
- After long idle, the same handset can revalidate during a current signed-in web vehicle action using the existing challenge and proof of possession of the old local credential. Recovery rotates the credential, never resurrects a revoked handset, and never silently creates a new identity on rejection. Normal sign-in is still required; no token goes into a URL.
- Profile no longer has a manual renewal link or transport-expiry date. A browser hint affects wording only, never authorization. Continue to expose explicit device revocation.
- Before another attended physical test: publish the separately signed version-2 APK, ensure the prior certificate/package and asset statement match, deploy only to isolated Staging, and grant only scoped wrappers (including recovery) to the dedicated runtime role. Do not use generic writer grants. No auto-merge, production deployment, or location acceptance is part of this change.
