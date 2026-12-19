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
