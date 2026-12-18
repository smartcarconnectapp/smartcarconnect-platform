# B09 direct Wi-Fi comparison
- B00 control: Huawei reached Windows over authenticated HTTPS with USB unplugged, using entered IPv4 and port 55434. See GitHub Actions run 50087217364 job 154437065580. This is prior transport evidence, not B09 acceptance.
- Previous B09 at port 27842: no handset TCP connection from the expected address during the diagnostic window. The test listener and exact firewall exception were removed. This is not evidence of TLS failure or proof the router blocked it.
- New isolated Android package uses the B00 port, a direct socket (no proxy selection), exact private address and certificate, and sanitized transport status. No GPS data, live pairing, or network settings changed during the build. Two variables change; if it passes, do not independently attribute the old failure to either one.
- The live probe must run connectivity-only; bind the exact private Wi-Fi interface address, constrain any temporary firewall rule to the Huawei address, close on completion or deadline. Do not use DEV/Production or open GPS without a separate attended test.
- APK v3 SHA256 07d83583ea66ccdf330c704eb2d825ce88ded2de60a4d2960ca4f8fb345170cb. JVM checks and exact DEX Thai-label verification passed. Installed on the Huawei EVR-L29; connectivity receipt below. Use the exact test APK or rebuild if the private address/certificate changes.

## 2026-12-18 23:57 ICT: untethered connectivity PASS
- Exact APK above, cable unplugged; owner confirmed the successful response on the phone. Windows recorded TCP 16:57:05.054 UTC, TLS 16:57:05.085 UTC, one health request 16:57:05.093 UTC, full response 16:57:05.098 UTC.
- Health-only trial; pairing, GPS, hosted DEV and Production were not used. Temporary Huawei-only firewall rule and listener both verified absent afterward.
- The preceding timeout followed a run that closed on its first health response. This run remained open awaiting phone confirmation and supplied an explicit content length. The prior timeout cause was not independently isolated.
- Reuse this connectivity evidence. Next gap: separately authorized attended real GPS over private Wi-Fi with the screen off, then Stop/withdrawal and verified cleanup. Full B09 remains open.
