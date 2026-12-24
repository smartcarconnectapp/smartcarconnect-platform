BEGIN;
-- Closed until separately authorized API activation; legacy ingestion functions unchanged.
-- Same transaction invokes existing permit RPC, retaining its device/vehicle/admission locks.
CREATE FUNCTION scc.gps_edge_batch_v1(
 p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE permit jsonb; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 t timestamptz; until_at timestamptz; item jsonb; normalized jsonb:='[]'; ids jsonb:='[]'; n int; added int:=0;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); previous timestamptz;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('personal','personal-guest','company','company-grant') OR
 p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_scope IS NULL OR
 p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_payload))<>1 OR jsonb_typeof(p_payload->'events') IS DISTINCT FROM 'array'
 THEN RETURN '{"status":"invalid"}'; END IF;
 n:=jsonb_array_length(p_payload->'events');
 IF n NOT BETWEEN 1 AND 16 THEN RETURN '{"status":"invalid"}'; END IF;
 CASE p_kind
 WHEN 'personal' THEN permit:=scc.b09_personal_phone_location(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'personal-guest' THEN permit:=scc.b09_personal_guest_phone_location(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'company' THEN permit:=scc.b09_company_phone_location_for_vehicle(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 WHEN 'company-grant' THEN permit:=scc.b09_company_phone_location_grant_compatible(p_device,p_digest,'permit',p_share,p_vehicle,p_period,p_scope,'{}');
 END CASE;
 IF permit->>'status' IS DISTINCT FROM 'ready' OR permit->>'sharingState' IS DISTINCT FROM 'sharing'
 THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp(); until_at:=(permit->>'endsAt')::timestamptz;
 SELECT * INTO s FROM scc."PersonalLocationShare" WHERE id=p_share AND "deviceId"=p_device AND "vehicleId"=p_vehicle AND "periodId"=p_period;
 IF NOT FOUND OR s."stoppedAt" IS NOT NULL OR until_at IS NULL OR t>=least(until_at,s."endsAt") THEN RETURN '{"status":"denied"}'; END IF;
 -- Validate all, including exact normalized replay; no writes until every sample qualified.
 FOR item IN SELECT value FROM jsonb_array_elements(p_payload->'events') LOOP
   IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN RETURN '{"status":"invalid"}'; END IF;
   IF (SELECT count(*) FROM jsonb_object_keys(item))<>5 OR NOT item ?& ARRAY['eventId','occurredAt','latitude','longitude','accuracyMeters']
    OR jsonb_typeof(item->'eventId') IS DISTINCT FROM 'string' OR item->>'eventId' !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
    OR jsonb_typeof(item->'occurredAt') IS DISTINCT FROM 'string' OR item->>'occurredAt' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
    OR jsonb_typeof(item->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(item->'longitude') IS DISTINCT FROM 'number'
    OR jsonb_typeof(item->'accuracyMeters') IS DISTINCT FROM 'number'
    THEN RETURN '{"status":"invalid"}'; END IF;
   evt:=(item->>'eventId')::uuid; occurred:=(item->>'occurredAt')::timestamptz;
   IF occurred<s."startedAt" OR occurred>t OR t-occurred>interval '10 minutes' OR occurred>=least(until_at,s."endsAt")
    THEN RETURN '{"status":"denied"}'; END IF;
   IF (item->>'latitude')::numeric NOT BETWEEN -90 AND 90 OR (item->>'longitude')::numeric NOT BETWEEN -180 AND 180
    OR (item->>'accuracyMeters')::numeric NOT BETWEEN 0 AND 10000 THEN RETURN '{"status":"invalid"}'; END IF;
   IF ids ? evt::text THEN RETURN '{"status":"invalid"}'; END IF;
   -- Time ordered per batch; 12s floor allows only bounded jitter around 15s cadence.
   IF previous IS NOT NULL AND occurred-previous<interval '12 seconds' THEN RETURN '{"status":"rate_limited"}'; END IF;
   previous:=occurred; ids:=ids||jsonb_build_array(evt);
   lat:=(item->>'latitude')::numeric; lng:=(item->>'longitude')::numeric; acc:=(item->>'accuracyMeters')::numeric;
   SELECT * INTO old FROM scc."PersonalLocationPoint" WHERE "shareId"=p_share AND "eventId"=evt;
   IF FOUND THEN
    IF (old."occurredAt",old.latitude,old.longitude,old."accuracyMeters") IS DISTINCT FROM (occurred,lat,lng,acc)
     THEN RETURN '{"status":"conflict"}'; END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=p_share AND q."occurredAt">occurred-interval '12 seconds' AND q."occurredAt"<occurred+interval '12 seconds')
     THEN RETURN '{"status":"rate_limited"}'; END IF;
    normalized:=normalized||jsonb_build_array(jsonb_build_object('eventId',evt,'occurredAt',occurred,'latitude',lat,'longitude',lng,'accuracyMeters',acc));
    added:=added+1;
   END IF;
 END LOOP;
 -- A new batch cannot flood writes by rapidly slicing the backlog; exact replays remain safe.
 IF added>0 AND EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=p_share AND q."receivedAt">t-interval '10 seconds')
 THEN RETURN '{"status":"rate_limited"}'; END IF;
 IF clock_timestamp()>=least(until_at,s."endsAt") THEN RETURN '{"status":"denied"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT p_share,(x->>'eventId')::uuid,(x->>'occurredAt')::timestamptz,t,t+interval '24 hours',
 (x->>'latitude')::numeric,(x->>'longitude')::numeric,(x->>'accuracyMeters')::numeric FROM jsonb_array_elements(normalized) x;
 RETURN jsonb_build_object('status','ready','eventIds',ids,'accepted',added,'replayed',n-added);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN '{"status":"invalid"}';
END $batch$;
REVOKE ALL ON FUNCTION scc.gps_edge_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Closed DB function: future authorized publication may grant only runtime execute through controlled release.
COMMIT;
