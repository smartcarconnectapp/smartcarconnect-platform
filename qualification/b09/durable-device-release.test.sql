\set ON_ERROR_STOP on
CREATE SCHEMA scc;
CREATE SCHEMA scc_auth_private;
CREATE TABLE scc."AppUser"(id uuid primary key,"authSubject" uuid unique not null,status text not null);
CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid primary key,"vehicleId" uuid,"garageId" uuid);
CREATE TABLE scc."FleetOrganization"(id uuid primary key,"garageId" uuid,status text);
CREATE TABLE scc_auth_private."Active"(subj uuid,sid uuid,primary key(subj,sid));
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql STABLE
AS $$ SELECT EXISTS (SELECT FROM scc_auth_private."Active" WHERE subj=$1 AND sid=$2) $$;
-- Deliberate fixture of the Phase 1 admission interface. Full Phase 1 schema qualification is separate.
CREATE TABLE scc.fixture_admission(u uuid,v uuid,g uuid,p uuid,k text,b text,f uuid);
CREATE FUNCTION scc.b09_vehicle_drive_admission(uuid,uuid,uuid)
RETURNS TABLE(vehicle_id uuid,scope_id uuid,period_id uuid,scope_kind text,access_basis text,fleet_use_id uuid)
LANGUAGE sql STABLE AS $$ SELECT v,g,p,k,b,f FROM scc.fixture_admission WHERE u=$1 AND v=$2 AND g=$3 $$;
\ir durable-gps-admission-candidate.sql
\ir durable-android-enrollment-candidate.sql
\ir durable-android-renewal-candidate.sql
\ir durable-android-enrollment-routes-candidate.sql
\ir durable-android-revoke-candidate.sql
CREATE ROLE fixture_web NOLOGIN;
DO $test$
DECLARE
 u uuid := '00000000-0000-4000-8000-000000000001';
 other uuid := '00000000-0000-4000-8000-000000000002';
 subj uuid := '00000000-0000-4000-8000-000000000003';
 other_subj uuid := '00000000-0000-4000-8000-000000000004';
 sid uuid := '00000000-0000-4000-8000-000000000005';
 other_sid uuid := '00000000-0000-4000-8000-000000000006';
 car uuid := '00000000-0000-4000-8000-000000000007';
 garage uuid := '00000000-0000-4000-8000-000000000008';
 period uuid := '00000000-0000-4000-8000-000000000009';
 attempt uuid := '00000000-0000-4000-8000-000000000010';
 handset uuid := '00000000-0000-4000-8000-000000000011';
 proof text:=repeat('a',64); original text:=repeat('b',64); rotated text:=repeat('c',64);
 t timestamptz; revoke_time timestamptz;
BEGIN
 INSERT INTO scc."AppUser" VALUES(u,subj,'ACTIVE'),(other,other_subj,'ACTIVE');
 INSERT INTO scc_auth_private."Active" VALUES(subj,sid),(other_subj,other_sid);
 INSERT INTO scc."VehicleOwnershipPeriod" VALUES(period,car,garage);
 INSERT INTO scc.fixture_admission VALUES(u,car,garage,period,'PERSONAL','VEHICLE_OWNER',NULL);
 IF scc.b09_durable_android_issue_scope(other_subj,other_sid,car,'PERSONAL',garage,period,NULL,attempt,proof) IS DISTINCT FROM false THEN RAISE EXCEPTION 'foreign admission'; END IF;
 IF scc.b09_durable_android_issue_scope(subj,sid,car,'PERSONAL',garage,period,NULL,attempt,proof) IS DISTINCT FROM true THEN RAISE EXCEPTION 'issue'; END IF;
 IF scc.b09_durable_android_claim_route(attempt,proof,handset,original) IS DISTINCT FROM handset THEN RAISE EXCEPTION 'claim'; END IF;
 IF scc.b09_durable_android_claim_route(attempt,proof,handset,original) IS NOT NULL THEN RAISE EXCEPTION 'replay'; END IF;
 SELECT "enrolledAt" INTO t FROM scc."DurableAndroidDevice" WHERE id=handset;
 UPDATE scc."DurableAndroidDevice" SET "expiresAt"=clock_timestamp()+interval '1 hour' WHERE id=handset;
 IF scc.b09_durable_android_credential_route(handset,original,'rotate',rotated) IS NULL THEN RAISE EXCEPTION 'renew'; END IF;
 IF NOT EXISTS(SELECT FROM scc."DurableAndroidDevice" WHERE id=handset AND "enrolledAt"=t AND "expiresAt"="renewedAt"+interval '30 days') THEN RAISE EXCEPTION 'device continuity'; END IF;
 IF scc.b09_durable_android_credential_route(handset,original,'verify',NULL) IS NOT NULL THEN RAISE EXCEPTION 'old credential accepted'; END IF;
 IF scc.b09_durable_android_revoke(other_subj,other_sid,handset) IS DISTINCT FROM false OR scc.b09_durable_android_revoke(subj,other_sid,handset) IS DISTINCT FROM false THEN RAISE EXCEPTION 'foreign revoke'; END IF;
 IF scc.b09_durable_android_revoke(subj,sid,handset) IS DISTINCT FROM true THEN RAISE EXCEPTION 'own revoke'; END IF;
 SELECT "revokedAt" INTO revoke_time FROM scc."DurableAndroidDevice" WHERE id=handset;
 IF revoke_time IS NULL OR scc.b09_durable_android_revoke(subj,sid,handset) IS DISTINCT FROM true OR NOT EXISTS(SELECT FROM scc."DurableAndroidDevice" WHERE id=handset AND "revokedAt"=revoke_time) THEN RAISE EXCEPTION 'revoke retry'; END IF;
 IF scc.b09_durable_android_credential_route(handset,rotated,'verify',NULL) IS NOT NULL THEN RAISE EXCEPTION 'revoked accepted'; END IF;
 IF has_function_privilege('fixture_web','scc.b09_durable_android_revoke(uuid,uuid,uuid)','EXECUTE') OR has_table_privilege('fixture_web','scc."DurableAndroidDevice"','SELECT') THEN RAISE EXCEPTION 'unexpected runtime permissions'; END IF;
END;
$test$;
SELECT 'PASS: eligible enrollment, account isolation, renewal, revocation, closed ACL' AS result;
