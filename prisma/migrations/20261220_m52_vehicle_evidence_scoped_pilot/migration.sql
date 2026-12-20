-- Optional scope for accountant invitation without relaxing M51 authorization.
BEGIN;
CREATE OR REPLACE FUNCTION scc.vehicle_accountant_invite(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_ref uuid,p_caps text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $invite$
DECLARE actor uuid; garage uuid; l scc.vehicle_accountant_link%ROWTYPE; r scc.vehicle_accountant_link_request%ROWTYPE;
 g scc.vehicle_collaborator_grant%ROWTYPE; t timestamptz; tok uuid; new_grant uuid;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('issue','close','list','preview','request','approve','revoke','access-set')
 OR (p_action IN ('preview','request') AND ((p_vehicle IS NULL)<>(p_period IS NULL) OR p_ref IS NULL))
 OR (p_action IN ('issue','close','list') AND p_ref IS NOT NULL)
 OR (p_action IN ('approve','revoke','access-set') AND p_ref IS NULL)
 OR (p_action<>'access-set' AND p_caps IS NOT NULL)
 OR (p_action='access-set' AND (p_caps IS NULL OR array_position(p_caps,NULL) IS NOT NULL
 OR NOT p_caps <@ ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND','CAPTURE_HISTORY_READ']
 OR cardinality(p_caps)<>(SELECT count(DISTINCT cap) FROM unnest(p_caps) AS cap)
 OR NOT p_caps @> ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action IN ('preview','request') THEN
  SELECT * INTO l FROM scc.vehicle_accountant_link WHERE token_hash=sha256(convert_to(p_ref::text,'UTF8')) FOR UPDATE;
  IF NOT FOUND OR (p_vehicle IS NOT NULL AND (l.vehicle_id<>p_vehicle OR l.period_id<>p_period)) OR l.owner_id=actor
   OR NOT scc.driver_invitation_link_owner(l.owner_id,l.vehicle_id,l.period_id,l.garage_id)
   OR scc.driver_invitation_link_owner(actor,l.vehicle_id,l.period_id,l.garage_id)
   OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
  SELECT * INTO r FROM scc.vehicle_accountant_link_request WHERE link_id=l.id AND applicant_id=actor;
  IF r.grant_id IS NOT NULL THEN
   IF NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant v WHERE v.id=r.grant_id AND v.member_id=actor
   AND v.vehicle_id=l.vehicle_id AND v.period_id=l.period_id AND v.garage_id=l.garage_id AND v.revoked_at IS NULL
   AND v.starts_at<=clock_timestamp() AND (v.ends_at IS NULL OR v.ends_at>clock_timestamp())
   AND 'ACCOUNTING_CONFIRM'=ANY(v.capabilities) AND scc.driver_invitation_link_owner(v.appointed_by,v.vehicle_id,v.period_id,v.garage_id))
    THEN RETURN '{"status":"denied"}'; END IF;
   RETURN '{"status":"ready","state":"approved"}';
  END IF;
  IF l.closed_at IS NOT NULL OR l.expires_at<=clock_timestamp() THEN RETURN '{"status":"denied"}'; END IF;
  IF r.id IS NULL AND p_action='request' THEN
   IF (SELECT count(*) FROM scc.vehicle_accountant_link_request WHERE link_id=l.id)>=10 THEN RETURN '{"status":"conflict"}'; END IF;
   INSERT INTO scc.vehicle_accountant_link_request(link_id,applicant_id,requested_at) VALUES(l.id,actor,clock_timestamp()) RETURNING * INTO r;
  END IF;
  RETURN jsonb_build_object('status','ready','state',CASE WHEN r.id IS NULL THEN 'new' ELSE 'pending' END);
 END IF;
 SELECT v."garageId" INTO garage FROM scc."Vehicle" v WHERE v.id=p_vehicle AND v.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM 1 FROM scc."VehicleOwnershipPeriod" p WHERE p.id=p_period AND p."vehicleId"=p_vehicle
 AND p."garageId"=garage AND p."endedAt" IS NULL AND p."startedAt"<=clock_timestamp() FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc.driver_invitation_link_owner(actor,p_vehicle,p_period,garage),false)
 OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action='list' THEN
  RETURN jsonb_build_object('status','ready','open',EXISTS(SELECT 1 FROM scc.vehicle_accountant_link h
   WHERE h.vehicle_id=p_vehicle AND h.period_id=p_period AND h.closed_at IS NULL AND h.expires_at>t),
   'requests',coalesce((SELECT jsonb_agg(to_jsonb(z)) FROM (
    SELECT q.id AS "requestId",coalesce(nullif(left(btrim(u."displayName"),120),''),'SmartCarConnect') AS name,
    right(u.id::text,8) AS suffix, CASE WHEN cg.id IS NULL THEN 'pending' ELSE 'approved' END AS state,
    coalesce(cg.capabilities,'{}'::text[]) AS capabilities
    FROM scc.vehicle_accountant_link h JOIN scc.vehicle_accountant_link_request q ON q.link_id=h.id
    JOIN scc."AppUser" u ON u.id=q.applicant_id AND u.status='ACTIVE'
    LEFT JOIN scc.vehicle_collaborator_grant cg ON cg.id=q.grant_id
    WHERE h.vehicle_id=p_vehicle AND h.period_id=p_period AND h.garage_id=garage
     AND ((q.grant_id IS NULL AND h.closed_at IS NULL AND h.expires_at>t AND h.owner_id=actor)
      OR (cg.id IS NOT NULL AND cg.revoked_at IS NULL))
    ORDER BY q.requested_at DESC LIMIT 50
   ) z),'[]'::jsonb));
 END IF;
 IF p_action IN ('issue','close') THEN
  UPDATE scc.vehicle_accountant_link SET closed_at=t WHERE vehicle_id=p_vehicle AND period_id=p_period AND closed_at IS NULL;
  IF p_action='close' THEN RETURN '{"status":"ready"}'; END IF;
  tok:=gen_random_uuid();
  INSERT INTO scc.vehicle_accountant_link(token_hash,vehicle_id,period_id,garage_id,owner_id,created_at,expires_at)
  VALUES(sha256(convert_to(tok::text,'UTF8')),p_vehicle,p_period,garage,actor,t,t+interval '24 hours');
  RETURN jsonb_build_object('status','ready','token',tok);
 END IF;
 SELECT h.* INTO l FROM scc.vehicle_accountant_link h JOIN scc.vehicle_accountant_link_request q ON q.link_id=h.id
 WHERE q.id=p_ref AND h.vehicle_id=p_vehicle AND h.period_id=p_period AND h.garage_id=garage FOR UPDATE OF h;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO r FROM scc.vehicle_accountant_link_request WHERE id=p_ref FOR UPDATE;
 IF p_action='approve' AND r.grant_id IS NULL THEN
  IF l.owner_id<>actor OR l.closed_at IS NOT NULL OR l.expires_at<=clock_timestamp() OR r.applicant_id=actor
  OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=r.applicant_id AND status='ACTIVE')
  OR scc.driver_invitation_link_owner(r.applicant_id,p_vehicle,p_period,garage) THEN RETURN '{"status":"denied"}'; END IF;
  IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant cg WHERE cg.vehicle_id=p_vehicle AND cg.period_id=p_period
   AND cg.member_id=r.applicant_id AND cg.revoked_at IS NULL) THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,capabilities)
  VALUES(p_vehicle,p_period,garage,r.applicant_id,actor,t,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']) RETURNING id INTO new_grant;
  UPDATE scc.vehicle_accountant_link_request SET grant_id=new_grant WHERE id=r.id;
  UPDATE scc.vehicle_accountant_link SET closed_at=t WHERE id=l.id;
  UPDATE scc.vehicle_evidence_handoff SET requires_accounting=true WHERE vehicle_id=p_vehicle AND period_id=p_period AND state='PENDING';
  RETURN '{"status":"ready"}';
 END IF;
 SELECT * INTO g FROM scc.vehicle_collaborator_grant WHERE id=r.grant_id AND member_id=r.applicant_id
 AND vehicle_id=p_vehicle AND period_id=p_period AND garage_id=garage AND source_drive_id IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='revoke' THEN
  UPDATE scc.vehicle_collaborator_grant SET revoked_at=coalesce(revoked_at,t) WHERE id=g.id;
  RETURN '{"status":"ready"}';
 END IF;
 IF g.revoked_at IS NOT NULL THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='access-set' THEN UPDATE scc.vehicle_collaborator_grant SET capabilities=p_caps WHERE id=g.id; END IF;
 RETURN '{"status":"ready"}';
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $invite$;
REVOKE ALL ON FUNCTION scc.vehicle_accountant_invite(uuid,uuid,text,uuid,uuid,uuid,text[]) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_accountant_invite(uuid,uuid,text,uuid,uuid,uuid,text[]) TO scc_app_login;
COMMIT;
