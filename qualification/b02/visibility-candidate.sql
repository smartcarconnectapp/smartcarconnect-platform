-- B02 candidate only. Apply to disposable PostgreSQL for qualification; no hosted slot assigned.
BEGIN;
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
COMMIT;
