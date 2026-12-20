-- Qualification only. Apply after company-phone-location-candidate.sql in an isolated database.
-- Do not expose the assignment roster or grant hosted access.
BEGIN;
CREATE FUNCTION scc.b09_company_driver_location_for_vehicle(
 p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_organization uuid
) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $s$
 WITH owner_scope AS MATERIALIZED (
  SELECT u.id AS user_id,m.id AS membership_id,f."garageId" AS garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  JOIN scc."FleetOrganization" f ON f.id=p_organization AND f."garageId"=m."garageId" AND f.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=f."garageId" AND g.kind='ORGANIZATION'
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
   AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND scc_auth_private.is_live_session(p_subject,p_session)
 ), exact AS MATERIALIZED (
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
 SELECT CASE WHEN (SELECT count(*) FROM owner_scope)=1 THEN
  (SELECT jsonb_build_object('status','ready','view','driver','sharingState',CASE WHEN EXISTS(
   SELECT FROM scc."PersonalLocationShare" s JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
   JOIN scc."FleetMembership" m ON m.id=z.membership_id AND m."joinedAt"<=s."startedAt"
   WHERE s."companyOwnerMembershipId"=z.membership_id AND s."userId"=z.user_id AND s."garageId"=z.garage_id
   AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."stoppedAt" IS NULL
   AND d."revokedAt" IS NULL AND d."enrolledAt"<=statement_timestamp() AND d."expiresAt">statement_timestamp()
   AND s."startedAt"<=statement_timestamp() AND s."endsAt">statement_timestamp()
  ) THEN 'sharing' ELSE 'stopped' END) FROM owner_scope z)
 WHEN NOT EXISTS(SELECT FROM owner_scope) AND (SELECT count(*) FROM exact)=1 THEN
  scc.b09_company_driver_location_status(p_subject,p_session,p_vehicle,p_period,(SELECT garage_id FROM exact),(SELECT id FROM exact))
 ELSE '{"status":"denied"}'::jsonb END;
$s$;
ALTER FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
