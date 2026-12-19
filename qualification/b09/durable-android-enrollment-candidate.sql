-- Candidate-only: account handset enrollment, not consent or vehicle authority.
-- Apply after durable-gps-admission-candidate.sql in an isolated qualification DB.
-- The trusted API must derive and supply digests; never accept browser claims as identity,
-- include credentials in URLs, or log these arguments. No web/runtime grants in this file.
CREATE TABLE scc."DurableAndroidDevice" (
  id uuid PRIMARY KEY,
  "userId" uuid NOT NULL REFERENCES scc."AppUser"(id),
  "credentialDigest" text NOT NULL UNIQUE CHECK ("credentialDigest" ~ '^[0-9a-f]{64}$'),
  "enrolledAt" timestamptz NOT NULL,
  "expiresAt" timestamptz NOT NULL CONSTRAINT durable_android_device_initial_expiry CHECK ("expiresAt">"enrolledAt" AND "expiresAt"<="enrolledAt"+interval '30 days'),
  "revokedAt" timestamptz CHECK ("revokedAt">="enrolledAt")
);
CREATE INDEX ON scc."DurableAndroidDevice" ("userId",id) WHERE "revokedAt" IS NULL;
ALTER TABLE scc."DurableAndroidDevice" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."DurableAndroidDevice" FROM PUBLIC;

CREATE TABLE scc."DurableAndroidEnrollmentChallenge" (
  id uuid PRIMARY KEY,
  "authSubject" uuid NOT NULL,
  "browserSession" uuid NOT NULL,
  "vehicleId" uuid NOT NULL,
  "scopeId" uuid NOT NULL,
  "periodId" uuid NOT NULL,
  "proofDigest" text NOT NULL CHECK ("proofDigest" ~ '^[0-9a-f]{64}$'),
  "issuedAt" timestamptz NOT NULL,
  "expiresAt" timestamptz NOT NULL CHECK ("expiresAt">"issuedAt" AND "expiresAt"<="issuedAt"+interval '2 minutes'),
  "consumedAt" timestamptz CHECK ("consumedAt">="issuedAt" AND "consumedAt"<"expiresAt"),
  "deviceId" uuid REFERENCES scc."DurableAndroidDevice"(id),
  CHECK (("consumedAt" IS NULL)=("deviceId" IS NULL))
);
CREATE INDEX ON scc."DurableAndroidEnrollmentChallenge" ("expiresAt");
ALTER TABLE scc."DurableAndroidEnrollmentChallenge" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."DurableAndroidEnrollmentChallenge" FROM PUBLIC;

CREATE FUNCTION scc.b09_durable_android_issue(
  subj uuid, sid uuid, vehicle uuid, scope uuid, period uuid, challenge uuid, proof_digest text
) RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog
AS $issue$
 INSERT INTO scc."DurableAndroidEnrollmentChallenge"
   (id,"authSubject","browserSession","vehicleId","scopeId","periodId","proofDigest","issuedAt","expiresAt")
 SELECT challenge,subj,sid,vehicle,scope,period,proof_digest,n,n+interval '2 minutes'
 FROM (SELECT clock_timestamp() AS n) q
 WHERE challenge IS NOT NULL AND proof_digest ~ '^[0-9a-f]{64}$'
   AND EXISTS (SELECT 1 FROM scc.b09_durable_gps_admission(subj,sid,vehicle,scope,period) a WHERE a.may_enroll)
 ON CONFLICT (id) DO NOTHING
 RETURNING true;
$issue$;

CREATE FUNCTION scc.b09_durable_android_claim(
  challenge uuid, proof_digest text, device uuid, credential_digest text
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog
AS $claim$
DECLARE c scc."DurableAndroidEnrollmentChallenge"%ROWTYPE;
        u uuid;
        issued_device uuid;
        n timestamptz;
BEGIN
 IF challenge IS NULL OR device IS NULL OR proof_digest IS NULL OR credential_digest IS NULL
    OR proof_digest !~ '^[0-9a-f]{64}$' OR credential_digest !~ '^[0-9a-f]{64}$'
    OR proof_digest=credential_digest THEN RETURN NULL; END IF;
 SELECT * INTO c FROM scc."DurableAndroidEnrollmentChallenge" q WHERE q.id=challenge FOR UPDATE;
 IF NOT FOUND OR c."proofDigest" IS DISTINCT FROM proof_digest THEN RETURN NULL; END IF;
 n:=clock_timestamp();
 IF n>=c."expiresAt" OR c."consumedAt" IS NOT NULL THEN RETURN NULL; END IF;
 IF NOT EXISTS (SELECT 1 FROM scc.b09_durable_gps_admission(c."authSubject",c."browserSession",c."vehicleId",c."scopeId",c."periodId") a
    WHERE a.may_enroll) THEN RETURN NULL; END IF;
 SELECT a.id INTO u FROM scc."AppUser" a WHERE a."authSubject"=c."authSubject" AND a.status='ACTIVE';
 IF NOT FOUND THEN RETURN NULL; END IF;
 INSERT INTO scc."DurableAndroidDevice" (id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES (device,u,credential_digest,n,n+interval '30 days')
 ON CONFLICT (id) DO NOTHING RETURNING id INTO issued_device;
 IF NOT FOUND THEN
   SELECT d.id INTO issued_device FROM scc."DurableAndroidDevice" d
   WHERE d.id=device AND d."userId"=u AND d."credentialDigest"=credential_digest
     AND d."revokedAt" IS NULL AND d."expiresAt">n FOR SHARE;
 END IF;
 IF issued_device IS NULL THEN RETURN NULL; END IF;
 UPDATE scc."DurableAndroidEnrollmentChallenge" q
   SET "consumedAt"=n,"deviceId"=issued_device WHERE q.id=challenge;
 RETURN issued_device;
END $claim$;

CREATE FUNCTION scc.b09_durable_android_can_use(
  device uuid, credential_digest text, subj uuid, sid uuid, vehicle uuid, scope uuid, period uuid
) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog
AS $use$
 SELECT EXISTS (
   SELECT 1 FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
   WHERE d.id=device AND d."credentialDigest"=credential_digest AND d."revokedAt" IS NULL
     AND d."enrolledAt"<=statement_timestamp() AND d."expiresAt">statement_timestamp()
     AND u."authSubject"=subj AND u.status='ACTIVE'
     AND EXISTS (SELECT 1 FROM scc.b09_durable_gps_admission(subj,sid,vehicle,scope,period) a WHERE a.may_enroll)
 );
$use$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_issue(uuid,uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION scc.b09_durable_android_claim(uuid,text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION scc.b09_durable_android_can_use(uuid,text,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;
-- Cleanup: prune expired/consumed challenges by expiry in a future maintenance job.
-- Device renewal/revocation, per-trip consent, capture and read are separate work. A
-- successful can_use result is never sufficient to start or write a location session.
