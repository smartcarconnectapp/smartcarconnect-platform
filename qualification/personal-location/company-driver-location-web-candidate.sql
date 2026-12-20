-- Qualification only. Apply after company-phone-location-candidate.sql in an isolated database.
-- Do not expose the assignment roster or grant hosted access.
BEGIN;
CREATE FUNCTION scc.b09_company_driver_location_for_vehicle(
 p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_organization uuid
) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $s$
 WITH exact AS MATERIALIZED (
  SELECT a.id,f."garageId" AS garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetDriverAssignment" a ON a."userId"=u.id
  JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=u.id
  JOIN scc."FleetOrganization" f ON f."garageId"=a."garageId" AND f.id=p_organization AND f.status='ACTIVE'
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
   AND scc_auth_private.is_live_session(p_subject,p_session)
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   AND a."vehicleId"=p_vehicle AND a."periodId"=p_period AND a."garageId"=f."garageId"
   AND a."ownedPeriodGarageId"=f."garageId" AND a."fleetUseId" IS NULL
   AND a."revokedAt" IS NULL AND a."startsAt"<=statement_timestamp()
   AND (a."endsAt" IS NULL OR a."endsAt">statement_timestamp())
 )
 SELECT CASE WHEN (SELECT count(*) FROM exact)=1 THEN
  scc.b09_company_driver_location_status(p_subject,p_session,p_vehicle,p_period,(SELECT garage_id FROM exact),(SELECT id FROM exact))
 ELSE '{"status":"denied"}'::jsonb END;
$s$;
ALTER FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
