# B01 Section 10 Android candidate receipt

Parent engineering candidate: 1c6c2994acf89e32674f90cf0c946711f8aeacf0.

- Restored Thai foreground notification and Stop action, permission/status prompts, skipped sample and receipt labels. The Activity distinguishes a pending local Stop from the server ACK and distinguishes a consent denial from a confirmed consent withdrawal. A late service Stop result cannot override pending or confirmed withdrawal. Reconnect/reopen resumes pending controls from the Activity without starting GPS.
- Focused JVM checks passed for offline Stop, server ACK, pending/confirmed withdrawal, late Stop finalization, durable pending withdrawal on reopen, and new enrollment. Existing Android JVM control, cadence, monotonic deadlines, retry, and clear-on-Stop checks passed in the same run.
- Strict UTF-8 source check passed. Nine exact Thai strings were found in the built DEX. SHA-256 of the DEX actually embedded in the unsigned APK matched the inspected DEX. Manifest/package check passed (app.smartcarconnect.b01candidate, minSdk 29, targetSdk 34).
- Unsigned APK SHA-256 (observed build): 9c92e78c7bd8086e0cde7c93dd257ea100d10abe886f86ff5d55f05947baf8ec.
- Embedded DEX SHA-256: 7fcc47cf35a606d0866b59156ffe2e38083025ce203c90f5ff5566a9742998b8.
- No SQL, app backend/web, device protocol or migration changes. M43 blob remains 1a15031bf10153c2cdd277adaa16b5aa48a4ec8d. Retained the previously accepted clean replay, restricted upgrade, PostgreSQL/HTTP and Commerce receipts rather than rerunning them.

Reproduce with qualification/b01/Build-Android-Candidate.ps1. This is build/JVM evidence, not installed handset evidence, hosted delivery, or release acceptance. A disconnected phone does not claim server confirmation, and after the service exits pending control is reconciled by the available Activity/reopen or a later explicit work action. No PR, main update or hosted effects are included.