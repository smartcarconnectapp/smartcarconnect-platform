-- M44: canonical vehicle location and Android handset enrollment. No GPS write privileges granted to runtime.
BEGIN;
-- Accept a clean ledger baseline or only the exact closed legacy object contract.
-- The checksum covers structural catalog metadata and effective privileges, not user rows.
DO $m44_preflight$
DECLARE
 previous_search_path text := current_setting('search_path');
 has_device boolean;
 has_challenge boolean;
 existing record;
BEGIN
 PERFORM set_config('search_path','pg_catalog',true);
 has_device := to_regclass('scc."DurableAndroidDevice"') IS NOT NULL;
 has_challenge := to_regclass('scc."DurableAndroidEnrollmentChallenge"') IS NOT NULL;
 IF has_device <> has_challenge THEN RAISE EXCEPTION 'M44 refused: partial legacy Android registry'; END IF;
 IF has_device THEN
   LOCK TABLE scc."DurableAndroidDevice", scc."DurableAndroidEnrollmentChallenge" IN ACCESS EXCLUSIVE MODE;
 END IF;
 SELECT a.* INTO existing FROM (
WITH shape AS (
 SELECT c.relname AS obj,'table' AS category,c.relname AS key,
 jsonb_build_array(c.relkind,pg_get_userbyid(c.relowner),c.relrowsecurity,c.relforcerowsecurity,c.relpersistence,
 EXISTS(SELECT 1 FROM pg_policy y WHERE y.polrelid=c.oid),
 (SELECT bool_or(has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) FROM unnest(ARRAY['scc_app_login','anon','authenticated','service_role']) r)) AS v
 FROM pg_class c WHERE c.oid IN (to_regclass('scc."DurableAndroidDevice"'),to_regclass('scc."DurableAndroidEnrollmentChallenge"'))
 UNION ALL
 SELECT c.relname,'column',a.attname,jsonb_build_array(a.attnum,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attgenerated,a.attidentity,pg_get_expr(d.adbin,d.adrelid),col.collname)
 FROM pg_class c JOIN pg_attribute a ON a.attrelid=c.oid LEFT JOIN pg_attrdef d ON d.adrelid=c.oid AND d.adnum=a.attnum LEFT JOIN pg_collation col ON col.oid=a.attcollation
 WHERE c.oid IN (to_regclass('scc."DurableAndroidDevice"'),to_regclass('scc."DurableAndroidEnrollmentChallenge"')) AND a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT c.relname,'constraint',co.conname,jsonb_build_array(pg_get_constraintdef(co.oid),co.convalidated)
 FROM pg_class c JOIN pg_constraint co ON co.conrelid=c.oid WHERE c.oid IN (to_regclass('scc."DurableAndroidDevice"'),to_regclass('scc."DurableAndroidEnrollmentChallenge"'))
 UNION ALL
 SELECT c.relname,'index',i.relname,jsonb_build_array(pg_get_indexdef(x.indexrelid),x.indisvalid,x.indisready)
 FROM pg_class c JOIN pg_index x ON x.indrelid=c.oid JOIN pg_class i ON i.oid=x.indexrelid WHERE c.oid IN (to_regclass('scc."DurableAndroidDevice"'),to_regclass('scc."DurableAndroidEnrollmentChallenge"'))
 UNION ALL
 SELECT c.relname,'trigger',t.tgname,jsonb_build_array(pg_get_triggerdef(t.oid),t.tgenabled)
 FROM pg_class c JOIN pg_trigger t ON t.tgrelid=c.oid WHERE c.oid IN (to_regclass('scc."DurableAndroidDevice"'),to_regclass('scc."DurableAndroidEnrollmentChallenge"')) AND NOT t.tgisinternal
), entrypoints AS (
 SELECT p.proname,pg_get_function_identity_arguments(p.oid) AS args,pg_get_function_result(p.oid) AS result,
 pg_get_userbyid(p.proowner) AS owner,p.prosecdef AS secdef,p.provolatile AS volatility,p.proconfig AS config,
 (SELECT bool_or(has_function_privilege(r,p.oid,'EXECUTE')) FROM unnest(ARRAY['scc_app_login','anon','authenticated','service_role']) r) AS open
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname ~ '^b09_(durable|vehicle_drive)' AND p.prokind='f'
) SELECT
 (SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(shape) ORDER BY obj COLLATE "C",category COLLATE "C",key COLLATE "C")::text,'[]'),'UTF8')),'hex') FROM shape) AS shape_checksum,
 (SELECT count(*) FROM shape) AS items,
 (SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(entrypoints) ORDER BY proname COLLATE "C",args COLLATE "C")::text,'[]'),'UTF8')),'hex') FROM entrypoints) AS fn_checksum,
 (SELECT count(*) FROM entrypoints) AS fns
 ) a;
 IF NOT has_device AND existing.items=0 AND existing.fns=0 THEN
   PERFORM set_config('scc_m44.has_legacy','off',true);
 ELSIF has_device AND existing.items=38 AND existing.fns=10
       AND existing.shape_checksum='0655678be293f3ecf694cd5fe80fa4549d8d9074b78cad68ffe97b29ed201023'
       AND existing.fn_checksum='68fbb78c5f9b102bad434a078add97f82f74f212a091816354e076b989cad40c' THEN
   PERFORM set_config('scc_m44.has_legacy','on',true);
 ELSE
   RAISE EXCEPTION 'M44 refused: unknown Android registry schema or grants'
      USING DETAIL=format('items=%s shape=%s functions=%s signatures=%s',existing.items,existing.shape_checksum,existing.fns,existing.fn_checksum);
 END IF;
 PERFORM set_config('search_path',previous_search_path,true);
