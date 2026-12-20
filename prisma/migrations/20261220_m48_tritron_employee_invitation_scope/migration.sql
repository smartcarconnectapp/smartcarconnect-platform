-- Closed-by-default invitation trial. A deployment operator must supply the exact
-- owner, vehicle and current ownership period separately. No tracking or enrollment grants.
BEGIN;
CREATE TABLE scc.android_employee_invitation_scope (
 singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
 owner_user_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 vehicle_id uuid NOT NULL REFERENCES scc."Vehicle"(id),
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id),
 garage_id uuid NOT NULL REFERENCES scc."Garage"(id)
);
ALTER TABLE scc.android_employee_invitation_scope ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.android_employee_invitation_scope FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.android_employee_invitation_action(
 p_subject uuid,p_session uuid,p_action text,p_invite uuid,p_vehicle uuid,p_scope uuid,p_invitee uuid,
 p_ends timestamptz,p_period uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $$
DECLARE actor uuid; trial scc.android_employee_invitation_scope%ROWTYPE; reply jsonb; authority boolean;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('list','issue','accept','revoke')
   OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO trial FROM scc.android_employee_invitation_scope WHERE singleton;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;

 IF p_action='list' THEN
  reply:=scc.b09_personal_drive_invitation_action(p_subject,p_session,'list',NULL,NULL,NULL,NULL,NULL,NULL,NULL);
  IF reply->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}'; END IF;
  authority:=actor=trial.owner_user_id AND EXISTS (
    SELECT 1 FROM scc.b09_vehicle_drive_admission(trial.owner_user_id,trial.vehicle_id,trial.garage_id) a
    WHERE a.period_id=trial.period_id AND a.access_basis='VEHICLE_OWNER');
  RETURN jsonb_build_object('status','ready','issuerScope',
    CASE WHEN authority THEN jsonb_build_object('vehicleId',trial.vehicle_id,'periodId',trial.period_id,'scopeId',trial.garage_id) END,
    'invitations',coalesce((
    SELECT jsonb_agg(x ORDER BY x->>'endsAt',x->>'invitationId')
    FROM jsonb_array_elements(reply->'invitations') x
    JOIN scc.b09_personal_drive_invitation q ON q.id=(x->>'invitationId')::uuid
    WHERE q.owner_id=trial.owner_user_id AND q.vehicle_id=trial.vehicle_id AND q.period_id=trial.period_id AND q.garage_id=trial.garage_id
  ),'[]'::jsonb));
 END IF;

 IF p_action='issue' THEN
  IF actor<>trial.owner_user_id OR p_vehicle IS DISTINCT FROM trial.vehicle_id OR p_scope IS DISTINCT FROM trial.garage_id
    OR p_period IS DISTINCT FROM trial.period_id THEN RETURN '{"status":"denied"}'; END IF;
  RETURN scc.b09_personal_drive_invitation_action(p_subject,p_session,'issue',p_invite,trial.vehicle_id,trial.garage_id,p_invitee,NULL,p_ends,trial.period_id);
 END IF;

 IF NOT EXISTS (SELECT 1 FROM scc.b09_personal_drive_invitation q WHERE q.id=p_invite
    AND q.owner_id=trial.owner_user_id AND q.vehicle_id=trial.vehicle_id AND q.period_id=trial.period_id AND q.garage_id=trial.garage_id
    AND (q.invitee_id=actor OR (p_action='revoke' AND q.owner_id=actor)))
 THEN RETURN '{"status":"denied"}'; END IF;
 RETURN scc.b09_personal_drive_invitation_action(p_subject,p_session,p_action,p_invite,NULL,NULL,NULL,NULL,NULL,NULL);
END;
$$;
REVOKE ALL ON FUNCTION scc.android_employee_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.android_employee_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,uuid) TO scc_app_login;
DO $guard$
BEGIN
 IF has_function_privilege('scc_app_login','scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)','EXECUTE') THEN
  RAISE EXCEPTION 'Broad invitation RPC must remain closed';
 END IF;
END $guard$;
COMMIT;
