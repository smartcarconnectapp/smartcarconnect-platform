-- B03 candidate only. Apply to disposable PostgreSQL for qualification; no hosted slot assigned.
BEGIN;
CREATE FUNCTION scc.b03_android_history(p_subject uuid,p_session uuid,p_assignment uuid,p_from timestamptz,p_to timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz := clock_timestamp();
 a scc."FleetDriverAssignment"%ROWTYPE;
 u uuid;
 n bigint; earliest_expiry timestamptz; points jsonb;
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
 IF p_from IS NULL OR p_to IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_to)
 OR p_to<=p_from OR p_to-p_from>interval '24 hours' OR p_to>t+interval '2 minutes'
 THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT count(*),min(z."expiresAt"),coalesce(jsonb_agg(
   jsonb_build_object('id',z.id,'sourceId',z."sourceId",'sessionId',z."mobileSessionId",
   'occurredAtMs',(extract(epoch FROM z."occurredAt")*1000)::bigint,'latitude',z.latitude,
   'longitude',z.longitude,'accuracyMeters',z."accuracyMeters")
   ORDER BY z."occurredAt", z.id),'[]'::jsonb)
 INTO n, earliest_expiry,points FROM (
   SELECT o.id,o."sourceId",o."mobileSessionId",o."occurredAt",o."expiresAt",
     o.latitude,o.longitude,o."accuracyMeters"
   FROM scc."TelemetryObservation" o
   JOIN scc."TelemetryBinding" b ON b.id=o."bindingId" AND b."sourceId"=o."sourceId" AND b."garageId"=a."garageId"
     AND b."vehicleId"=a."vehicleId" AND b."periodId"=a."periodId" AND b."revokedAt" IS NULL
     AND b."fleetUseId" IS NOT DISTINCT FROM a."fleetUseId" AND o."occurredAt">=b."startsAt"
     AND (b."endsAt" IS NULL OR o."occurredAt"<b."endsAt")
   JOIN scc."TelemetrySource" s ON s.id=b."sourceId" AND s."garageId"=a."garageId" AND s."revokedAt" IS NULL
   JOIN scc."MobileTrackingSession" ms ON ms.id=o."mobileSessionId" AND ms."bindingId"=b.id
     AND ms."garageId"=a."garageId" AND ms."driverAssignmentId"=a.id AND ms."userId"=a."userId"
     AND o."occurredAt">=ms."startsAt" AND o."occurredAt"<ms."endsAt"
     AND (ms."revokedAt" IS NULL OR o."occurredAt"<ms."revokedAt")
   JOIN scc."TrackingWorkWindow" w ON w.id=ms."windowId" AND w."revokedAt" IS NULL
     AND w."garageId"=a."garageId" AND w."driverAssignmentId"=a.id
     AND o."occurredAt">=w."startsAt" AND o."occurredAt"<w."endsAt"
   JOIN scc."TrackingPolicyRevision" pol ON pol.id=w."policyId" AND pol.id=o."policyId" AND pol."garageId"=a."garageId"
     AND pol."revokedAt" IS NULL AND o."occurredAt">=pol."effectiveFrom"
     AND (pol."effectiveUntil" IS NULL OR o."occurredAt"<pol."effectiveUntil")
   JOIN scc."Consent" c ON c.id=ms."consentId" AND c."userId"=a."userId" AND c."revokedAt" IS NULL
     AND c."grantedAt"<=o."occurredAt" AND c.purpose='PHASE2_LOCATION_WORK_TIME'
     AND c."policyVersion"='b01-candidate-v1:'||a."garageId"::text
   WHERE o."garageId"=a."garageId" AND o."vehicleId"=a."vehicleId" AND o."periodId"=a."periodId"
     AND o."sourceKind"='PERSONAL_PHONE' AND o."occurredAt">=p_from AND o."occurredAt"<p_to
     AND o."occurredAt"<=t AND o."receivedAt"<=t AND o."expiresAt">t
   ORDER BY o."occurredAt", o.id LIMIT 2001
 ) z;
 IF n>2000 THEN RETURN '{"status":"too_many"}'; END IF;
 RETURN jsonb_build_object('status','ready','points',points,'expiresAt',
   least(t+interval '60 seconds',earliest_expiry),'serverNow',t);
END $body$;
ALTER FUNCTION scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz) TO scc_app_login;
COMMIT;