END $m44_preflight$;

-- Source: qualification/b02/visibility-candidate.sql
-- B02 candidate only. Apply to disposable PostgreSQL for qualification; no hosted slot assigned.

CREATE FUNCTION scc.b02_android_visibility(p_subject uuid,p_session uuid,p_assignment uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz := clock_timestamp();
 a scc."FleetDriverAssignment"%ROWTYPE;
 u uuid;
 sources integer;
 b_id uuid;
 session_id uuid;
 cadence integer;
 points jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT x.* INTO a FROM scc."FleetDriverAssignment" x
 JOIN scc."FleetMembership" m ON m."garageId"=x."garageId" AND m."userId"=u
   AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."FleetOrganization" org ON org."garageId"=x."garageId" AND org.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=x."periodId" AND op."vehicleId"=x."vehicleId"
   AND op."garageId"=x."ownedPeriodGarageId" AND op."startedAt"<=t AND op."endedAt" IS NULL
 JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."FleetMembership" dm ON dm.id=x."membershipId" AND dm."garageId"=x."garageId"
   AND dm."userId"=x."userId" AND dm.role='DRIVER' AND dm.status='ACTIVE' AND dm."revokedAt" IS NULL
 JOIN scc."AppUser" d ON d.id=x."userId" AND d.status='ACTIVE'
 WHERE x.id=p_assignment AND x."revokedAt" IS NULL AND x."startsAt"<=t
  AND (x."endsAt" IS NULL OR t<x."endsAt")
  AND (x."fleetUseId" IS NULL OR EXISTS (
    SELECT FROM scc."FleetVehicleUse" f WHERE f.id=x."fleetUseId" AND f."garageId"=x."garageId"
      AND f."vehicleId"=x."vehicleId" AND f."periodId"=x."periodId" AND f."revokedAt" IS NULL
      AND f."startsAt"<=t AND (f."endsAt" IS NULL OR t<f."endsAt")));
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 -- More than one admitted phone is ambiguous. Never select the freshest arbitrarily.
 SELECT count(*)::integer,(array_agg(x.id))[1] INTO sources,b_id FROM (
   SELECT b.id FROM scc."TelemetryBinding" b
   JOIN scc."TelemetrySource" s ON s.id=b."sourceId" AND s."garageId"=b."garageId" AND s."revokedAt" IS NULL
   WHERE b."garageId"=a."garageId" AND b."vehicleId"=a."vehicleId" AND b."periodId"=a."periodId"
     AND b."fleetUseId" IS NOT DISTINCT FROM a."fleetUseId" AND b."sourceKind"='PERSONAL_PHONE'
     AND b."startsAt"<=t AND b."revokedAt" IS NULL AND (b."endsAt" IS NULL OR t<b."endsAt")
     AND EXISTS (SELECT FROM scc."TelemetryCredential" c WHERE c."sourceId"=s.id AND c."garageId"=a."garageId"
       AND c."revokedAt" IS NULL AND c."validFrom"<=t AND t<c."validUntil"
       AND starts_with(c."keyRef",'b01-device:'||a.id::text||':'))
   LIMIT 2
 ) x;
 IF sources<>1 THEN RETURN jsonb_build_object('status','ready','authority',CASE WHEN sources=0 THEN 'unknown' ELSE 'ambiguous' END,'serverNow',t); END IF;
 SELECT ms.id,greatest(p."movingIntervalSeconds",p."stationaryIntervalSeconds") INTO session_id,cadence
 FROM scc."MobileTrackingSession" ms
 JOIN scc."TrackingWorkWindow" w ON w.id=ms."windowId" AND w."revokedAt" IS NULL AND w."startsAt"<=t AND t<w."endsAt"
 JOIN scc."TrackingPolicyRevision" p ON p.id=w."policyId" AND p."garageId"=a."garageId"
   AND p."revokedAt" IS NULL AND p."effectiveFrom"<=t AND (p."effectiveUntil" IS NULL OR t<p."effectiveUntil")
 JOIN scc."Consent" c ON c.id=ms."consentId" AND c."userId"=a."userId" AND c."revokedAt" IS NULL
   AND c.purpose='PHASE2_LOCATION_WORK_TIME' AND c."policyVersion"='b01-candidate-v1:'||a."garageId"::text
 WHERE ms."bindingId"=b_id AND ms."driverAssignmentId"=a.id AND ms."garageId"=a."garageId"
   AND ms."revokedAt" IS NULL AND ms."startsAt"<=t AND t<ms."endsAt"
 ORDER BY ms."startsAt" DESC,ms.id LIMIT 1;
 -- End/break/revocation immediately remove coordinates from the current-status surface.
 IF NOT FOUND THEN RETURN jsonb_build_object('status','ready','authority','inactive','serverNow',t); END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."occurredAt" DESC,x."receivedAt" DESC,x.id DESC),'[]'::jsonb)
 INTO points FROM (
   SELECT o.id,o."occurredAt",o."receivedAt",o.latitude,o.longitude,o."accuracyMeters"
   FROM scc."TelemetryObservation" o
   WHERE o."garageId"=a."garageId" AND o."vehicleId"=a."vehicleId" AND o."periodId"=a."periodId"
     AND o."bindingId"=b_id AND o."mobileSessionId"=session_id AND o."sourceKind"='PERSONAL_PHONE'
     AND o."occurredAt"<=t AND o."receivedAt"<=t AND t<o."expiresAt"
   ORDER BY o."occurredAt" DESC,o."receivedAt" DESC,o.id DESC LIMIT 2
 ) x;
 RETURN jsonb_build_object('status','ready','authority','active','serverNow',t,'cadenceSeconds',cadence,'points',points);
