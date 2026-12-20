-- Isolated qualification candidate; no grants, route mounting, or live application.
-- Dependency: M44 + company-phone-location-candidate.sql
BEGIN;
CREATE FUNCTION scc.b09_company_owner_location(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_company uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $map$
 WITH seconds AS MATERIALIZED (SELECT statement_timestamp() AS t),
 authorized AS MATERIALIZED (
  SELECT g.id garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  JOIN scc."FleetOrganization" f ON f.id=p_company AND f."garageId"=m."garageId" AND f.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=f."garageId" AND g.kind='ORGANIZATION'
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
   AND o."endedAt" IS NULL AND o."startedAt"<=(SELECT t FROM seconds)
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
    AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 ), live AS MATERIALIZED (
  SELECT s.id,s."startedAt",least(s."endsAt",d."expiresAt",a."endsAt") AS live_end
  FROM authorized z CROSS JOIN seconds t
  JOIN scc."PersonalLocationShare" s ON s."vehicleId"=p_vehicle AND s."periodId"=p_period
  JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
   AND d."revokedAt" IS NULL AND d."enrolledAt"<=t.t AND t.t<d."expiresAt"
  LEFT JOIN scc."FleetDriverAssignment" a ON a.id=s."companyDriverAssignmentId" AND a."userId"=s."userId"
   AND a."vehicleId"=s."vehicleId" AND a."periodId"=s."periodId" AND a."garageId"=s."garageId"
   AND a."ownedPeriodGarageId"=s."garageId" AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
   AND a."startsAt"<=t.t AND (a."endsAt" IS NULL OR t.t<a."endsAt")
  LEFT JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId"
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=s."startedAt"
  LEFT JOIN scc."FleetMembership" om ON om.id=s."companyOwnerMembershipId" AND om."garageId"=s."garageId" AND om."userId"=s."userId"
   AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL AND om."joinedAt"<=s."startedAt"
  JOIN scc."AppUser" u ON u.id=s."userId" AND u.status='ACTIVE'
  WHERE num_nonnulls(m.id,om.id)=1 AND s."garageId"=z.garage_id AND s."startedAt"<=t.t AND t.t<s."endsAt" AND s."stoppedAt" IS NULL
  LIMIT 2
 ), exact_live AS (SELECT * FROM live WHERE (SELECT count(*) FROM live)=1)
 SELECT CASE WHEN (SELECT count(*) FROM authorized)<>1 THEN '{"status":"denied"}'::jsonb
 ELSE jsonb_build_object('status','ready','view','owner','scope',jsonb_build_object(
  'kind','COMPANY','scopeId',p_company,'vehicleId',p_vehicle,'periodId',p_period),
  'sharingState',CASE (SELECT count(*) FROM live) WHEN 0 THEN 'stopped' WHEN 1 THEN 'sharing' ELSE 'unknown' END,
  'latest',(SELECT jsonb_build_object(
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters")
  FROM exact_live s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id
  CROSS JOIN seconds t WHERE p."expiresAt">t.t AND p."receivedAt"<=t.t
    AND p."occurredAt">=s."startedAt" AND p."occurredAt"<s.live_end
    AND p."occurredAt"<=p."receivedAt"
  ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" LIMIT 1))
 || coalesce((SELECT jsonb_build_object('startedAt',to_char(l."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
  'endsAt',to_char(l.live_end AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) FROM exact_live l),'{}'::jsonb)
 END;
$map$;
ALTER FUNCTION scc.b09_company_owner_location(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_owner_location(uuid,uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;