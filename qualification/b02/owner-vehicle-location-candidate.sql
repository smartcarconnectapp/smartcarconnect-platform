-- Candidate: owner location keyed by the canonical vehicle/current ownership period.
BEGIN;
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
COMMIT;
