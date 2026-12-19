-- B09 follow-up: private drive admission, separated from the account role.
-- Engineering candidate only. Not a migration, not a route, and not a GPS authorization.
-- A trusted server layer must resolve p_user from a verified live session or native
-- credential before consumption. Do not make this helper callable by clients.
-- Personal guest access is intentionally not inferred from a family viewer/editor
-- share. A separate time-bounded invitation and the reporter's GPS consent are
-- mandatory before the guest path is connected.
-- Preserve the A17 ownership period and shared-use grant. A single physical vehicle
-- may be eligible in both contexts, but each session must choose only one.
BEGIN;
CREATE FUNCTION scc.b09_vehicle_drive_admission(p_user uuid,p_vehicle uuid,p_scope uuid)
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
COMMIT;
