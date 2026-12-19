-- Local synthetic proof only: an existing bound handset and consumed challenge.
INSERT INTO auth.users(id) VALUES('44500000-0000-4000-8000-000000000001');
INSERT INTO scc."AppUser"(id,"authSubject","updatedAt")
VALUES('44500000-0000-4000-8000-000000000002','44500000-0000-4000-8000-000000000001',now());
INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","renewedAt","expiresAt")
VALUES('44500000-0000-4000-8000-000000000003','44500000-0000-4000-8000-000000000002',repeat('d',64),now()-interval '2 hours',now()-interval '1 hour',now()+interval '1 day');
INSERT INTO scc."DurableAndroidEnrollmentChallenge"
(id,"authSubject","browserSession","vehicleId","scopeId","periodId","proofDigest","issuedAt","expiresAt","consumedAt","deviceId")
VALUES('44500000-0000-4000-8000-000000000004','44500000-0000-4000-8000-000000000001','44500000-0000-4000-8000-000000000005','44500000-0000-4000-8000-000000000006','44500000-0000-4000-8000-000000000007','44500000-0000-4000-8000-000000000008',repeat('e',64),now()-interval '1 day',now()-interval '1 day'+interval '2 minutes',now()-interval '1 day'+interval '1 minute','44500000-0000-4000-8000-000000000003');
