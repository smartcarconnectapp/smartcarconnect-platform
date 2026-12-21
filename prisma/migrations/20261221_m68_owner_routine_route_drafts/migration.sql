-- M68: store reviewed routine drafts only. Never updates active monitoring or GPS.
CREATE TABLE scc.owner_routine_route_draft (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL,
 period_id uuid NOT NULL,
 name text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
 alignment jsonb NOT NULL CHECK (jsonb_typeof(alignment)='array' AND jsonb_array_length(alignment) BETWEEN 2 AND 384),
 source_started_at timestamptz NOT NULL,
 source_ended_at timestamptz NOT NULL CHECK (source_ended_at > source_started_at),
 estimated_gap_count integer NOT NULL CHECK (estimated_gap_count BETWEEN 0 AND 12),
 created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 FOREIGN KEY(period_id,vehicle_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId") ON DELETE RESTRICT
);
CREATE UNIQUE INDEX owner_routine_route_draft_name
 ON scc.owner_routine_route_draft(vehicle_id,period_id,lower(name));
CREATE INDEX owner_routine_route_draft_recent
 ON scc.owner_routine_route_draft(vehicle_id,period_id,created_at DESC,id DESC);
ALTER TABLE scc.owner_routine_route_draft ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.owner_routine_route_draft FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.owner_routine_route_drafts(
 p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text,p_input jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $f$
DECLARE
 authorized jsonb; wanted jsonb; v_name text; r scc.owner_routine_route_draft%ROWTYPE;
 v_start timestamptz; v_end timestamptz; v_gaps integer; v_source jsonb;
 raw jsonb; y numeric; x numeric; last_y numeric; last_x numeric;
BEGIN
 IF p_input IS NULL OR jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR
    NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 THEN RETURN '{"status":"denied"}'; END IF;
 authorized:=scc.owner_position_history(p_subject,p_session,p_vehicle,p_period,p_scope,p_kind);
 IF authorized->>'status' IS DISTINCT FROM 'ready' OR
    authorized#>>'{scope,kind}' IS DISTINCT FROM p_kind OR
    authorized#>>'{scope,vehicleId}' IS DISTINCT FROM p_vehicle::text OR
    authorized#>>'{scope,periodId}' IS DISTINCT FROM p_period::text OR
    authorized#>>'{scope,scopeId}' IS DISTINCT FROM p_scope::text
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_input='{"action":"list"}'::jsonb THEN
  RETURN jsonb_build_object('status','ready','scope',authorized->'scope','drafts',(
   SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',d.id,'name',d.name,'alignment',d.alignment,'createdAt',d.created_at,'estimatedGapCount',d.estimated_gap_count
   ) ORDER BY d.created_at DESC,d.id DESC),'[]'::jsonb)
   FROM (SELECT q.* FROM scc.owner_routine_route_draft q WHERE q.vehicle_id=p_vehicle AND q.period_id=p_period
    ORDER BY q.created_at DESC,q.id DESC LIMIT 20) d
  ));
 END IF;
 IF p_input->>'action' IS DISTINCT FROM 'save' OR EXISTS(
     SELECT 1 FROM jsonb_object_keys(p_input) k
     WHERE k NOT IN ('action','name','alignment','sourceStartedAt','sourceEndedAt','sourceRound','estimatedGapCount')
    ) OR jsonb_typeof(p_input->'name') IS DISTINCT FROM 'string' OR
    jsonb_typeof(p_input->'alignment') IS DISTINCT FROM 'array' OR
    coalesce(p_input->>'estimatedGapCount','') !~ '^(0|[1-9]|1[0-2])$' OR
    coalesce(p_input->>'sourceRound','') !~ '^[1-9][0-9]{0,3}$'
 THEN RETURN '{"status":"invalid"}'; END IF;
 v_name:=btrim(p_input->>'name');
 wanted:=p_input->'alignment';
 IF char_length(v_name) NOT BETWEEN 1 AND 80 OR v_name ~ '[[:cntrl:]]' OR
   jsonb_array_length(wanted) NOT BETWEEN 2 AND 384
 THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT z INTO v_source FROM jsonb_array_elements(coalesce(authorized->'rounds','[]'::jsonb)) z
 WHERE z->>'number'=p_input->>'sourceRound' AND z->>'startedAt'=p_input->>'sourceStartedAt'
  AND z->>'endedAt'=p_input->>'sourceEndedAt' AND z->>'state'='stopped' AND z->>'partial'='false';
 IF v_source IS NULL THEN RETURN '{"status":"conflict"}'; END IF;
 v_start:=(v_source->>'startedAt')::timestamptz;v_end:=(v_source->>'endedAt')::timestamptz;
 v_gaps:=(p_input->>'estimatedGapCount')::int;
 FOR raw IN SELECT value FROM jsonb_array_elements(wanted) LOOP
  IF jsonb_typeof(raw) IS DISTINCT FROM 'array' THEN RETURN '{"status":"invalid"}'; END IF;
  IF jsonb_array_length(raw)<>2 OR jsonb_typeof(raw->0) IS DISTINCT FROM 'number' OR jsonb_typeof(raw->1) IS DISTINCT FROM 'number'
  THEN RETURN '{"status":"invalid"}'; END IF;
  y:=(raw->>0)::numeric;x:=(raw->>1)::numeric;
  IF abs(y)>80 OR abs(x)>180 OR (last_y IS NOT NULL AND (abs(y-last_y)>.1 OR least(abs(x-last_x),360-abs(x-last_x))>.1))
  THEN RETURN '{"status":"invalid"}'; END IF;
  last_y:=y;last_x:=x;
 END LOOP;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count)
 VALUES(p_vehicle,p_period,v_name,wanted,v_start,v_end,v_gaps)
 ON CONFLICT DO NOTHING RETURNING * INTO r;
 IF r.id IS NULL THEN RETURN '{"status":"name_exists"}'; END IF;
 RETURN jsonb_build_object('status','ready','scope',authorized->'scope','savedDraft',
   jsonb_build_object('id',r.id,'name',r.name,'alignment',r.alignment,'createdAt',r.created_at,'estimatedGapCount',r.estimated_gap_count));
END
$f$;
REVOKE ALL ON FUNCTION scc.owner_routine_route_drafts(uuid,uuid,uuid,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.owner_routine_route_drafts(uuid,uuid,uuid,uuid,uuid,text,jsonb) TO scc_app_login;
