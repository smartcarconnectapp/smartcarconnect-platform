-- Separate ordinary, consented GPS viewing from moving-only route monitoring.
BEGIN;
ALTER TABLE scc.route_watch_pilot_window ADD COLUMN purpose text NOT NULL DEFAULT 'route' CHECK (purpose IN ('route','position'));

CREATE OR REPLACE FUNCTION scc.route_watch_start(p_kind text,p_device uuid,p_digest text,p_share uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $t$
DECLARE active_window uuid; cutoff timestamptz; final_end timestamptz; result jsonb; position_only boolean; t timestamptz(3);
BEGIN
 IF p_kind IS DISTINCT FROM 'personal' OR coalesce(p_payload->>'watchPolicy','') NOT IN ('OWNER_WATCH_V1','OWNER_POSITION_ONLY_V1') THEN RETURN '{"status":"denied"}'; END IF;
 position_only:=p_payload->>'watchPolicy'='OWNER_POSITION_ONLY_V1';
 SELECT p.id,date_trunc('milliseconds',p.expires_at) INTO active_window,cutoff FROM scc.route_watch_pilot_window p
  JOIN scc."DurableAndroidDevice" d ON d.id=p.device_id AND d."revokedAt" IS NULL
  JOIN scc."AppUser" u ON u.id=d."userId" AND u."authSubject"=p.owner_subject AND u.status='ACTIVE'
  WHERE p_kind='personal' AND p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.scope_id=p_scope
    AND p.device_id=p_device AND d."credentialDigest"=p_digest AND scc.route_watch_pilot_live(p.id)
    AND p.purpose=CASE WHEN position_only THEN 'position' ELSE 'route' END
  FOR UPDATE OF p,d;
 IF active_window IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 -- Never convert, shorten or adopt an existing ordinary share.
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationShare" x WHERE x.id=p_share)
 AND NOT EXISTS(SELECT 1 FROM scc.route_watch_consent c WHERE c.share_id=p_share AND c.pilot_window_id=active_window)
 THEN RETURN '{"status":"conflict"}'; END IF;
 result:=scc.b09_personal_phone_location(p_device,p_digest,'start',p_share,p_vehicle,p_period,p_scope,p_payload-'watchPolicy');
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RETURN result; END IF;
 t:=clock_timestamp();
 IF cutoff<=clock_timestamp() THEN RAISE SQLSTATE 'PZ001'; END IF;
 UPDATE scc."PersonalLocationShare" s SET "endsAt"=least(s."endsAt",cutoff)
 WHERE s.id=p_share AND s."deviceId"=p_device AND s."vehicleId"=p_vehicle AND s."periodId"=p_period
   AND s."garageId"=p_scope AND s."stoppedAt" IS NULL AND least(s."endsAt",cutoff)>clock_timestamp()
 RETURNING s."endsAt" INTO final_end;
 IF NOT FOUND THEN RAISE SQLSTATE 'PZ001'; END IF;
 result:=jsonb_set(result,'{endsAt}',to_jsonb(to_char(final_end AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')));
 INSERT INTO scc.route_watch_consent(share_id,consented_at,expires_at,pilot_window_id)
 SELECT s.id,greatest(t,s."startedAt"),s."endsAt"+interval '24 hours',active_window FROM scc."PersonalLocationShare" s
 WHERE s.id=p_share AND s."deviceId"=p_device AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."stoppedAt" IS NULL
 ON CONFLICT DO NOTHING;
 IF FOUND AND NOT position_only THEN
  INSERT INTO scc.route_watch_run(share_id,profile_revision,route,tolerance_m,expires_at)
  SELECT s.id,p.revision,p.route,p.tolerance_m,s."endsAt"+interval '24 hours'
  FROM scc."PersonalLocationShare" s JOIN scc.route_watch_pilot_profile p ON p.vehicle_id=s."vehicleId" AND p.period_id=s."periodId"
  WHERE s.id=p_share AND p.mode='routine' AND p.pilot_window_id=active_window;
 END IF;
 RETURN result;
EXCEPTION WHEN SQLSTATE 'PZ001' THEN
 -- Roll back a just-created ordinary-length share if this pilot expired mid-start.
 RETURN '{"status":"denied"}';
END $t$;

-- No feature enablement or runtime privileges granted.
COMMIT;
