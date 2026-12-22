-- M73: an owner may issue a new, single-use invitation that the recipient can accept directly.
-- Existing links and pending requests retain their original owner-confirmation contract.
BEGIN;
ALTER TABLE scc.driver_invitation_link ADD COLUMN recipient_may_accept boolean NOT NULL DEFAULT false;

CREATE FUNCTION scc.vehicle_driver_invitation_link_direct_action(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_token uuid,p_request uuid,p_days integer,p_pilot boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $direct$
DECLARE actor uuid; l scc.driver_invitation_link%ROWTYPE; kind text; org uuid; t timestamptz; rid uuid; result jsonb; token uuid; grant_end timestamptz;
BEGIN
 IF p_pilot IS DISTINCT FROM false OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;

 IF p_action IS NULL OR p_action NOT IN ('list','create','close','approve','revoke','preview','request') THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_action NOT IN ('preview','request') THEN
  result:=scc.vehicle_driver_invitation_link_action(p_subject,p_session,p_action,p_vehicle,p_period,p_token,p_request,p_days,false);
  IF result->>'status' IS DISTINCT FROM 'ready' THEN RETURN result; END IF;
  SELECT g.kind::text INTO kind FROM scc."Vehicle" v JOIN scc."Garage" g ON g.id=v."garageId" WHERE v.id=p_vehicle;
  IF kind IS NULL OR kind NOT IN ('PERSONAL','ORGANIZATION') THEN RETURN result; END IF;
  IF p_action='create' THEN
   token:=(result->>'token')::uuid;
   UPDATE scc.driver_invitation_link SET recipient_may_accept=true
    WHERE owner_id=actor AND vehicle_id=p_vehicle AND period_id=p_period AND token_hash=sha256(convert_to(token::text,'UTF8'));
   IF NOT FOUND THEN RAISE EXCEPTION 'direct invitation scope mismatch'; END IF;
   RETURN result||jsonb_build_object('direct',true);
  ELSIF p_action='list' THEN
   RETURN result||jsonb_build_object('directEnabled',true,'openDirect',EXISTS(SELECT 1 FROM scc.driver_invitation_link w
     WHERE w.owner_id=actor AND w.vehicle_id=p_vehicle AND w.period_id=p_period AND w.recipient_may_accept AND w.closed_at IS NULL AND w.expires_at>clock_timestamp()));
  END IF;
  RETURN result;
 END IF;
 IF p_token IS NULL THEN RETURN '{"status":"invalid"}'; END IF;

 SELECT * INTO l FROM scc.driver_invitation_link WHERE token_hash=sha256(convert_to(p_token::text,'UTF8'));
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 -- Pre-existing invitations never gain direct acceptance retroactively.
 IF NOT l.recipient_may_accept OR p_action='preview' THEN
  result:=scc.vehicle_driver_invitation_link_action(p_subject,p_session,p_action,p_vehicle,p_period,p_token,p_request,p_days,false);
  IF result->>'status'='ready' AND result->>'state'='new' AND l.recipient_may_accept THEN RETURN result||jsonb_build_object('direct',true); END IF;
  RETURN result;
 END IF;
 IF l.owner_id=actor THEN RETURN '{"status":"denied"}'; END IF;

 SELECT g.kind::text INTO kind FROM scc."Garage" g WHERE g.id=l.garage_id;
 IF kind='ORGANIZATION' THEN
  org:=scc.company_driver_link_org(l.owner_id,l.vehicle_id,l.period_id,l.garage_id);
  IF org IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 ELSIF kind='PERSONAL' THEN
  -- Match the original owner-side vehicle-before-link locking order.
  PERFORM 1 FROM scc."Vehicle" v WHERE v.id=l.vehicle_id AND v."garageId"=l.garage_id AND v.status='ACTIVE' FOR UPDATE;
  IF NOT FOUND OR NOT scc.driver_invitation_link_owner(l.owner_id,l.vehicle_id,l.period_id,l.garage_id)
   THEN RETURN '{"status":"denied"}'; END IF;
 ELSE RETURN '{"status":"denied"}';
 END IF;
 SELECT * INTO l FROM scc.driver_invitation_link WHERE id=l.id FOR UPDATE;
 IF NOT FOUND OR NOT l.recipient_may_accept THEN RETURN '{"status":"denied"}'; END IF;

 -- Single-use: closed links can only return the existing, still-valid grant for its recipient.
 IF l.closed_at IS NOT NULL THEN
  RETURN scc.vehicle_driver_invitation_link_action(p_subject,p_session,'preview',NULL,NULL,p_token,NULL,NULL,false);
 END IF;
 t:=clock_timestamp();
 IF l.expires_at<=t THEN RETURN '{"status":"denied"}'; END IF;
 -- Do not convert any previously submitted requests, including during a rollback.
 IF EXISTS(SELECT 1 FROM scc.driver_invitation_link_request q WHERE q.link_id=l.id) THEN
  IF EXISTS(SELECT 1 FROM scc.driver_invitation_link_request q WHERE q.link_id=l.id AND q.requester_id=actor) THEN
   RETURN scc.vehicle_driver_invitation_link_action(p_subject,p_session,'preview',NULL,NULL,p_token,NULL,NULL,false);
  END IF;
  RETURN '{"status":"conflict"}';
 END IF;

 IF kind='ORGANIZATION' THEN
  grant_end:=CASE WHEN l.days IS NULL THEN NULL ELSE t+make_interval(days=>l.days) END;
  IF EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant i WHERE i.organization_id=org AND i.vehicle_id=l.vehicle_id
   AND i.period_id=l.period_id AND i.recipient_id=actor AND i.closed_at IS NULL AND (i.ends_at IS NULL OR i.ends_at>t)
   AND (i.accepted_at IS NOT NULL OR i.invite_until>t)) THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.company_vehicle_driver_grant(id,organization_id,vehicle_id,period_id,recipient_id,issued_by,issued_at,invite_until,ends_at,accepted_at)
   VALUES(gen_random_uuid(),org,l.vehicle_id,l.period_id,actor,l.owner_id,t,t+interval '48 hours',grant_end,t) RETURNING id INTO rid;
  INSERT INTO scc.driver_invitation_link_request(link_id,requester_id,requested_at,company_grant_id) VALUES(l.id,actor,t,rid);
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
   VALUES(gen_random_uuid(),actor,'COMPANY_DRIVER_LINK_ACCEPT','CompanyVehicleDriver',rid::text,t,t);
 ELSE
  grant_end:=CASE WHEN l.days IS NULL THEN 'infinity'::timestamptz ELSE t+make_interval(days=>l.days) END;
  IF EXISTS(SELECT 1 FROM scc.b09_personal_drive_invitation i WHERE i.vehicle_id=l.vehicle_id AND i.period_id=l.period_id
    AND i.invitee_id=actor AND i.revoked_at IS NULL AND i.ends_at>t AND i.starts_at<grant_end) THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_personal_drive_invitation(vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at,accepted_at,no_expiry)
   VALUES(l.vehicle_id,l.period_id,l.garage_id,l.owner_id,actor,t,t,grant_end,t,l.days IS NULL) RETURNING id INTO rid;
  INSERT INTO scc.driver_invitation_link_request(link_id,requester_id,requested_at,invitation_id) VALUES(l.id,actor,t,rid);
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
   VALUES(gen_random_uuid(),actor,'PERSONAL_DRIVER_LINK_ACCEPT','PersonalDriveInvitation',rid::text,t,t);
 END IF;
 UPDATE scc.driver_invitation_link SET closed_at=t WHERE id=l.id;
 RETURN jsonb_build_object('status','ready','state','approved','invitationId',rid,'vehicleId',l.vehicle_id,'periodId',l.period_id,
  'endsAt',CASE WHEN l.days IS NULL THEN NULL ELSE grant_end END);
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $direct$;
-- Closed until explicitly enabled and verified. No table grants.
REVOKE ALL ON FUNCTION scc.vehicle_driver_invitation_link_direct_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
