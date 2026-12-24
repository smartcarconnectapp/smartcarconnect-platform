BEGIN;
SET LOCAL lock_timeout='5s';
-- A copy stays a per-vehicle M95 draft. Its provenance is private metadata only,
-- not a live dependency on the source or a new route library.
ALTER TABLE scc.gps_routine_verified_route ADD COLUMN copied_from_draft_id uuid;
CREATE FUNCTION scc.gps_routine_company_copy_v1(
 p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_input jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $copy$
DECLARE owner_id uuid; company_garage uuid; scope_json jsonb; act text; needle text; cursor_id uuid;
 src scc.owner_routine_route_draft%ROWTYPE; new_route scc.owner_routine_route_draft%ROWTYPE;
 source_id uuid; name_value text; checksum text; result jsonb; more boolean; next_id uuid;
BEGIN
 IF p_kind IS DISTINCT FROM 'COMPANY' OR jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR
  NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 -- Only exact owner of a current, company-owned target vehicle; fleet-use loans
 -- and a user owning other companies do not broaden this company scope.
 SELECT u.id,g.id INTO owner_id,company_garage
 FROM scc."AppUser" u JOIN scc."FleetMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."FleetOrganization" f ON f."garageId"=m."garageId" AND f.id=p_scope AND f.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=f."garageId" AND g.kind='ORGANIZATION'
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
 FOR SHARE OF u,m,f,g,v,o;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 scope_json:=jsonb_build_object('kind','COMPANY','vehicleId',p_vehicle,'periodId',p_period,'scopeId',p_scope);
 act:=p_input->>'action';
 IF act='company-list' THEN
  IF (SELECT count(*) FROM jsonb_object_keys(p_input))<>3 OR NOT p_input ?& ARRAY['action','search','after'] OR
   jsonb_typeof(p_input->'search') IS DISTINCT FROM 'string' OR length(p_input->>'search')>100 OR
   (p_input->'after'<>'null'::jsonb AND coalesce(p_input->>'after','') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$') THEN RETURN '{"status":"invalid"}';END IF;
  needle:=lower(btrim(p_input->>'search'));cursor_id:=(p_input->>'after')::uuid;
  WITH page AS MATERIALIZED (
   SELECT d.id,d.name,left(coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถบริษัท'),100) AS label
   FROM scc.owner_routine_route_draft d JOIN scc.gps_routine_verified_route q ON q.draft_id=d.id
   JOIN scc."Vehicle" v ON v.id=d.vehicle_id AND v.id<>p_vehicle AND v."garageId"=company_garage AND v.status='ACTIVE'
   JOIN scc."VehicleOwnershipPeriod" o ON o.id=d.period_id AND o."vehicleId"=v.id AND o."garageId"=company_garage AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
   WHERE (cursor_id IS NULL OR d.id>cursor_id) AND (needle='' OR strpos(lower(concat_ws(' ',d.name,v.nickname,v."enteredMake",v."enteredModel")),needle)>0)
   ORDER BY d.id LIMIT 51
  ), visible AS (SELECT * FROM page ORDER BY id LIMIT 50)
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'name',v.name,'vehicleLabel',v.label) ORDER BY v.id),'[]'),
    (SELECT count(*)>50 FROM page),(SELECT id FROM visible ORDER BY id DESC LIMIT 1)
  INTO result,more,next_id FROM visible v;
  RETURN jsonb_build_object('status','ready','scope',scope_json,'routes',result,'hasMore',more,'nextAfter',CASE WHEN more THEN next_id ELSE NULL END);
 END IF;
 IF act NOT IN ('company-preview','company-copy') OR act IS NULL OR
  coalesce(p_input->>'sourceRouteId','') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' THEN RETURN '{"status":"invalid"}';END IF;
 source_id:=(p_input->>'sourceRouteId')::uuid;
 IF act='company-preview' AND (SELECT count(*) FROM jsonb_object_keys(p_input))<>2 THEN RETURN '{"status":"invalid"}';END IF;
 IF act='company-copy' THEN
  IF (SELECT count(*) FROM jsonb_object_keys(p_input))<>4 OR jsonb_typeof(p_input->'name') IS DISTINCT FROM 'string' OR
   coalesce(p_input->>'shapeChecksum','') !~ '^[a-f0-9]{64}$' THEN RETURN '{"status":"invalid"}';END IF;
  name_value:=btrim(p_input->>'name');
  IF length(name_value) NOT BETWEEN 1 AND 80 OR name_value~'[[:cntrl:]]' THEN RETURN '{"status":"invalid"}';END IF;
  -- Same target lock as the M95 save, including its 20-route cap.
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-gps-routine:'||p_period::text,0));
  IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) OR
   NOT coalesce(scc.stationary_owner_scope(owner_id,p_vehicle,p_period,p_scope,'COMPANY'),false) THEN RETURN '{"status":"denied"}';END IF;
 END IF;
 SELECT d.* INTO src
 FROM scc.owner_routine_route_draft d JOIN scc.gps_routine_verified_route q ON q.draft_id=d.id
 JOIN scc."Vehicle" v ON v.id=d.vehicle_id AND v.id<>p_vehicle AND v."garageId"=company_garage AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=d.period_id AND o."vehicleId"=v.id AND o."garageId"=company_garage AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
 WHERE d.id=source_id FOR SHARE OF d,q,v,o;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 checksum:=encode(sha256(convert_to(src.alignment::text,'UTF8')),'hex');
 IF act='company-preview' THEN
  RETURN jsonb_build_object('status','ready','scope',scope_json,'sourceRouteId',src.id,'name',src.name,'alignment',src.alignment,'shapeChecksum',checksum);
 END IF;
 IF checksum IS DISTINCT FROM p_input->>'shapeChecksum' THEN RETURN '{"status":"conflict"}';END IF;
 IF (SELECT count(*) FROM scc.gps_routine_verified_route q JOIN scc.owner_routine_route_draft d ON d.id=q.draft_id WHERE d.vehicle_id=p_vehicle AND d.period_id=p_period)>=20 THEN RETURN '{"status":"route_limit"}';END IF;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count)
 VALUES(p_vehicle,p_period,name_value,src.alignment,src.source_started_at,src.source_ended_at,0)
 ON CONFLICT DO NOTHING RETURNING * INTO new_route;
 IF new_route.id IS NULL THEN RETURN '{"status":"name_exists"}';END IF;
 INSERT INTO scc.gps_routine_verified_route(draft_id,verified_at,copied_from_draft_id) VALUES(new_route.id,clock_timestamp(),src.id);
 -- Explicitly no update to source/target policy, raw points, or any active share.
 RETURN jsonb_build_object('status','ready','scope',scope_json,'savedRoute',jsonb_build_object('id',new_route.id,'name',new_route.name,'alignment',new_route.alignment));
END $copy$;
ALTER FUNCTION scc.gps_routine_company_copy_v1(uuid,uuid,uuid,uuid,uuid,text,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.gps_routine_company_copy_v1(uuid,uuid,uuid,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;