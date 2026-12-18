-- B05 candidate only. Apply to disposable PostgreSQL for qualification; no hosted slot assigned.
BEGIN;
CREATE FUNCTION scc.b05_vehicle_cost(p_subject uuid,p_session uuid,p_assignment uuid,p_from timestamptz,p_to timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz := clock_timestamp();
 a scc."FleetDriverAssignment"%ROWTYPE;
 u uuid;
 canonical record; cash jsonb; expense_kinds jsonb; odometer_m bigint; historical jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT x.* INTO a FROM scc."FleetDriverAssignment" x
 JOIN scc."FleetMembership" m ON m."garageId"=x."garageId" AND m."userId"=u
   AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."FleetOrganization" org ON org."garageId"=x."garageId" AND org.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=x."periodId" AND op."vehicleId"=x."vehicleId"
   AND (x."fleetUseId" IS NOT NULL OR op."garageId"=x."ownedPeriodGarageId") AND op."startedAt"<=t AND op."endedAt" IS NULL
 JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."FleetMembership" dm ON dm.id=x."membershipId" AND dm."garageId"=x."garageId"
   AND dm."userId"=x."userId" AND dm.role='DRIVER' AND dm.status='ACTIVE' AND dm."revokedAt" IS NULL
 JOIN scc."AppUser" d ON d.id=x."userId" AND d.status='ACTIVE'
 WHERE x.id=p_assignment AND x."revokedAt" IS NULL AND x."startsAt"<=t
  AND (x."endsAt" IS NULL OR t<x."endsAt")
  AND (x."fleetUseId" IS NULL OR EXISTS (
    SELECT FROM scc."FleetVehicleUse" f WHERE f.id=x."fleetUseId" AND f."garageId"=x."garageId"
      AND f."vehicleId"=x."vehicleId" AND f."periodId"=x."periodId" AND f."revokedAt" IS NULL
      AND f."startsAt"<=t AND (f."endsAt" IS NULL OR t<f."endsAt") AND scc.a17_use_current(f.id,x."garageId",x."vehicleId",x."periodId")));
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_from IS NULL OR p_to IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_to) OR p_to<=p_from
 OR p_to-p_from>interval '24 hours' OR p_to>t THEN RETURN '{"status":"invalid"}'; END IF;
 -- A mixed-use assignment grants telemetry, not automatic access to private cash/odometer facts.
 IF a."fleetUseId" IS NOT NULL OR a."ownedPeriodGarageId"<>a."garageId"
 THEN RETURN '{"status":"mixed_use_not_supported"}'; END IF;
 SELECT s.* INTO canonical FROM scc.a17_record_scope(u,a."vehicleId") s
 WHERE s.garage_id=a."garageId" AND s.period_id=a."periodId" AND s.fleet_role='FLEET_OWNER';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_from<canonical.started_at THEN RETURN '{"status":"outside_period"}'; END IF;
 -- Select exact canonical Expense facts once; related fuel/service facts never add a second amount.
 WITH facts AS MATERIALIZED (
  SELECT e.currency,e.amount,e.kind
  FROM scc."Expense" e
  JOIN scc."VehicleOwnershipPeriod" op ON op.id=e."periodId" AND op."vehicleId"=e."vehicleId" AND op."garageId"=a."garageId"
  WHERE e."periodId"=a."periodId" AND e."vehicleId"=a."vehicleId" AND e.status='ACTIVE'
    AND e."occurredAt">=p_from AND e."occurredAt"<p_to
 ), by_currency AS (
  SELECT currency,sum(amount)*100 AS minor,count(*) AS n FROM facts GROUP BY currency
 ), by_kind AS (
  SELECT currency,kind,sum(amount)*100 AS minor,count(*) AS n FROM facts GROUP BY currency,kind
 )
 SELECT (SELECT coalesce(jsonb_agg(jsonb_build_object('currency',currency,'minorUnits',minor,'entryCount',n) ORDER BY currency),'[]'::jsonb) FROM by_currency),
   (SELECT coalesce(jsonb_agg(jsonb_build_object('currency',currency,'kind',kind,'minorUnits',minor,'entryCount',n) ORDER BY currency,kind),'[]'::jsonb) FROM by_kind)
 INTO cash, expense_kinds;
 -- Corrections resolve to the latest terminal source fact, never to a superseded verified row.
 WITH actual AS MATERIALIZED (
  SELECT o."occurredAt" AS at,o."valueKm" AS km,o."verificationStatus" AS verified,o."resetReason" AS reset_reason
  FROM scc."OdometerRecord" o WHERE o."vehicleId"=a."vehicleId" AND o."periodId"=a."periodId"
    AND o."occurredAt" BETWEEN p_from AND p_to AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT FROM scc."OdometerRecord" correction WHERE correction."correctionOfId"=o.id
      AND correction."vehicleId"=a."vehicleId" AND correction."periodId"=a."periodId")
 ), per_instant AS (
  SELECT at,min(km) AS km,bool_and(verified='VERIFIED') AND min(km)=max(km) AS reliable,
    bool_or(reset_reason IS NOT NULL) AS reset_flag
  FROM actual GROUP BY at
 ), monotonic AS (
  SELECT *, lag(km) OVER (ORDER BY at) AS previous FROM per_instant
 )
 SELECT CASE WHEN min(at)=p_from AND max(at)=p_to AND bool_and(reliable AND NOT reset_flag)
  AND bool_and(previous IS NULL OR km>=previous) THEN (max(km)-min(km))::bigint*1000 END INTO odometer_m FROM monotonic;
 historical:=scc.b03_android_history(p_subject,p_session,p_assignment,p_from,p_to);
 RETURN jsonb_build_object('status','ready','scope',jsonb_build_object('garageId',a."garageId",'vehicleId',a."vehicleId",
   'periodId',a."periodId",'fromMs',(extract(epoch FROM p_from)*1000)::bigint,'toMs',(extract(epoch FROM p_to)*1000)::bigint),
   'cash',cash,'expenseKinds',expense_kinds,'verifiedMeters',odometer_m,
   'points',CASE WHEN historical->>'status'='ready' THEN historical->'points' ELSE '[]'::jsonb END);
END $body$;
ALTER FUNCTION scc.b05_vehicle_cost(uuid,uuid,uuid,timestamptz,timestamptz) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b05_vehicle_cost(uuid,uuid,uuid,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b05_vehicle_cost(uuid,uuid,uuid,timestamptz,timestamptz) TO scc_app_login;
COMMIT;