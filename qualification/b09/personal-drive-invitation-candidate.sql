-- Candidate only, after M43 and vehicle-drive-admission-candidate.sql.
-- Grant authorizes driving, never GPS. No runtime/browser privileges in this candidate.
BEGIN;
CREATE TABLE scc.b09_personal_drive_invitation (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL,
 period_id uuid NOT NULL,
 garage_id uuid NOT NULL,
 owner_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 invitee_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 issued_at timestamptz NOT NULL,
 starts_at timestamptz NOT NULL,
 ends_at timestamptz NOT NULL,
 accepted_at timestamptz,
 revoked_at timestamptz,
 FOREIGN KEY (period_id,vehicle_id,garage_id)
   REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId") ON DELETE RESTRICT,
 CHECK (invitee_id <> owner_id),
 CHECK (isfinite(issued_at) AND isfinite(starts_at) AND isfinite(ends_at)
   AND starts_at >= issued_at AND ends_at > starts_at AND ends_at <= issued_at + interval '30 days'),
 CHECK (accepted_at IS NULL OR (accepted_at >= issued_at AND accepted_at < ends_at)),
 CHECK (revoked_at IS NULL OR revoked_at >= coalesce(accepted_at,issued_at))
);
ALTER TABLE scc.b09_personal_drive_invitation OWNER TO scc_migration_login;
ALTER TABLE scc.b09_personal_drive_invitation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.b09_personal_drive_invitation FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE INDEX b09_personal_invitee_vehicle ON scc.b09_personal_drive_invitation
 (invitee_id,vehicle_id,garage_id,period_id,ends_at) WHERE revoked_at IS NULL;

CREATE FUNCTION scc.b09_personal_drive_invitation_action(
 p_subject uuid,p_session uuid,p_action text,p_invite uuid,p_vehicle uuid,p_scope uuid,
 p_invitee uuid,p_starts timestamptz,p_ends timestamptz
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $b09$
DECLARE
 t timestamptz; actor uuid; owning_period uuid; i scc.b09_personal_drive_invitation%ROWTYPE;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('issue','list','accept','revoke') THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
   THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action='list' THEN
  RETURN jsonb_build_object('status','ready','invitations',coalesce((
   SELECT jsonb_agg(to_jsonb(x) ORDER BY x."endsAt",x."invitationId") FROM (
    SELECT q.id AS "invitationId",q.vehicle_id AS "vehicleId",q.garage_id AS "scopeId",
     coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถส่วนตัว') AS vehicle,
     q.starts_at AS "startsAt",q.ends_at AS "endsAt",q.accepted_at IS NOT NULL AS accepted
    FROM scc.b09_personal_drive_invitation q JOIN scc."Vehicle" v ON v.id=q.vehicle_id
    WHERE q.invitee_id=actor AND q.revoked_at IS NULL AND q.ends_at>t
     AND EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(q.owner_id,q.vehicle_id,q.garage_id) d
      WHERE d.period_id=q.period_id AND d.access_basis='VEHICLE_OWNER')
    ORDER BY q.ends_at,q.id LIMIT 100
   ) x),'[]'::jsonb));
 END IF;
 IF p_action='issue' THEN
  IF p_invite IS NULL OR p_vehicle IS NULL OR p_scope IS NULL OR p_invitee IS NULL
   OR p_starts IS NULL OR p_ends IS NULL OR NOT isfinite(p_starts) OR NOT isfinite(p_ends)
   OR p_ends<=greatest(p_starts,t) OR p_ends>t+interval '30 days'
   OR p_starts<t-interval '1 minute' OR p_invitee=actor THEN RETURN '{"status":"invalid"}'; END IF;
  -- All issuers for this vehicle serialize, but overlapping invitations to distinct people are allowed.
  PERFORM 1 FROM scc."Vehicle" WHERE id=p_vehicle AND "garageId"=p_scope FOR UPDATE;
  SELECT d.period_id INTO owning_period
   FROM scc.b09_vehicle_drive_admission(actor,p_vehicle,p_scope) d
   WHERE d.access_basis='VEHICLE_OWNER';
  IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM scc."AppUser" WHERE id=p_invitee AND status='ACTIVE')
   THEN RETURN '{"status":"denied"}'; END IF;
  t:=clock_timestamp();
  IF p_ends<=greatest(p_starts,t) THEN RETURN '{"status":"invalid"}'; END IF;
  IF EXISTS (SELECT 1 FROM scc.b09_personal_drive_invitation q WHERE q.vehicle_id=p_vehicle
   AND q.period_id=owning_period AND q.invitee_id=p_invitee AND q.revoked_at IS NULL
   AND q.starts_at<p_ends AND q.ends_at>greatest(p_starts,t))
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_personal_drive_invitation(id,vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at)
   VALUES(p_invite,p_vehicle,owning_period,p_scope,actor,p_invitee,t,greatest(p_starts,t),p_ends);
  RETURN jsonb_build_object('status','ready','invitationId',p_invite);
 END IF;
 SELECT * INTO i FROM scc.b09_personal_drive_invitation WHERE id=p_invite
  AND (CASE WHEN p_action='accept' THEN invitee_id=actor ELSE owner_id=actor OR invitee_id=actor END) FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action='accept' THEN
  IF i.revoked_at IS NOT NULL OR i.ends_at<=t OR NOT EXISTS (
    SELECT 1 FROM scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) d
    WHERE d.period_id=i.period_id AND d.access_basis='VEHICLE_OWNER')
   THEN RETURN '{"status":"denied"}'; END IF;
  UPDATE scc.b09_personal_drive_invitation SET accepted_at=t WHERE id=i.id AND accepted_at IS NULL;
 ELSE
  -- Either participant may close the grant, even after the vehicle changes hands.
  UPDATE scc.b09_personal_drive_invitation SET revoked_at=t WHERE id=i.id AND revoked_at IS NULL;
 END IF;
 RETURN jsonb_build_object('status','ready','invitationId',i.id);
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $b09$;

-- A future consent/session start must obtain this row lock in the same transaction;
-- a future writer must separately verify consent, device, scope, sample time and no stop.
CREATE FUNCTION scc.b09_lock_active_personal_invitation(
 p_invite uuid,p_reporter uuid,p_vehicle uuid,p_scope uuid,p_period uuid
) RETURNS timestamptz LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $b09$
DECLARE i scc.b09_personal_drive_invitation%ROWTYPE; t timestamptz;
BEGIN
 SELECT * INTO i FROM scc.b09_personal_drive_invitation
 WHERE id=p_invite AND invitee_id=p_reporter AND vehicle_id=p_vehicle
 AND garage_id=p_scope AND period_id=p_period FOR SHARE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 IF i.revoked_at IS NOT NULL OR i.accepted_at IS NULL OR i.starts_at>t OR i.ends_at<=t
   OR NOT EXISTS (SELECT 1 FROM scc."AppUser" WHERE id=p_reporter AND status='ACTIVE')
   OR NOT EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) d
     WHERE d.period_id=i.period_id AND d.access_basis='VEHICLE_OWNER')
 THEN RETURN NULL; END IF;
 RETURN i.ends_at;
END $b09$;
ALTER FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_lock_active_personal_invitation(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz),
 scc.b09_lock_active_personal_invitation(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
