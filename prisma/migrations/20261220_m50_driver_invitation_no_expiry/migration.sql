-- M50: optional non-expiring driving permission, never non-expiring links or GPS.
BEGIN;
ALTER TABLE scc.driver_invitation_link ALTER COLUMN days DROP NOT NULL;
ALTER TABLE scc.b09_personal_drive_invitation ADD COLUMN no_expiry boolean NOT NULL DEFAULT false;
ALTER TABLE scc.b09_personal_drive_invitation DROP CONSTRAINT b09_personal_drive_invitation_check1;
ALTER TABLE scc.b09_personal_drive_invitation ADD CONSTRAINT b09_personal_drive_invitation_term CHECK (
 isfinite(issued_at) AND isfinite(starts_at) AND starts_at>=issued_at AND ends_at>starts_at AND
 ((NOT no_expiry AND isfinite(ends_at) AND ends_at<=issued_at+interval '30 days')
 OR (no_expiry AND ends_at='infinity'::timestamptz AND accepted_at IS NOT NULL))
);

CREATE OR REPLACE FUNCTION scc.driver_invitation_link_action(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_token uuid,p_request uuid,p_days integer,p_pilot boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid; garage uuid; token uuid; l scc.driver_invitation_link%ROWTYPE; q scc.driver_invitation_link_request%ROWTYPE;
 g scc.b09_personal_drive_invitation%ROWTYPE; t timestamptz; rid uuid; eligible boolean; grant_end timestamptz;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action IN ('list','create','close','approve','revoke') THEN
  -- Serialize for this vehicle before mutating grant state.
  IF p_action='list' THEN SELECT "garageId" INTO garage FROM scc."Vehicle" WHERE id=p_vehicle;
  ELSE SELECT "garageId" INTO garage FROM scc."Vehicle" WHERE id=p_vehicle FOR UPDATE; END IF;
  eligible:=scc.driver_invitation_link_owner(actor,p_vehicle,p_period,garage) AND (
   p_pilot IS FALSE OR EXISTS (SELECT 1 FROM scc.android_employee_invitation_scope s
      WHERE s.owner_user_id=actor AND s.vehicle_id=p_vehicle AND s.period_id=p_period AND s.garage_id=garage));
  IF NOT eligible THEN RETURN '{"status":"denied"}'; END IF;
  IF p_action='list' THEN
   RETURN jsonb_build_object('status','ready','open',EXISTS (SELECT 1 FROM scc.driver_invitation_link w
    WHERE w.owner_id=actor AND w.vehicle_id=p_vehicle AND w.period_id=p_period AND w.closed_at IS NULL AND w.expires_at>t),
    'requests',coalesce((SELECT jsonb_agg(to_jsonb(y)) FROM (SELECT r.id AS "requestId",
      coalesce(nullif(left(btrim(u."displayName"),120),''),'บัญชี SmartCarConnect') AS name,
      right(u.id::text,8) AS suffix, w.days AS days, CASE WHEN i.id IS NULL THEN 'pending' ELSE 'approved' END AS state
    FROM scc.driver_invitation_link w JOIN scc.driver_invitation_link_request r ON r.link_id=w.id
    JOIN scc."AppUser" u ON u.id=r.requester_id AND u.status='ACTIVE'
    LEFT JOIN scc.b09_personal_drive_invitation i ON i.id=r.invitation_id
    WHERE w.owner_id=actor AND w.vehicle_id=p_vehicle AND w.period_id=p_period
     AND ((w.closed_at IS NULL AND w.expires_at>t AND r.invitation_id IS NULL) OR (i.revoked_at IS NULL AND i.ends_at>t))
    ORDER BY r.requested_at DESC LIMIT 50) y),'[]'::jsonb));
  END IF;
  IF p_action IN ('create','close') THEN
   UPDATE scc.driver_invitation_link SET closed_at=t WHERE owner_id=actor AND vehicle_id=p_vehicle AND period_id=p_period
     AND closed_at IS NULL AND (p_action='close' OR expires_at<=t);
   IF p_action='close' THEN RETURN '{"status":"ready"}'; END IF;
   IF p_days IS NOT NULL AND p_days NOT IN (1,3,7,14,30) THEN RETURN '{"status":"invalid"}'; END IF;
   token:=gen_random_uuid();
   INSERT INTO scc.driver_invitation_link(token_hash,owner_id,vehicle_id,period_id,garage_id,created_at,expires_at,days)
    VALUES(sha256(convert_to(token::text,'UTF8')),actor,p_vehicle,p_period,garage,t,t+interval '24 hours',p_days);
   RETURN jsonb_build_object('status','ready','token',token);
  END IF;
  SELECT w.* INTO l FROM scc.driver_invitation_link w JOIN scc.driver_invitation_link_request r ON r.link_id=w.id
   WHERE r.id=p_request AND w.owner_id=actor AND w.vehicle_id=p_vehicle AND w.period_id=p_period AND w.garage_id=garage FOR UPDATE OF w;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  SELECT * INTO q FROM scc.driver_invitation_link_request WHERE id=p_request FOR UPDATE;
  t:=clock_timestamp();
  IF p_action='revoke' THEN
   IF q.invitation_id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc.b09_personal_drive_invitation SET revoked_at=t WHERE id=q.invitation_id AND revoked_at IS NULL;
   RETURN '{"status":"ready"}';
  END IF;
  IF q.invitation_id IS NOT NULL THEN
   RETURN CASE WHEN EXISTS(SELECT 1 FROM scc.b09_personal_drive_invitation i WHERE i.id=q.invitation_id AND i.revoked_at IS NULL AND i.ends_at>t)
    THEN '{"status":"ready"}'::jsonb ELSE '{"status":"denied"}'::jsonb END;
  END IF;
  IF l.closed_at IS NOT NULL OR l.expires_at<=t OR NOT EXISTS(SELECT 1 FROM scc."AppUser" u WHERE u.id=q.requester_id AND u.status='ACTIVE')
   THEN RETURN '{"status":"denied"}'; END IF;
  grant_end:=CASE WHEN l.days IS NULL THEN 'infinity'::timestamptz ELSE t+make_interval(days=>l.days) END;
  IF EXISTS (SELECT 1 FROM scc.b09_personal_drive_invitation i
   WHERE i.vehicle_id=p_vehicle AND i.period_id=p_period AND i.invitee_id=q.requester_id
    AND i.revoked_at IS NULL AND i.ends_at>t AND i.starts_at<grant_end)
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_personal_drive_invitation(vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at,accepted_at,no_expiry)
    VALUES(p_vehicle,p_period,garage,actor,q.requester_id,t,t,grant_end,t,l.days IS NULL) RETURNING id INTO rid;
  UPDATE scc.driver_invitation_link_request SET invitation_id=rid WHERE id=q.id;
  UPDATE scc.driver_invitation_link SET closed_at=t WHERE id=l.id;
  RETURN '{"status":"ready"}';
 END IF;

 IF p_action IS NULL OR p_action NOT IN ('preview','request') OR p_token IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT * INTO l FROM scc.driver_invitation_link WHERE token_hash=sha256(convert_to(p_token::text,'UTF8')) FOR UPDATE;
 IF NOT FOUND OR l.owner_id=actor OR NOT scc.driver_invitation_link_owner(l.owner_id,l.vehicle_id,l.period_id,l.garage_id)
  OR (p_pilot IS DISTINCT FROM false AND NOT EXISTS (SELECT 1 FROM scc.android_employee_invitation_scope s
   WHERE s.owner_user_id=l.owner_id AND s.vehicle_id=l.vehicle_id AND s.period_id=l.period_id AND s.garage_id=l.garage_id))
  THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO q FROM scc.driver_invitation_link_request WHERE link_id=l.id AND requester_id=actor;
 IF q.invitation_id IS NOT NULL THEN
  SELECT * INTO g FROM scc.b09_personal_drive_invitation WHERE id=q.invitation_id AND revoked_at IS NULL AND ends_at>clock_timestamp();
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  RETURN jsonb_build_object('status','ready','state','approved','invitationId',g.id,'vehicleId',g.vehicle_id,'periodId',g.period_id,'endsAt',CASE WHEN g.no_expiry THEN NULL ELSE g.ends_at END);
 END IF;
 t:=clock_timestamp();
 IF l.closed_at IS NOT NULL OR l.expires_at<=t THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='request' AND q.id IS NULL THEN
  IF (SELECT count(*) FROM scc.driver_invitation_link_request WHERE link_id=l.id)>=10 THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.driver_invitation_link_request(link_id,requester_id,requested_at) VALUES(l.id,actor,t) RETURNING id INTO q.id;
 END IF;
 RETURN jsonb_build_object('status','ready','state',CASE WHEN q.id IS NULL THEN 'new' ELSE 'pending' END,'days',l.days);
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $$;

-- Do not make standing driving permission a GPS authorization.
CREATE OR REPLACE FUNCTION scc.b09_lock_active_personal_invitation(
 p_invite uuid,p_reporter uuid,p_vehicle uuid,p_scope uuid,p_period uuid
) RETURNS timestamptz LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $b09$
DECLARE i scc.b09_personal_drive_invitation%ROWTYPE; t timestamptz;
BEGIN
 SELECT * INTO i FROM scc.b09_personal_drive_invitation
 WHERE id=p_invite AND invitee_id=p_reporter AND vehicle_id=p_vehicle
 AND garage_id=p_scope AND period_id=p_period FOR SHARE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 IF i.no_expiry OR i.revoked_at IS NOT NULL OR i.accepted_at IS NULL OR i.starts_at>t OR i.ends_at<=t
   OR NOT EXISTS (SELECT 1 FROM scc."AppUser" WHERE id=p_reporter AND status='ACTIVE')
   OR NOT EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(i.owner_id,i.vehicle_id,i.garage_id) d
     WHERE d.period_id=i.period_id AND d.access_basis='VEHICLE_OWNER')
 THEN RETURN NULL; END IF;
 RETURN i.ends_at;
END $b09$;

COMMIT;
