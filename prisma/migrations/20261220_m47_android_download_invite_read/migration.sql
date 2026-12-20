-- Read-only invited-vehicle projection for Android APK delivery. No GPS or invitation mutations.
BEGIN;
CREATE FUNCTION scc.android_download_invited_vehicles(p_subject uuid,p_session uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $$
DECLARE response jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN NULL; END IF;
 response:=scc.b09_personal_drive_invitation_action(p_subject,p_session,'list',NULL,NULL,NULL,NULL,NULL,NULL,NULL);
 IF response->>'status' IS DISTINCT FROM 'ready' THEN RETURN NULL; END IF;
 RETURN coalesce((
  SELECT jsonb_agg(jsonb_build_object('invitationId',x->'invitationId','vehicleId',x->'vehicleId','periodId',x->'periodId','vehicle',x->'vehicle')
      ORDER BY x->>'endsAt',x->>'invitationId')
  FROM jsonb_array_elements(response->'invitations') x
  WHERE x->>'direction'='incoming' AND x->'accepted'='true'::jsonb
   AND (x->>'startsAt')::timestamptz<=statement_timestamp() AND (x->>'endsAt')::timestamptz>statement_timestamp()
 ),'[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION scc.android_download_invited_vehicles(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.android_download_invited_vehicles(uuid,uuid) TO scc_app_login;
DO $verify$
BEGIN
 IF has_function_privilege('scc_app_login','scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)','EXECUTE') THEN
   RAISE EXCEPTION 'Unexpected broad invitation access';
 END IF;
END;
$verify$;
COMMIT;
