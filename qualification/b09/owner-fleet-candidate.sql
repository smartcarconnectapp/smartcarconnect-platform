-- Local candidate only. Server enumerates vehicles for one expressly selected organization.
BEGIN;
CREATE FUNCTION scc.b07_owner_fleet_answer(p_subject uuid,p_session uuid,p_org uuid,p_after uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz:=clock_timestamp();
 g uuid;
 u uuid;
 c record;
 a uuid;
 active_count integer;
 snapshot jsonb;
 items jsonb:='[]'::jsonb;
 last_id uuid;
 n integer:=0;
 has_more boolean:=false;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT o."garageId" INTO g FROM scc."FleetOrganization" o JOIN scc."FleetMembership" m ON m."garageId"=o."garageId"
  AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  WHERE o.id=p_org AND o.status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 FOR c IN SELECT v.id,op.id period,
  coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),'')) AS label
  FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g
    AND op."startedAt"<=t AND op."endedAt" IS NULL
  WHERE v."garageId"=g AND v.status='ACTIVE' AND (p_after IS NULL OR v.id>p_after)
  ORDER BY v.id LIMIT 13
 LOOP
  IF n=12 THEN has_more:=true; EXIT; END IF;
  n:=n+1; last_id:=c.id;
  SELECT count(*)::int,(array_agg(q.id))[1] INTO active_count,a FROM (
   SELECT x.id FROM scc."FleetDriverAssignment" x
   JOIN scc."FleetMembership" m ON m.id=x."membershipId" AND m."garageId"=g AND m."userId"=x."userId"
     AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   JOIN scc."AppUser" d ON d.id=x."userId" AND d.status='ACTIVE'
   WHERE x."garageId"=g AND x."vehicleId"=c.id AND x."periodId"=c.period AND x."ownedPeriodGarageId"=g
    AND x."fleetUseId" IS NULL AND x."startsAt"<=t AND (x."endsAt" IS NULL OR t<x."endsAt") AND x."revokedAt" IS NULL LIMIT 2
  ) q;
  snapshot:=NULL;
  IF active_count=1 THEN snapshot:=scc.b07_owner_answer(p_subject,p_session,a); END IF;
  IF snapshot->>'status'='denied' THEN RETURN '{"status":"denied"}'; END IF;
  items:=items||jsonb_build_array(jsonb_build_object('vehicleId',c.id,'label',left(c.label,120),
   'assignmentState',CASE active_count WHEN 0 THEN 'none' WHEN 1 THEN 'one' ELSE 'ambiguous' END,'snapshot',snapshot));
 END LOOP;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) OR NOT EXISTS(
   SELECT FROM scc."FleetMembership" fm JOIN scc."FleetOrganization" o ON o."garageId"=fm."garageId" AND o.status='ACTIVE'
   WHERE fm."garageId"=g AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL
 ) THEN RETURN '{"status":"denied"}'; END IF;
 RETURN jsonb_build_object('status','ready','items',items,'next',CASE WHEN has_more THEN last_id END);
END $body$;
ALTER FUNCTION scc.b07_owner_fleet_answer(uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b07_owner_fleet_answer(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b07_owner_fleet_answer(uuid,uuid,uuid,uuid) TO scc_app_login;
COMMIT;