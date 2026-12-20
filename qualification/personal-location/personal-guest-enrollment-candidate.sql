-- Qualification only. Guest-specific challenge cannot be consumed by the old owner/company route.
BEGIN;
CREATE TABLE scc."PersonalGuestAndroidChallenge" (
 id uuid PRIMARY KEY,
 "invitationId" uuid NOT NULL REFERENCES scc.b09_personal_drive_invitation(id) ON DELETE RESTRICT,
 "authSubject" uuid NOT NULL,
 "browserSession" uuid NOT NULL,
 "proofDigest" text NOT NULL CHECK ("proofDigest" ~ '^[0-9a-f]{64}$'),
 "issuedAt" timestamptz NOT NULL,
 "expiresAt" timestamptz NOT NULL CHECK ("expiresAt">"issuedAt" AND "expiresAt"<="issuedAt"+interval '2 minutes'),
 "consumedAt" timestamptz CHECK ("consumedAt">="issuedAt" AND "consumedAt"<"expiresAt"),
 "deviceId" uuid REFERENCES scc."DurableAndroidDevice"(id),
 CHECK (("consumedAt" IS NULL)=("deviceId" IS NULL))
);
ALTER TABLE scc."PersonalGuestAndroidChallenge" OWNER TO scc_migration_login;
ALTER TABLE scc."PersonalGuestAndroidChallenge" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."PersonalGuestAndroidChallenge" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX ON scc."PersonalGuestAndroidChallenge"("expiresAt");
CREATE FUNCTION scc.b09_personal_guest_issue_scope(subj uuid,sid uuid,vehicle uuid,invite uuid,period uuid,attempt uuid,proof text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $g$
DECLARE i scc.b09_personal_drive_invitation%ROWTYPE; actor uuid; t timestamptz; deadline timestamptz;
BEGIN
 IF attempt IS NULL OR proof IS NULL OR proof !~ '^[a-f0-9]{64}$' OR NOT coalesce(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN false; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=subj AND u.status='ACTIVE';
 SELECT * INTO i FROM scc.b09_personal_drive_invitation x WHERE x.id=invite AND x.invitee_id=actor AND x.vehicle_id=vehicle AND x.period_id=period;
 IF NOT FOUND THEN RETURN false;END IF;
 deadline:=scc.b09_lock_active_personal_invitation(i.id,actor,i.vehicle_id,i.garage_id,i.period_id);
 t:=clock_timestamp();
 IF deadline IS NULL OR t>=deadline OR EXISTS(SELECT FROM scc."DurableAndroidEnrollmentChallenge" c WHERE c.id=attempt) THEN RETURN false; END IF;
 INSERT INTO scc."PersonalGuestAndroidChallenge" VALUES(attempt,invite,subj,sid,proof,t,least(deadline,t+interval '2 minutes'),NULL,NULL) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $g$;
CREATE FUNCTION scc.b09_guest_aware_claim_route(attempt uuid,proof text,device uuid,credential text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $g$
DECLARE c scc."PersonalGuestAndroidChallenge"%ROWTYPE; i scc.b09_personal_drive_invitation%ROWTYPE; actor uuid; linked uuid; t timestamptz; deadline timestamptz;
BEGIN
 SELECT * INTO c FROM scc."PersonalGuestAndroidChallenge" x WHERE x.id=attempt FOR UPDATE;
 IF NOT FOUND THEN RETURN scc.b09_durable_android_claim_route(attempt,proof,device,credential);END IF;
 IF device IS NULL OR proof IS NULL OR credential IS NULL OR proof !~ '^[a-f0-9]{64}$' OR credential !~ '^[a-f0-9]{64}$' OR proof=credential
 OR c."proofDigest" IS DISTINCT FROM proof OR c."consumedAt" IS NOT NULL OR NOT coalesce(scc_auth_private.is_live_session(c."authSubject",c."browserSession"),false)
 THEN RETURN NULL;END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=c."authSubject" AND u.status='ACTIVE';
 SELECT * INTO i FROM scc.b09_personal_drive_invitation x WHERE x.id=c."invitationId" AND x.invitee_id=actor;
 IF NOT FOUND THEN RETURN NULL;END IF;
 deadline:=scc.b09_lock_active_personal_invitation(i.id,actor,i.vehicle_id,i.garage_id,i.period_id);
 t:=clock_timestamp();
 IF deadline IS NULL OR t>=least(deadline,c."expiresAt") THEN RETURN NULL;END IF;
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(device,actor,credential,t,t+interval '30 days') ON CONFLICT (id) DO NOTHING RETURNING id INTO linked;
 IF NOT FOUND THEN
  SELECT d.id INTO linked FROM scc."DurableAndroidDevice" d WHERE d.id=device AND d."userId"=actor AND d."credentialDigest"=credential AND d."revokedAt" IS NULL AND d."expiresAt">t FOR SHARE;
 END IF;
 IF linked IS NULL THEN RETURN NULL;END IF;
 t:=clock_timestamp();
 IF t>=least(deadline,c."expiresAt") THEN RAISE SQLSTATE 'P0004';END IF;
 UPDATE scc."PersonalGuestAndroidChallenge" q SET "consumedAt"=t,"deviceId"=linked WHERE q.id=attempt;
 RETURN linked;
EXCEPTION WHEN SQLSTATE 'P0004' THEN RETURN NULL;
END $g$;
CREATE FUNCTION scc.b09_guest_aware_enrollment_status(subj uuid,sid uuid,attempt uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $g$
DECLARE c scc."PersonalGuestAndroidChallenge"%ROWTYPE;
BEGIN
 SELECT * INTO c FROM scc."PersonalGuestAndroidChallenge" x WHERE x.id=attempt;
 IF NOT FOUND THEN RETURN scc.b09_durable_android_enrollment_status(subj,sid,attempt);END IF;
 IF c."authSubject" IS DISTINCT FROM subj OR c."browserSession" IS DISTINCT FROM sid OR NOT coalesce(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN NULL;END IF;
 IF c."consumedAt" IS NOT NULL THEN RETURN 'linked';END IF;
 RETURN CASE WHEN clock_timestamp()<c."expiresAt" THEN 'pending' ELSE 'expired' END;
END $g$;
ALTER FUNCTION scc.b09_personal_guest_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_guest_aware_claim_route(uuid,text,uuid,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_guest_aware_enrollment_status(uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_personal_guest_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text),scc.b09_guest_aware_claim_route(uuid,text,uuid,text),scc.b09_guest_aware_enrollment_status(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
