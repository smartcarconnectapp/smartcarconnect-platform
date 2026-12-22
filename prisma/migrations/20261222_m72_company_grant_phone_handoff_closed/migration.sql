-- M72 closed schema: builds on exact canonical M70/M71 company grant writer.
-- No organization roles/memberships are created. NOT applied to any hosted database.
BEGIN;
CREATE TABLE scc.company_grant_android_challenge (
 id uuid PRIMARY KEY,
 grant_id uuid NOT NULL REFERENCES scc.company_vehicle_driver_grant(id) ON DELETE RESTRICT,
 auth_subject uuid NOT NULL, browser_session uuid NOT NULL,
 organization_id uuid NOT NULL, vehicle_id uuid NOT NULL, period_id uuid NOT NULL,
 proof_digest text NOT NULL CHECK(proof_digest ~ '^[0-9a-f]{64}$'),
 issued_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 consumed_at timestamptz,
 device_id uuid REFERENCES scc."DurableAndroidDevice"(id),
 CHECK(expires_at>issued_at AND expires_at<=issued_at+interval '2 minutes'),
 CHECK((consumed_at IS NULL)=(device_id IS NULL)),
 CHECK(consumed_at IS NULL OR consumed_at>=issued_at AND consumed_at<expires_at)
);
CREATE INDEX company_grant_android_challenge_expiry ON scc.company_grant_android_challenge(expires_at);
ALTER TABLE scc.company_grant_android_challenge ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.company_grant_android_challenge OWNER TO scc_migration_login;
REVOKE ALL ON scc.company_grant_android_challenge FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE TABLE scc.home_share_company_grant_request (
 id uuid PRIMARY KEY, grant_id uuid NOT NULL REFERENCES scc.company_vehicle_driver_grant(id) ON DELETE RESTRICT,
 subject uuid NOT NULL, browser_session uuid NOT NULL,
 device_id uuid NOT NULL REFERENCES scc."DurableAndroidDevice"(id),
 organization_id uuid NOT NULL, vehicle_id uuid NOT NULL, period_id uuid NOT NULL,
 action text NOT NULL CHECK(action IN ('start','stop')),
 issued_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 consumed_at timestamptz,
 CHECK(expires_at>issued_at AND expires_at<=issued_at+interval '90 seconds')
);
CREATE INDEX home_share_company_grant_request_expiry ON scc.home_share_company_grant_request(device_id,expires_at);
ALTER TABLE scc.home_share_company_grant_request ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.home_share_company_grant_request OWNER TO scc_migration_login;
REVOKE ALL ON scc.home_share_company_grant_request FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Browser subject/session comes only from the verified identity boundary.
CREATE FUNCTION scc.b09_m72_grant_for_subject(subj uuid,sid uuid,org uuid,veh uuid,per uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $f$
 SELECT scc.b09_company_grant_only(u.id,veh,per,o."garageId")
 FROM scc."AppUser" u JOIN scc."FleetOrganization" o ON o.id=org AND o.status='ACTIVE'
 WHERE u."authSubject"=subj AND u.status='ACTIVE'
   AND COALESCE(scc_auth_private.is_live_session(subj,sid),false);
$f$;

-- Device row (when any) is locked before organization/grant, matching M71.
CREATE FUNCTION scc.b09_m72_lock_grant(gid uuid,subj uuid,sid uuid,org uuid,veh uuid,per uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
BEGIN
 IF gid IS NULL THEN RETURN false; END IF;
 PERFORM FROM scc."FleetOrganization" o WHERE o.id=org AND o.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN false; END IF;
 PERFORM FROM scc.company_vehicle_driver_grant g
 JOIN scc."AppUser" u ON u.id=g.recipient_id AND u."authSubject"=subj AND u.status='ACTIVE'
 JOIN scc."FleetOrganization" o ON o.id=g.organization_id
 JOIN scc."Vehicle" v ON v.id=veh AND v."garageId"=o."garageId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" p ON p.id=per AND p."vehicleId"=veh AND p."garageId"=o."garageId"
 WHERE g.id=gid AND g.organization_id=org AND g.vehicle_id=veh AND g.period_id=per
   AND p."endedAt" IS NULL AND p."startedAt"<=clock_timestamp()
   AND g.accepted_at<=clock_timestamp() AND g.closed_at IS NULL
   AND (g.ends_at IS NULL OR g.ends_at>clock_timestamp())
 FOR SHARE OF g,u,v,p;
 IF NOT FOUND THEN RETURN false; END IF;
 RETURN scc.b09_m72_grant_for_subject(subj,sid,org,veh,per) IS NOT DISTINCT FROM gid;
END $f$;

-- Wrapper called only behind existing company enrollment and the new authorized-accounts gate.
CREATE FUNCTION scc.b09_m72_company_driver_issue_scope(subj uuid,sid uuid,veh uuid,org uuid,per uuid,attempt uuid,proof text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid; gid uuid; t timestamptz; until_at timestamptz;
BEGIN
 IF attempt IS NULL OR proof IS NULL OR proof !~ '^[0-9a-f]{64}$' OR NOT COALESCE(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN false; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=subj AND u.status='ACTIVE';
 IF NOT FOUND OR EXISTS(SELECT FROM scc.company_grant_android_challenge c WHERE c.id=attempt) THEN RETURN false; END IF;
 gid:=scc.b09_m72_grant_for_subject(subj,sid,org,veh,per);
 IF gid IS NULL THEN
   IF scc.b09_company_grant_present(actor,veh,per,org) THEN RETURN false; END IF;
   RETURN scc.b09_company_driver_issue_scope(subj,sid,veh,org,per,attempt,proof);
 END IF;
 IF EXISTS(SELECT FROM scc."DurableAndroidDevice" d WHERE d."userId"=actor AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp())
   OR EXISTS(SELECT FROM scc."DurableAndroidEnrollmentChallenge" c WHERE c.id=attempt)
   OR EXISTS(SELECT FROM scc."PersonalGuestAndroidChallenge" c WHERE c.id=attempt)
   OR NOT scc.b09_m72_lock_grant(gid,subj,sid,org,veh,per) THEN RETURN false; END IF;
 t:=clock_timestamp();
 SELECT least(t+interval '2 minutes',g.ends_at) INTO until_at FROM scc.company_vehicle_driver_grant g WHERE g.id=gid;
 IF NOT FOUND OR until_at<=t THEN RETURN false; END IF;
 INSERT INTO scc.company_grant_android_challenge
 (id,grant_id,auth_subject,browser_session,organization_id,vehicle_id,period_id,proof_digest,issued_at,expires_at)
 VALUES(attempt,gid,subj,sid,org,veh,per,proof,t,until_at) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $f$;

CREATE FUNCTION scc.b09_m72_android_claim(attempt uuid,proof text,dev uuid,credential text,guest_enabled boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE c scc.company_grant_android_challenge%ROWTYPE; g scc.company_vehicle_driver_grant%ROWTYPE;
 actor uuid; old scc."DurableAndroidDevice"%ROWTYPE; t timestamptz; linked uuid;
BEGIN
 SELECT * INTO c FROM scc.company_grant_android_challenge x WHERE x.id=attempt FOR UPDATE;
 IF NOT FOUND THEN
   IF guest_enabled IS TRUE THEN RETURN scc.b09_guest_aware_claim_route(attempt,proof,dev,credential); END IF;
   RETURN scc.b09_durable_android_claim_route(attempt,proof,dev,credential);
 END IF;
 IF dev IS NULL OR proof IS NULL OR credential IS NULL OR proof !~ '^[0-9a-f]{64}$' OR credential !~ '^[0-9a-f]{64}$'
   OR proof=credential OR c.proof_digest IS DISTINCT FROM proof OR c.consumed_at IS NOT NULL
   OR c.expires_at<=clock_timestamp() THEN RETURN NULL; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=c.auth_subject AND u.status='ACTIVE';
 IF NOT FOUND THEN RETURN NULL; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-m72-enrollment:'||actor::text,0));
 SELECT * INTO old FROM scc."DurableAndroidDevice" d WHERE d.id=dev FOR UPDATE;
 IF FOUND AND (old."userId" IS DISTINCT FROM actor OR old."credentialDigest" IS DISTINCT FROM credential
     OR old."revokedAt" IS NOT NULL OR old."expiresAt"<=clock_timestamp()) THEN RETURN NULL; END IF;
 IF EXISTS(SELECT FROM scc."DurableAndroidDevice" d WHERE d."userId"=actor AND d.id<>dev
      AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp()) THEN RETURN NULL; END IF;
 SELECT * INTO g FROM scc.company_vehicle_driver_grant x WHERE x.id=c.grant_id;
 IF NOT FOUND OR g.recipient_id IS DISTINCT FROM actor OR NOT scc.b09_m72_lock_grant(
      c.grant_id,c.auth_subject,c.browser_session,c.organization_id,c.vehicle_id,c.period_id) THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 IF t>=c.expires_at THEN RETURN NULL; END IF;
 IF old.id=dev THEN linked:=dev;
 ELSE
  INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
    VALUES(dev,actor,credential,t,t+interval '30 days')
    ON CONFLICT DO NOTHING RETURNING id INTO linked;
 END IF;
 IF linked IS NULL THEN RETURN NULL; END IF;
 UPDATE scc.company_grant_android_challenge x SET consumed_at=t,device_id=linked WHERE x.id=attempt;
 RETURN linked;
END $f$;

CREATE FUNCTION scc.b09_m72_android_enrollment_status(subj uuid,sid uuid,attempt uuid,guest_enabled boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE c scc.company_grant_android_challenge%ROWTYPE; g scc.company_vehicle_driver_grant%ROWTYPE;
BEGIN
 SELECT * INTO c FROM scc.company_grant_android_challenge x WHERE x.id=attempt;
 IF NOT FOUND THEN
   IF guest_enabled IS TRUE THEN RETURN scc.b09_guest_aware_enrollment_status(subj,sid,attempt); END IF;
   RETURN scc.b09_durable_android_enrollment_status(subj,sid,attempt);
 END IF;
 IF c.auth_subject IS DISTINCT FROM subj OR c.browser_session IS DISTINCT FROM sid
    OR NOT COALESCE(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN NULL; END IF;
 IF c.expires_at<=clock_timestamp() THEN RETURN 'expired'; END IF;
 SELECT * INTO g FROM scc.company_vehicle_driver_grant x WHERE x.id=c.grant_id;
 IF NOT FOUND OR scc.b09_m72_grant_for_subject(subj,sid,c.organization_id,c.vehicle_id,c.period_id) IS DISTINCT FROM c.grant_id THEN RETURN NULL; END IF;
 IF c.consumed_at IS NULL THEN RETURN 'pending'; END IF;
 RETURN (SELECT 'linked' FROM scc."DurableAndroidDevice" d WHERE d.id=c.device_id AND d."userId"=g.recipient_id
   AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp());
END $f$;

CREATE FUNCTION scc.home_share_company_grant_context(subj uuid,sid uuid,veh uuid,per uuid,org uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE gid uuid; actor uuid; dev uuid; sharing_here boolean; competing boolean;
BEGIN
 gid:=scc.b09_m72_grant_for_subject(subj,sid,org,veh,per);
 IF gid IS NULL THEN RETURN NULL; END IF;
 SELECT g.recipient_id INTO actor FROM scc.company_vehicle_driver_grant g WHERE g.id=gid;
 SELECT CASE WHEN count(*)=1 THEN (array_agg(d.id))[1] END INTO dev FROM scc."DurableAndroidDevice" d
   WHERE d."userId"=actor AND d."enrolledAt"<=statement_timestamp() AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp();
 IF dev IS NULL THEN RETURN jsonb_build_object('status','ready','deviceId',NULL,'audienceOwnerId',NULL,
   'recipient','เจ้าของบริษัทที่มีสิทธิ์','sharingState','unavailable'); END IF;
 SELECT COALESCE(bool_or(q."deviceId"=dev AND q."userId"=actor AND q."vehicleId"=veh AND q."periodId"=per
    AND q."companyVehicleDriverGrantId"=gid),false),count(*)>0
 INTO sharing_here,competing FROM scc."PersonalLocationShare" q
 WHERE (q."deviceId"=dev OR q."vehicleId"=veh)
   AND q."stoppedAt" IS NULL AND q."startedAt"<=statement_timestamp() AND q."endsAt">statement_timestamp();
 RETURN jsonb_build_object('status','ready','deviceId',dev,'audienceOwnerId',NULL,'recipient','เจ้าของบริษัทที่มีสิทธิ์',
   'sharingState',CASE WHEN sharing_here THEN 'sharing' WHEN competing THEN 'unavailable' ELSE 'stopped' END);
END $f$;

CREATE FUNCTION scc.home_share_company_grant_issue(subj uuid,sid uuid,dev uuid,veh uuid,per uuid,org uuid,act text,consent boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE t timestamptz; until_at timestamptz; rid uuid; gid uuid;
BEGIN
 IF act NOT IN ('start','stop') OR act IS NULL OR consent IS DISTINCT FROM (act='start') THEN RETURN NULL; END IF;
 SELECT d.id INTO rid FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE d.id=dev AND u."authSubject"=subj AND u.status='ACTIVE'
  AND d."enrolledAt"<=clock_timestamp() AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp()
 FOR UPDATE OF d;
 IF NOT FOUND THEN RETURN NULL; END IF;
 gid:=scc.b09_m72_grant_for_subject(subj,sid,org,veh,per);
 IF gid IS NULL OR NOT scc.b09_m72_lock_grant(gid,subj,sid,org,veh,per) THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 SELECT least(t+interval '90 seconds',g.ends_at,d."expiresAt") INTO until_at
 FROM scc.company_vehicle_driver_grant g CROSS JOIN scc."DurableAndroidDevice" d WHERE g.id=gid AND d.id=dev;
 IF NOT FOUND OR until_at<=t THEN RETURN NULL; END IF;
 DELETE FROM scc.home_share_company_grant_request q WHERE q.device_id=dev AND q.expires_at<=t;
 UPDATE scc.home_share_company_grant_request q SET consumed_at=t WHERE q.device_id=dev AND q.consumed_at IS NULL;
 UPDATE scc.home_share_request q SET consumed_at=t WHERE q.device_id=dev AND q.consumed_at IS NULL;
 INSERT INTO scc.home_share_company_grant_request
 (id,grant_id,subject,browser_session,device_id,organization_id,vehicle_id,period_id,action,issued_at,expires_at)
 VALUES(gen_random_uuid(),gid,subj,sid,dev,org,veh,per,act,t,until_at) RETURNING id INTO rid;
 RETURN rid;
END $f$;

CREATE FUNCTION scc.home_share_company_grant_claim(rid uuid,dev uuid,digest text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE c scc.home_share_company_grant_request%ROWTYPE; subj uuid; t timestamptz; device_until timestamptz;
BEGIN
 IF digest IS NULL OR digest !~ '^[0-9a-f]{64}$' THEN RETURN NULL; END IF;
 SELECT u."authSubject",d."expiresAt" INTO subj,device_until
 FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE d.id=dev AND d."credentialDigest"=digest AND u.status='ACTIVE'
  AND d."enrolledAt"<=clock_timestamp() AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp()
 FOR UPDATE OF d;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT * INTO c FROM scc.home_share_company_grant_request q
 WHERE q.id=rid AND q.device_id=dev AND q.subject=subj AND q.consumed_at IS NULL FOR UPDATE;
 IF NOT FOUND OR NOT scc.b09_m72_lock_grant(c.grant_id,c.subject,c.browser_session,c.organization_id,c.vehicle_id,c.period_id)
    OR EXISTS (SELECT FROM scc.home_share_request z WHERE z.device_id=dev AND z.issued_at>c.issued_at) THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 IF t>=least(c.expires_at,device_until) THEN RETURN NULL; END IF;
 UPDATE scc.home_share_company_grant_request q SET consumed_at=t WHERE q.id=rid AND q.consumed_at IS NULL;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('kind','COMPANY','vehicleId',c.vehicle_id,'periodId',c.period_id,
    'scopeId',c.organization_id,'action',c.action,'audienceOwnerId',NULL);
END $f$;

CREATE FUNCTION scc.b09_m72_company_grant_android_download(subj uuid,sid uuid,veh uuid,per uuid,org uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT scc.b09_m72_grant_for_subject(subj,sid,org,veh,per) IS NOT NULL;
$f$;

ALTER FUNCTION scc.b09_m72_company_grant_android_download(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_m72_company_grant_android_download(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER FUNCTION scc.b09_m72_grant_for_subject(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_m72_lock_grant(uuid,uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_m72_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_m72_android_claim(uuid,text,uuid,text,boolean) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_m72_android_enrollment_status(uuid,uuid,uuid,boolean) OWNER TO scc_migration_login;
ALTER FUNCTION scc.home_share_company_grant_context(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.home_share_company_grant_issue(uuid,uuid,uuid,uuid,uuid,uuid,text,boolean) OWNER TO scc_migration_login;
ALTER FUNCTION scc.home_share_company_grant_claim(uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_m72_grant_for_subject(uuid,uuid,uuid,uuid,uuid),
 scc.b09_m72_lock_grant(uuid,uuid,uuid,uuid,uuid,uuid),
 scc.b09_m72_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text),
 scc.b09_m72_android_claim(uuid,text,uuid,text,boolean),scc.b09_m72_android_enrollment_status(uuid,uuid,uuid,boolean),
 scc.home_share_company_grant_context(uuid,uuid,uuid,uuid,uuid),
 scc.home_share_company_grant_issue(uuid,uuid,uuid,uuid,uuid,uuid,text,boolean),scc.home_share_company_grant_claim(uuid,uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- The seven checked entry points remain closed. Apply the separate reviewed
-- rollout ACL only when the hosted gates and the exact RC14 artifact are ready.
COMMIT;