END $body$;
ALTER FUNCTION scc.b02_android_visibility(uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b02_android_visibility(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b02_android_visibility(uuid,uuid,uuid) TO scc_app_login;

-- Source: qualification/b02/owner-vehicle-location-candidate.sql
-- Candidate: owner location keyed by the canonical vehicle/current ownership period.

CREATE FUNCTION scc.b02_owner_vehicle_location(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz := clock_timestamp();
 u uuid;
 k text;
 owned_garage uuid;
 scope jsonb;
 a uuid;
 n int;
 legacy jsonb;
 keys uuid[];
 window_start timestamptz;
 window_end timestamptz;
 raw_point jsonb;
 snap jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT CASE WHEN g.kind='PERSONAL' THEN 'PERSONAL' ELSE 'COMPANY' END,g.id INTO k,owned_garage
 FROM scc."VehicleOwnershipPeriod" op
 JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=op."garageId"
 WHERE op.id=p_period AND v.id=p_vehicle AND op."endedAt" IS NULL AND op."startedAt"<=t
 AND (
   (g.kind='PERSONAL' AND g.id=p_scope AND EXISTS(SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g.id
     AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
   OR
   (g.kind='ORGANIZATION' AND EXISTS(SELECT 1 FROM scc."FleetMembership" m
     JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId" AND o.status='ACTIVE'
     WHERE o.id=p_scope AND o."garageId"=g.id AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
 );
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 scope:=jsonb_build_object('kind',k,'scopeId',p_scope,'vehicleId',p_vehicle,'periodId',p_period);
 snap:=jsonb_build_object('status','ready','view','owner','scope',scope,'sharingState','not_started','latest',NULL);
 -- M43 B01 has no personal writer authority. Never infer GPS from a fleet loan or leak a company session.
 IF k='PERSONAL' THEN RETURN snap; END IF;
 FOR a IN SELECT DISTINCT ms."driverAssignmentId"
 FROM scc."MobileTrackingSession" ms
 JOIN scc."FleetDriverAssignment" d ON d.id=ms."driverAssignmentId"
   AND d."garageId"=owned_garage AND d."ownedPeriodGarageId"=owned_garage AND d."fleetUseId" IS NULL
   AND d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d."revokedAt" IS NULL
 WHERE ms."garageId"=owned_garage AND ms."vehicleId"=p_vehicle AND ms."periodId"=p_period
   AND ms."startsAt"<=t AND t<ms."endsAt" AND ms."revokedAt" IS NULL
 LIMIT 2
 LOOP
   keys:=array_append(keys,a);
 END LOOP;
 n:=coalesce(cardinality(keys),0);
 IF n=0 THEN RETURN jsonb_set(snap,'{sharingState}','"stopped"'); END IF;
 IF n<>1 THEN RETURN jsonb_set(snap,'{sharingState}','"unknown"'); END IF;
 a:=keys[1];
 legacy:=scc.b02_android_visibility(p_subject,p_session,a);
 IF legacy->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}'; END IF;
 IF legacy->>'authority'='inactive' THEN RETURN jsonb_set(snap,'{sharingState}','"stopped"'); END IF;
 IF legacy->>'authority' IS DISTINCT FROM 'active' THEN RETURN jsonb_set(snap,'{sharingState}','"unknown"'); END IF;
 raw_point:=legacy#>'{points,0}';
 SELECT count(*)::int,min(x."startsAt"),min(x."endsAt") INTO n,window_start,window_end
 FROM (
   SELECT ms."startsAt",ms."endsAt" FROM scc."MobileTrackingSession" ms
   JOIN scc."Consent" c ON c.id=ms."consentId" AND c."userId"=ms."userId" AND c."revokedAt" IS NULL
   WHERE ms."driverAssignmentId"=a AND ms."garageId"=owned_garage AND ms."vehicleId"=p_vehicle AND ms."periodId"=p_period
   AND ms."startsAt"<=t AND t<ms."endsAt" AND ms."revokedAt" IS NULL
   AND (raw_point IS NULL OR EXISTS (
     SELECT 1 FROM scc."TelemetryObservation" o WHERE o.id=(raw_point->>'id')::uuid
       AND o."mobileSessionId"=ms.id AND o."garageId"=owned_garage AND o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."expiresAt">clock_timestamp()
   )) LIMIT 2
 ) x;
 IF n<>1 OR window_end<=clock_timestamp() THEN RETURN jsonb_set(snap,'{sharingState}','"unknown"'); END IF;
 RETURN snap || jsonb_build_object('sharingState','sharing',
   'startedAt',to_char(window_start AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'endsAt',to_char(window_end AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latest',CASE WHEN raw_point IS NULL THEN NULL ELSE jsonb_build_object(
    'occurredAt',to_char((raw_point->>'occurredAt')::timestamptz AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'receivedAt',to_char((raw_point->>'receivedAt')::timestamptz AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'latitude',raw_point->'latitude','longitude',raw_point->'longitude','accuracyMeters',raw_point->'accuracyMeters') END);
END $fn$;
ALTER FUNCTION scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid) TO scc_app_login;

-- Source: qualification/personal-location/vehicle-drive-admission-candidate.sql
-- B09 follow-up: private drive admission, separated from the account role.
-- Engineering candidate only. Not a migration, not a route, and not a GPS authorization.
-- A trusted server layer must resolve p_user from a verified live session or native
-- credential before consumption. Do not make this helper callable by clients.
-- Personal guest access is intentionally not inferred from a family viewer/editor
-- share. A separate time-bounded invitation and the reporter's GPS consent are
-- mandatory before the guest path is connected.
-- Preserve the A17 ownership period and shared-use grant. A single physical vehicle
-- may be eligible in both contexts, but each session must choose only one.

CREATE OR REPLACE FUNCTION scc.b09_vehicle_drive_admission(p_user uuid,p_vehicle uuid,p_scope uuid)
RETURNS TABLE(scope_kind text,scope_id uuid,vehicle_id uuid,period_id uuid,fleet_use_id uuid,access_basis text)
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog
AS $admission$

WITH vehicle AS (
 SELECT v.id,v."garageId" owner_garage,p.id period_id,g.kind,g."createdById" owner_id
 FROM scc."Vehicle" v
 JOIN scc."Garage" g ON g.id=v."garageId"
 JOIN scc."VehicleOwnershipPeriod" p ON p."vehicleId"=v.id AND p."garageId"=g.id
   AND p."startedAt"<=statement_timestamp() AND p."endedAt" IS NULL
 WHERE v.id=p_vehicle AND v.status='ACTIVE'
 AND EXISTS (SELECT 1 FROM scc."AppUser" u WHERE u.id=p_user AND u.status='ACTIVE')
), contexts AS (
 SELECT v.id vehicle_id,v.period_id,v.owner_garage scope_id,'PERSONAL'::text scope_kind,NULL::uuid fleet_use_id
 FROM vehicle v WHERE v.kind='PERSONAL' AND v.owner_garage=p_scope
 UNION ALL
 SELECT v.id,v.period_id,f."garageId",'COMPANY'::text,NULL::uuid
 FROM vehicle v JOIN scc."FleetOrganization" f ON f."garageId"=v.owner_garage AND f.status='ACTIVE'
 WHERE v.kind='ORGANIZATION' AND f."garageId"=p_scope
 UNION ALL
 SELECT v.id,v.period_id,x."garageId",'COMPANY'::text,x.id
 FROM vehicle v JOIN scc."FleetVehicleUse" x ON x."vehicleId"=v.id AND x."periodId"=v.period_id
 WHERE v.kind='PERSONAL' AND x."garageId"=p_scope
 AND scc.a17_use_current(x.id,x."garageId",v.id,v.period_id)
)
SELECT c.scope_kind,c.scope_id,c.vehicle_id,c.period_id,c.fleet_use_id,
 CASE WHEN c.scope_kind='PERSONAL' THEN 'VEHICLE_OWNER'
      WHEN EXISTS(SELECT 1 FROM scc."FleetMembership" m WHERE m."garageId"=c.scope_id
             AND m."userId"=p_user AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)
      THEN 'COMPANY_OWNER' ELSE 'ASSIGNED_DRIVER' END::text AS access_basis
FROM contexts c JOIN vehicle v ON v.id=c.vehicle_id
WHERE (c.scope_kind='PERSONAL' AND v.owner_id=p_user AND EXISTS (
 SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=c.scope_id AND m."userId"=p_user
 AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
OR (c.scope_kind='COMPANY' AND (
 EXISTS(SELECT 1 FROM scc."FleetMembership" m WHERE m."garageId"=c.scope_id AND m."userId"=p_user
 AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)
 OR EXISTS(
 SELECT 1 FROM scc."FleetDriverAssignment" a
 JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId"
 WHERE a."garageId"=c.scope_id AND a."vehicleId"=c.vehicle_id AND a."periodId"=c.period_id AND a."userId"=p_user
 AND a."fleetUseId" IS NOT DISTINCT FROM c.fleet_use_id
 AND a."revokedAt" IS NULL AND a."startsAt"<=statement_timestamp()
 AND (a."endsAt" IS NULL OR a."endsAt">statement_timestamp())
 AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 )))

$admission$;
ALTER FUNCTION scc.b09_vehicle_drive_admission(uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_vehicle_drive_admission(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/durable-gps-admission-candidate.sql
-- Candidate only: internal read-only authority for durable GPS enrollment.
-- No runtime grant, feature flag, enrollment, reader or writer is enabled here.
-- Use the existing Phase 1 admission and SCC Auth session checks rather than pilot rows.
CREATE OR REPLACE FUNCTION scc.b09_durable_gps_admission(
  p_subject uuid, p_session uuid, p_vehicle uuid, p_scope uuid, p_period uuid
) RETURNS TABLE (scope_kind text, access_basis text, may_enroll boolean, may_read_precise boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog
AS $gps_admission$
  WITH actor AS MATERIALIZED (
    SELECT u.id FROM scc."AppUser" u
    WHERE u."authSubject" = p_subject
      AND u.status = 'ACTIVE'
      AND scc_auth_private.is_live_session(p_subject,p_session)
  ), admitted AS MATERIALIZED (
    SELECT a.scope_kind, a.access_basis, o."garageId" AS owning_scope
    FROM actor u
    CROSS JOIN LATERAL scc.b09_vehicle_drive_admission(u.id,p_vehicle,p_scope) a
    JOIN scc."VehicleOwnershipPeriod" o ON o.id=a.period_id AND o."vehicleId"=a.vehicle_id
    WHERE a.vehicle_id=p_vehicle AND a.scope_id=p_scope AND a.period_id=p_period
      AND (
        (a.scope_kind='PERSONAL' AND a.access_basis IN ('VEHICLE_OWNER','ASSIGNED_DRIVER'))
        OR (a.scope_kind='COMPANY' AND a.access_basis IN ('COMPANY_OWNER','ASSIGNED_DRIVER'))
      )
  )
  SELECT m.scope_kind,m.access_basis,true,
    m.owning_scope=p_scope AND m.access_basis IN ('VEHICLE_OWNER','COMPANY_OWNER')
  FROM admitted m
  WHERE (SELECT count(*) FROM admitted)=1;
$gps_admission$;
REVOKE ALL ON FUNCTION scc.b09_durable_gps_admission(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;
-- The shipping migration must run as the restricted SCC schema maintainer.
-- Do not grant EXECUTE to the app/web roles: a later, scoped authenticated API is separate.

-- Source: qualification/personal-location/durable-android-enrollment-candidate.sql
-- Candidate-only: account handset enrollment, not consent or vehicle authority.
-- Apply after durable-gps-admission-candidate.sql in an isolated qualification DB.
-- The trusted API must derive and supply digests; never accept browser claims as identity,
-- include credentials in URLs, or log these arguments. No web/runtime grants in this file.
DO $m44_create$
BEGIN
 IF current_setting('scc_m44.has_legacy')='off' THEN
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
 END IF;
END $m44_create$;

CREATE OR REPLACE FUNCTION scc.b09_durable_android_issue(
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

CREATE OR REPLACE FUNCTION scc.b09_durable_android_claim(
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

CREATE OR REPLACE FUNCTION scc.b09_durable_android_can_use(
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

-- Source: qualification/personal-location/durable-android-renewal-candidate.sql
-- Candidate only. Append after durable-android-enrollment-candidate.sql.
-- Enrollment timestamp must remain stable across successful renewal.
DO $m44_device_renewal$
BEGIN
 IF current_setting('scc_m44.has_legacy')='off' THEN
ALTER TABLE scc."DurableAndroidDevice" DROP CONSTRAINT durable_android_device_initial_expiry,
 ADD COLUMN "renewedAt" timestamptz,
 ADD CHECK ("renewedAt" IS NULL OR "renewedAt">="enrolledAt"),
 ADD CHECK ("expiresAt">coalesce("renewedAt","enrolledAt") AND
            "expiresAt"<=coalesce("renewedAt","enrolledAt")+interval '30 days');
 END IF;
END $m44_device_renewal$;

CREATE OR REPLACE FUNCTION scc.b09_durable_android_credential(
  p_device uuid,p_current_digest text,p_action text,p_next_digest text
) RETURNS timestamptz LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog
AS $credential$
DECLARE row_device scc."DurableAndroidDevice"%ROWTYPE;
        n timestamptz;
BEGIN
 IF p_device IS NULL OR p_current_digest IS NULL OR p_current_digest !~ '^[0-9a-f]{64}$'
   OR p_action IS NULL OR p_action NOT IN ('verify','rotate')
   OR (p_action='verify' AND p_next_digest IS NOT NULL)
   OR (p_action='rotate' AND (p_next_digest IS NULL OR p_next_digest !~ '^[0-9a-f]{64}$'
                                 OR p_next_digest=p_current_digest)) THEN RETURN NULL; END IF;
 SELECT d.* INTO row_device FROM scc."DurableAndroidDevice" d
 JOIN scc."AppUser" u ON u.id=d."userId" AND u.status='ACTIVE'
 WHERE d.id=p_device AND d."credentialDigest"=p_current_digest AND d."revokedAt" IS NULL
 FOR UPDATE OF d FOR SHARE OF u;
 IF NOT FOUND THEN RETURN NULL; END IF;
 n:=clock_timestamp();
 IF n<row_device."enrolledAt" OR n>=row_device."expiresAt" THEN RETURN NULL; END IF;
 IF p_action='verify' THEN RETURN row_device."expiresAt"; END IF;
 -- A stale handset credential cannot be extended by replay.
 IF row_device."expiresAt">n+interval '7 days' THEN RETURN NULL; END IF;
 UPDATE scc."DurableAndroidDevice" d SET "credentialDigest"=p_next_digest,
   "renewedAt"=n,"expiresAt"=n+interval '30 days' WHERE d.id=p_device;
 RETURN n+interval '30 days';
EXCEPTION WHEN unique_violation THEN RETURN NULL;
END $credential$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_credential(uuid,text,text,text) FROM PUBLIC;

-- Source: qualification/personal-location/durable-android-enrollment-routes-candidate.sql
-- Candidate-only wrappers. Install as the restricted owner of the enrollment tables.
-- The web role receives ONLY these scoped entrypoints at approved DEV qualification.
CREATE OR REPLACE FUNCTION scc.b09_durable_android_issue_scope(
 subj uuid,sid uuid,vehicle uuid,p_scope_kind text,scope_ref uuid,period uuid,fleet_use uuid,attempt uuid,proof text
) RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog
AS $body$
DECLARE garage uuid;
BEGIN
 IF p_scope_kind='PERSONAL' AND fleet_use IS NULL THEN garage:=scope_ref;
 ELSIF p_scope_kind='COMPANY' THEN
   SELECT o."garageId" INTO garage FROM scc."FleetOrganization" o WHERE o.id=scope_ref AND o.status='ACTIVE';
 ELSE RETURN false; END IF;
 IF garage IS NULL OR NOT EXISTS(
   SELECT 1 FROM scc."AppUser" u
   CROSS JOIN LATERAL scc.b09_vehicle_drive_admission(u.id,vehicle,garage) a
   WHERE u."authSubject"=subj AND u.status='ACTIVE' AND a.scope_kind=p_scope_kind
     AND a.period_id=period AND a.fleet_use_id IS NOT DISTINCT FROM fleet_use
 ) THEN RETURN false; END IF;
 RETURN coalesce(scc.b09_durable_android_issue(subj,sid,vehicle,garage,period,attempt,proof),false);
END $body$;
CREATE OR REPLACE FUNCTION scc.b09_durable_android_claim_route(attempt uuid,proof text,device uuid,credential text)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $body$
 SELECT scc.b09_durable_android_claim(attempt,proof,device,credential);
$body$;
CREATE OR REPLACE FUNCTION scc.b09_durable_android_enrollment_status(subj uuid,sid uuid,attempt uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $body$
 SELECT CASE
 WHEN c."expiresAt"<=statement_timestamp() THEN 'expired'
 WHEN d.id IS NOT NULL AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp() THEN 'linked'
 WHEN c."consumedAt" IS NULL THEN 'pending' ELSE 'denied' END
 FROM scc."DurableAndroidEnrollmentChallenge" c
 LEFT JOIN scc."DurableAndroidDevice" d ON d.id=c."deviceId"
 WHERE c.id=attempt AND c."authSubject"=subj AND c."browserSession"=sid
   AND scc_auth_private.is_live_session(subj,sid);
$body$;
CREATE OR REPLACE FUNCTION scc.b09_durable_android_credential_route(device uuid,current_digest text,action text,next_digest text)
RETURNS timestamptz LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $body$
 SELECT scc.b09_durable_android_credential(device,current_digest,action,next_digest);
$body$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_issue_scope(uuid,uuid,uuid,text,uuid,uuid,uuid,uuid,text),
 scc.b09_durable_android_claim_route(uuid,text,uuid,text),scc.b09_durable_android_enrollment_status(uuid,uuid,uuid),
 scc.b09_durable_android_credential_route(uuid,text,text,text) FROM PUBLIC;
-- No grants to runtime or direct table access in this candidate.

-- Source: qualification/personal-location/durable-android-revoke-candidate.sql
-- Candidate only. Apply after durable Android enrollment + renewal under the existing restricted table owner.
-- No runtime grants here. This revokes an account's own handset, not a vehicle permission or location consent.
CREATE FUNCTION scc.b09_durable_android_revoke(p_subject uuid,p_session uuid,p_device uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog
AS $revoke$
DECLARE match_device uuid;
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR p_device IS NULL OR
    NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN false; END IF;
 SELECT d.id INTO match_device
 FROM scc."DurableAndroidDevice" d
 JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE d.id=p_device AND u."authSubject"=p_subject AND u.status='ACTIVE'
 FOR UPDATE OF d;
 IF NOT FOUND THEN RETURN false; END IF;
 UPDATE scc."DurableAndroidDevice" d SET "revokedAt"=greatest(clock_timestamp(),d."enrolledAt")
 WHERE d.id=match_device AND d."revokedAt" IS NULL;
 RETURN true;
END;
$revoke$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_revoke(uuid,uuid,uuid) FROM PUBLIC;

-- Source: qualification/personal-location/durable-android-list-candidate.sql
-- Staging candidate: account-only device overview. No direct access or runtime EXECUTE grant.
CREATE FUNCTION scc.b09_durable_android_list(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog
AS $body$
 SELECT CASE WHEN p_subject IS NOT NULL AND p_session IS NOT NULL AND scc_auth_private.is_live_session(p_subject,p_session)
 AND EXISTS(SELECT FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE') THEN coalesce((
 SELECT jsonb_agg(jsonb_build_object('id',x.id,'enrolledAt',x."enrolledAt",'expiresAt',x."expiresAt") ORDER BY x."enrolledAt" DESC,x.id)
 FROM (SELECT d.id,d."enrolledAt",d."expiresAt" FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp()
 ORDER BY d."enrolledAt" DESC,d.id LIMIT 20) x
 ),'[]'::jsonb) ELSE NULL END;
$body$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_list(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Source: qualification/personal-location/personal-location-candidate.sql
-- Candidate only: personal, owner-held phone shares. Apply after the durable device and B02 owner read candidates.

CREATE TABLE scc."PersonalLocationShare" (
 id uuid PRIMARY KEY,
 "vehicleId" uuid NOT NULL,
 "periodId" uuid NOT NULL,
 "garageId" uuid NOT NULL,
 "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 "deviceId" uuid NOT NULL REFERENCES scc."DurableAndroidDevice"(id) ON DELETE RESTRICT,
 "startedAt" timestamptz NOT NULL,
 "endsAt" timestamptz NOT NULL,
 "stoppedAt" timestamptz,
 FOREIGN KEY ("periodId","vehicleId","garageId") REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId") ON DELETE RESTRICT,
 CHECK ("endsAt">"startedAt" AND "endsAt"<="startedAt"+interval '8 hours'),
 CHECK ("stoppedAt" IS NULL OR "stoppedAt">="startedAt")
);
CREATE UNIQUE INDEX personal_location_one_open_vehicle ON scc."PersonalLocationShare"("vehicleId") WHERE "stoppedAt" IS NULL;
CREATE UNIQUE INDEX personal_location_one_open_device ON scc."PersonalLocationShare"("deviceId") WHERE "stoppedAt" IS NULL;
CREATE TABLE scc."PersonalLocationPoint" (
 "shareId" uuid NOT NULL REFERENCES scc."PersonalLocationShare"(id) ON DELETE RESTRICT,
 "eventId" uuid NOT NULL,
 "occurredAt" timestamptz NOT NULL,
 "receivedAt" timestamptz NOT NULL,
 "expiresAt" timestamptz NOT NULL,
 latitude numeric(9,6) NOT NULL CHECK (latitude BETWEEN -90 AND 90),
 longitude numeric(9,6) NOT NULL CHECK (longitude BETWEEN -180 AND 180),
 "accuracyMeters" numeric(10,2) NOT NULL CHECK ("accuracyMeters" BETWEEN 0 AND 10000),
 PRIMARY KEY ("shareId","eventId"),
 CHECK ("occurredAt"<="receivedAt" AND "expiresAt">"receivedAt")
);
CREATE INDEX personal_location_latest_idx ON scc."PersonalLocationPoint"("shareId","occurredAt" DESC,"receivedAt" DESC);
CREATE INDEX personal_location_expiry_idx ON scc."PersonalLocationPoint"("expiresAt");
ALTER TABLE scc."PersonalLocationShare" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."PersonalLocationPoint" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE scc."PersonalLocationShare",scc."PersonalLocationPoint" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.b09_personal_phone_location(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_garage uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz(3); d scc."DurableAndroidDevice"%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); expiry timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest') OR p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_garage IS NULL
 OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 -- Write/Stop order is serialized on the same handset. Registry revocation takes this row lock too.
 SELECT * INTO d FROM scc."DurableAndroidDevice" WHERE id=p_device AND "credentialDigest"=p_digest FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF d."revokedAt" IS NOT NULL OR t<d."enrolledAt" OR t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 t:=clock_timestamp();
 IF t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO s FROM scc."PersonalLocationShare" WHERE id=p_share;
 IF FOUND AND (s."deviceId"<>p_device OR s."vehicleId"<>p_vehicle OR s."periodId"<>p_period OR s."garageId"<>p_garage OR s."userId"<>d."userId") THEN
   RETURN '{"status":"denied"}';
 END IF;
 IF p_action='stop' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   IF s.id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=s.id AND "stoppedAt" IS NULL;
   RETURN '{"status":"ready","sharingState":"stopped"}';
 END IF;
 -- Personal ownership is derived from the canonical current period; guest sharing is not inferred.
 PERFORM 1 FROM scc."VehicleOwnershipPeriod" o
 JOIN scc."Vehicle" v ON v.id=o."vehicleId" AND v."garageId"=o."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=o."garageId" AND g.kind='PERSONAL'
 JOIN scc."GarageMembership" m ON m."garageId"=g.id AND m."userId"=d."userId" AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."AppUser" u ON u.id=m."userId" AND u.status='ACTIVE'
 WHERE o.id=p_period AND o."vehicleId"=p_vehicle AND o."garageId"=p_garage AND o."endedAt" IS NULL AND o."startedAt"<=t
 FOR SHARE OF o,v,g,m,u;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='start' THEN
   IF p_payload<> '{"consent":true,"permission":true}'::jsonb THEN RETURN '{"status":"denied"}'; END IF;
   IF s.id IS NOT NULL THEN
      IF s."stoppedAt" IS NOT NULL OR s."endsAt"<=t THEN RETURN '{"status":"denied"}'; END IF;
      expiry:=s."endsAt";
   ELSE
      UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE "stoppedAt" IS NULL AND "endsAt"<=t
       AND ("vehicleId"=p_vehicle OR "deviceId"=p_device);
      expiry:=least(d."expiresAt",t+interval '8 hours');
      INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt")
      VALUES(p_share,p_vehicle,p_period,p_garage,d."userId",p_device,t,expiry) ON CONFLICT DO NOTHING;
      IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
   END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing','endsAt',to_char(expiry AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF s.id IS NULL OR s."stoppedAt" IS NOT NULL OR t>=s."endsAt" THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='permit' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing',
     'endsAt',to_char(least(s."endsAt",d."expiresAt") AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
     'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_payload))<>5
 OR NOT p_payload ?& ARRAY['eventId','occurredAt','latitude','longitude','accuracyMeters']
 OR jsonb_typeof(p_payload->'eventId') IS DISTINCT FROM 'string' OR (p_payload->>'eventId') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
 OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
 OR jsonb_typeof(p_payload->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(p_payload->'longitude') IS DISTINCT FROM 'number'
 OR jsonb_typeof(p_payload->'accuracyMeters') IS DISTINCT FROM 'number'
 THEN RETURN '{"status":"invalid"}'; END IF;
 evt:=(p_payload->>'eventId')::uuid; occurred:=(p_payload->>'occurredAt')::timestamptz;
 IF occurred<s."startedAt" OR occurred>t OR t-occurred>interval '10 minutes' THEN RETURN '{"status":"denied"}'; END IF;
 IF (p_payload->>'latitude')::numeric NOT BETWEEN -90 AND 90 OR (p_payload->>'longitude')::numeric NOT BETWEEN -180 AND 180 OR (p_payload->>'accuracyMeters')::numeric NOT BETWEEN 0 AND 10000 THEN
   RETURN '{"status":"invalid"}'; END IF;
 lat:=(p_payload->>'latitude')::numeric; lng:=(p_payload->>'longitude')::numeric; acc:=(p_payload->>'accuracyMeters')::numeric;
 SELECT * INTO old FROM scc."PersonalLocationPoint" WHERE "shareId"=s.id AND "eventId"=evt;
 IF FOUND THEN
   IF (old."occurredAt",old.latitude,old.longitude,old."accuracyMeters") IS DISTINCT FROM (occurred,lat,lng,acc) THEN RETURN '{"status":"conflict"}'; END IF;
   RETURN jsonb_build_object('status','ready','replayed',true);
 END IF;
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '240 seconds' AND occurred+interval '240 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;

CREATE FUNCTION scc.b09_owner_location_with_personal(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 base jsonb; sr scc."PersonalLocationShare"%ROWTYPE; pt jsonb; t timestamptz:=clock_timestamp();
BEGIN
 base:=scc.b02_owner_vehicle_location(p_subject,p_session,p_vehicle,p_period,p_garage);
 IF base->>'status' IS DISTINCT FROM 'ready' OR base#>>'{scope,kind}' IS DISTINCT FROM 'PERSONAL' THEN RETURN base; END IF;
 SELECT x.* INTO sr FROM scc."PersonalLocationShare" x
 JOIN scc."DurableAndroidDevice" d ON d.id=x."deviceId" AND d."userId"=x."userId" AND d."revokedAt" IS NULL AND t<d."expiresAt"
 JOIN scc."GarageMembership" m ON m."garageId"=x."garageId" AND m."userId"=x."userId" AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."AppUser" u ON u.id=x."userId" AND u.status='ACTIVE'
 WHERE x."vehicleId"=p_vehicle AND x."periodId"=p_period AND x."garageId"=p_garage AND x."stoppedAt" IS NULL AND x."startedAt"<=t AND t<x."endsAt";
 IF NOT FOUND THEN
   IF EXISTS (SELECT 1 FROM scc."PersonalLocationShare" x WHERE x."vehicleId"=p_vehicle AND x."periodId"=p_period AND x."garageId"=p_garage) THEN
      RETURN jsonb_set(base,'{sharingState}','"stopped"'); END IF;
   RETURN base;
 END IF;
 SELECT jsonb_build_object(
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters") INTO pt
 FROM scc."PersonalLocationPoint" p WHERE p."shareId"=sr.id AND p."expiresAt">t AND p."receivedAt"<=t
 ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" LIMIT 1;
 RETURN base || jsonb_build_object('sharingState','sharing','latest',pt,
   'startedAt',to_char(sr."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'endsAt',to_char(sr."endsAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
END $fn$;
ALTER TABLE scc."PersonalLocationShare" OWNER TO scc_migration_login;
ALTER TABLE scc."PersonalLocationPoint" OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_personal_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_owner_location_with_personal(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_personal_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb),scc.b09_owner_location_with_personal(uuid,uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- The trusted runtime binding and privileges are separate release work.

-- Routine for a separately authorized scheduler. Grants and scheduling are not part of M44.
CREATE FUNCTION scc.b09_expire_personal_location_points()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $retention$
DECLARE affected integer;
BEGIN
 WITH due AS (
   SELECT "shareId","eventId" FROM scc."PersonalLocationPoint"
   WHERE "expiresAt" <= statement_timestamp()
   ORDER BY "expiresAt","shareId","eventId" LIMIT 1000 FOR UPDATE SKIP LOCKED
 )
 DELETE FROM scc."PersonalLocationPoint" p USING due
 WHERE p."shareId"=due."shareId" AND p."eventId"=due."eventId";
 GET DIAGNOSTICS affected=ROW_COUNT;
 RETURN affected;
END $retention$;
REVOKE ALL ON FUNCTION scc.b09_expire_personal_location_points()
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
REVOKE ALL ON scc."DurableAndroidDevice",scc."DurableAndroidEnrollmentChallenge"
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Explicitly remove cloud default EXECUTE entries, not just the PUBLIC default.
REVOKE ALL ON FUNCTION
 scc.b09_vehicle_drive_admission(uuid,uuid,uuid),
 scc.b09_durable_gps_admission(uuid,uuid,uuid,uuid,uuid),
 scc.b09_durable_android_issue(uuid,uuid,uuid,uuid,uuid,uuid,text),
 scc.b09_durable_android_claim(uuid,text,uuid,text),
 scc.b09_durable_android_can_use(uuid,text,uuid,uuid,uuid,uuid,uuid),
 scc.b09_durable_android_credential(uuid,text,text,text),
 scc.b09_durable_android_issue_scope(uuid,uuid,uuid,text,uuid,uuid,uuid,uuid,text),
 scc.b09_durable_android_claim_route(uuid,text,uuid,text),
 scc.b09_durable_android_enrollment_status(uuid,uuid,uuid),
 scc.b09_durable_android_credential_route(uuid,text,text,text),
 scc.b09_durable_android_revoke(uuid,uuid,uuid),
 scc.b09_durable_android_list(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
