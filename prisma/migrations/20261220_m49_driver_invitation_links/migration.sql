-- M49: shared owner-approved driver links. Pilot admission remains data-driven.
BEGIN;
CREATE TABLE scc.driver_invitation_link (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), token_hash bytea UNIQUE NOT NULL,
 owner_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 created_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 days integer NOT NULL CHECK (days IN (1,3,7,14,30)),
 closed_at timestamptz,
 FOREIGN KEY(period_id,vehicle_id,garage_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId"),
 CHECK (expires_at>created_at AND expires_at<=created_at+interval '24 hours')
);
CREATE UNIQUE INDEX driver_invitation_link_open ON scc.driver_invitation_link(owner_id,vehicle_id,period_id) WHERE closed_at IS NULL;
CREATE TABLE scc.driver_invitation_link_request (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), link_id uuid NOT NULL REFERENCES scc.driver_invitation_link(id),
 requester_id uuid NOT NULL REFERENCES scc."AppUser"(id), requested_at timestamptz NOT NULL,
 invitation_id uuid UNIQUE REFERENCES scc.b09_personal_drive_invitation(id),
 UNIQUE(link_id,requester_id)
);
ALTER TABLE scc.driver_invitation_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.driver_invitation_link_request ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.driver_invitation_link,scc.driver_invitation_link_request FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.driver_invitation_link_owner(p_actor uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS boolean LANGUAGE sql VOLATILE SET search_path=pg_catalog AS $$
 SELECT EXISTS (
  SELECT 1 FROM scc.b09_vehicle_drive_admission(p_actor,p_vehicle,p_garage) d
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=p_garage
  WHERE d.period_id=p_period AND d.access_basis IN ('VEHICLE_OWNER','COMPANY_OWNER')
 );
$$;
REVOKE ALL ON FUNCTION scc.driver_invitation_link_owner(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.driver_invitation_link_action(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_token uuid,p_request uuid,p_days integer,p_pilot boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid; garage uuid; token uuid; l scc.driver_invitation_link%ROWTYPE; q scc.driver_invitation_link_request%ROWTYPE;
 g scc.b09_personal_drive_invitation%ROWTYPE; t timestamptz; rid uuid; eligible boolean;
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
      right(u.id::text,8) AS suffix, CASE WHEN i.id IS NULL THEN 'pending' ELSE 'approved' END AS state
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
   IF p_days IS NULL OR p_days NOT IN (1,3,7,14,30) THEN RETURN '{"status":"invalid"}'; END IF;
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
  IF EXISTS (SELECT 1 FROM scc.b09_personal_drive_invitation i
   WHERE i.vehicle_id=p_vehicle AND i.period_id=p_period AND i.invitee_id=q.requester_id
    AND i.revoked_at IS NULL AND i.ends_at>t AND i.starts_at<t+make_interval(days=>l.days))
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_personal_drive_invitation(vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at,accepted_at)
    VALUES(p_vehicle,p_period,garage,actor,q.requester_id,t,t,t+make_interval(days=>l.days),t) RETURNING id INTO rid;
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
  RETURN jsonb_build_object('status','ready','state','approved','invitationId',g.id,'vehicleId',g.vehicle_id,'periodId',g.period_id,'endsAt',g.ends_at);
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
REVOKE ALL ON FUNCTION scc.driver_invitation_link_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.driver_invitation_link_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean) TO scc_app_login;


CREATE OR REPLACE FUNCTION scc.b09_personal_drive_invitation_action(
 p_subject uuid,p_session uuid,p_action text,p_invite uuid,p_vehicle uuid,p_scope uuid,
 p_invitee uuid,p_starts timestamptz,p_ends timestamptz,p_expected_period uuid DEFAULT NULL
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
    SELECT q.id AS "invitationId",q.vehicle_id AS "vehicleId",q.period_id AS "periodId",
     CASE WHEN q.invitee_id=actor THEN 'incoming' ELSE 'outgoing' END AS direction,
     CASE WHEN q.owner_id=actor THEN right(q.invitee_id::text,8) END AS "recipientSuffix",
     coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถส่วนตัว') AS vehicle,
     q.starts_at AS "startsAt",q.ends_at AS "endsAt",q.accepted_at IS NOT NULL AS accepted
    FROM scc.b09_personal_drive_invitation q JOIN scc."Vehicle" v ON v.id=q.vehicle_id
    WHERE (q.invitee_id=actor OR q.owner_id=actor) AND q.revoked_at IS NULL AND q.ends_at>t
     AND EXISTS (SELECT 1 FROM scc."AppUser" u WHERE u.id=q.invitee_id AND u.status='ACTIVE')
     AND EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(q.owner_id,q.vehicle_id,q.garage_id) d
      WHERE d.period_id=q.period_id AND (d.access_basis='VEHICLE_OWNER' OR (d.access_basis='COMPANY_OWNER' AND EXISTS (SELECT 1 FROM scc.driver_invitation_link_request r WHERE r.invitation_id=q.id))))
    ORDER BY q.ends_at,q.id LIMIT 100
   ) x),'[]'::jsonb));
 END IF;
 IF p_action='issue' THEN
  IF p_invite IS NULL OR p_vehicle IS NULL OR p_scope IS NULL OR p_invitee IS NULL
   OR p_ends IS NULL OR (p_starts IS NOT NULL AND NOT isfinite(p_starts)) OR NOT isfinite(p_ends)
   OR p_invitee=actor THEN RETURN '{"status":"invalid"}'; END IF;
  -- All issuers for this vehicle serialize, but overlapping invitations to distinct people are allowed.
  PERFORM 1 FROM scc."Vehicle" WHERE id=p_vehicle AND "garageId"=p_scope FOR UPDATE;
  SELECT d.period_id INTO owning_period
   FROM scc.b09_vehicle_drive_admission(actor,p_vehicle,p_scope) d
   WHERE d.access_basis='VEHICLE_OWNER';

  IF NOT FOUND OR (p_expected_period IS NOT NULL AND p_expected_period<>owning_period)
   OR NOT EXISTS (SELECT 1 FROM scc."AppUser" WHERE id=p_invitee AND status='ACTIVE')
   THEN RETURN '{"status":"denied"}'; END IF;
  t:=clock_timestamp();
  SELECT * INTO i FROM scc.b09_personal_drive_invitation WHERE id=p_invite;
  IF FOUND THEN
   IF i.owner_id=actor AND i.invitee_id=p_invitee AND i.vehicle_id=p_vehicle AND i.garage_id=p_scope
    AND i.period_id=owning_period AND i.ends_at=p_ends AND i.revoked_at IS NULL AND i.ends_at>t
    AND (p_starts IS NULL OR i.starts_at=greatest(p_starts,i.issued_at))
   THEN RETURN jsonb_build_object('status','ready','invitationId',i.id); END IF;
   RETURN '{"status":"conflict"}';
  END IF;
  IF p_ends<=greatest(p_starts,t) OR p_ends>t+interval '30 days'
   OR (p_starts IS NOT NULL AND p_starts<t-interval '1 minute')
   THEN RETURN '{"status":"invalid"}'; END IF;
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

REVOKE ALL ON FUNCTION scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
