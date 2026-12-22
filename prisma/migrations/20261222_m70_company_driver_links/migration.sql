-- M70: same invitation links; company grants remain the sole company entitlement.
BEGIN;
ALTER TABLE scc.driver_invitation_link_request ADD COLUMN company_grant_id uuid UNIQUE REFERENCES scc.company_vehicle_driver_grant(id) ON DELETE RESTRICT,
 ADD CONSTRAINT driver_link_one_grant CHECK (num_nonnulls(invitation_id,company_grant_id)<=1);
CREATE FUNCTION scc.company_driver_link_org(p_actor uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE org uuid; t timestamptz;
BEGIN
 SELECT f.id INTO org FROM scc."FleetOrganization" f WHERE f."garageId"=p_garage AND f.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 PERFORM 1 FROM scc."FleetMembership" m
 JOIN scc."AppUser" u ON u.id=m."userId" AND u.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=m."garageId" AND g.kind='ORGANIZATION'
 JOIN scc."Vehicle" v ON v."garageId"=g.id AND v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" o ON o."garageId"=g.id AND o."vehicleId"=v.id AND o.id=p_period AND o."startedAt"<=t AND o."endedAt" IS NULL
 WHERE m."garageId"=p_garage AND m."userId"=p_actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 FOR SHARE OF m,u,g,v,o;
 RETURN CASE WHEN FOUND THEN org END;
END $$;
CREATE FUNCTION scc.company_driver_invitation_link_action(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_token uuid,p_request uuid,p_days integer,p_pilot boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid; garage uuid; token uuid; l scc.driver_invitation_link%ROWTYPE; q scc.driver_invitation_link_request%ROWTYPE;
 g scc.company_vehicle_driver_grant%ROWTYPE; t timestamptz; rid uuid; eligible boolean; grant_end timestamptz; org uuid;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action IN ('list','create','close','approve','revoke') THEN
  SELECT "garageId" INTO garage FROM scc."Vehicle" WHERE id=p_vehicle;
  org:=scc.company_driver_link_org(actor,p_vehicle,p_period,garage);
  IF org IS NULL OR p_pilot IS DISTINCT FROM false THEN RETURN '{"status":"denied"}'; END IF;
  IF p_action='list' THEN
   RETURN jsonb_build_object('status','ready','open',EXISTS (SELECT 1 FROM scc.driver_invitation_link w
    WHERE w.owner_id=actor AND w.vehicle_id=p_vehicle AND w.period_id=p_period AND w.closed_at IS NULL AND w.expires_at>t),
    'requests',coalesce((SELECT jsonb_agg(to_jsonb(y)) FROM (SELECT r.id AS "requestId",
      coalesce(nullif(left(btrim(u."displayName"),120),''),'บัญชี SmartCarConnect') AS name,
      right(u.id::text,8) AS suffix, w.days AS days, CASE WHEN i.id IS NULL THEN 'pending' ELSE 'approved' END AS state
    FROM scc.driver_invitation_link w JOIN scc.driver_invitation_link_request r ON r.link_id=w.id
    JOIN scc."AppUser" u ON u.id=r.requester_id AND u.status='ACTIVE'
    LEFT JOIN scc.company_vehicle_driver_grant i ON i.id=r.company_grant_id
    WHERE w.owner_id=actor AND w.vehicle_id=p_vehicle AND w.period_id=p_period
     AND ((w.closed_at IS NULL AND w.expires_at>t AND r.company_grant_id IS NULL) OR (i.id IS NOT NULL AND i.closed_at IS NULL AND (i.ends_at IS NULL OR i.ends_at>t)))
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
   IF q.company_grant_id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc.company_vehicle_driver_grant SET closed_at=t WHERE id=q.company_grant_id AND organization_id=org AND closed_at IS NULL;
   IF FOUND THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
    VALUES(gen_random_uuid(),actor,'COMPANY_DRIVER_LINK_REVOKE','CompanyVehicleDriver',q.company_grant_id::text,t,t); END IF;
   RETURN '{"status":"ready"}';
  END IF;
  IF q.company_grant_id IS NOT NULL THEN
   RETURN CASE WHEN EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant i WHERE i.id=q.company_grant_id AND i.closed_at IS NULL AND (i.ends_at IS NULL OR i.ends_at>t))
    THEN '{"status":"ready"}'::jsonb ELSE '{"status":"denied"}'::jsonb END;
  END IF;
  IF l.closed_at IS NOT NULL OR l.expires_at<=t OR NOT EXISTS(SELECT 1 FROM scc."AppUser" u WHERE u.id=q.requester_id AND u.status='ACTIVE')
   THEN RETURN '{"status":"denied"}'; END IF;
  grant_end:=CASE WHEN l.days IS NULL THEN NULL ELSE t+make_interval(days=>l.days) END;
  IF EXISTS (SELECT 1 FROM scc.company_vehicle_driver_grant i
   WHERE i.organization_id=org AND i.vehicle_id=p_vehicle AND i.period_id=p_period AND i.recipient_id=q.requester_id
    AND i.closed_at IS NULL AND (i.ends_at IS NULL OR i.ends_at>t)
    AND (i.accepted_at IS NOT NULL OR i.invite_until>t))
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.company_vehicle_driver_grant(id,organization_id,vehicle_id,period_id,recipient_id,issued_by,issued_at,invite_until,ends_at,accepted_at)
   VALUES(gen_random_uuid(),org,p_vehicle,p_period,q.requester_id,actor,t,t+interval '48 hours',grant_end,t) RETURNING id INTO rid;
  UPDATE scc.driver_invitation_link_request SET company_grant_id=rid WHERE id=q.id;
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt")
   VALUES(gen_random_uuid(),actor,'COMPANY_DRIVER_LINK_APPROVE','CompanyVehicleDriver',rid::text,t,t);
  UPDATE scc.driver_invitation_link SET closed_at=t WHERE id=l.id;
  RETURN '{"status":"ready"}';
 END IF;

 IF p_action IS NULL OR p_action NOT IN ('preview','request') OR p_token IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT * INTO l FROM scc.driver_invitation_link WHERE token_hash=sha256(convert_to(p_token::text,'UTF8'));
 IF NOT FOUND OR l.owner_id=actor OR p_pilot IS DISTINCT FROM false THEN RETURN '{"status":"denied"}'; END IF;
 org:=scc.company_driver_link_org(l.owner_id,l.vehicle_id,l.period_id,l.garage_id);
 IF org IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO l FROM scc.driver_invitation_link WHERE id=l.id FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO q FROM scc.driver_invitation_link_request WHERE link_id=l.id AND requester_id=actor;
 IF q.company_grant_id IS NOT NULL THEN
  SELECT * INTO g FROM scc.company_vehicle_driver_grant WHERE id=q.company_grant_id AND closed_at IS NULL AND accepted_at IS NOT NULL AND (ends_at IS NULL OR ends_at>clock_timestamp()) AND recipient_id=actor AND organization_id=org;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  RETURN jsonb_build_object('status','ready','state','approved','invitationId',g.id,'vehicleId',g.vehicle_id,'periodId',g.period_id,'endsAt',g.ends_at,'organizationId',org,'kind','COMPANY');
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


CREATE FUNCTION scc.vehicle_driver_invitation_link_action(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_token uuid,p_request uuid,p_days int,p_pilot boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE k text;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action IN ('preview','request') THEN
   SELECT g.kind::text INTO k FROM scc.driver_invitation_link w JOIN scc."Garage" g ON g.id=w.garage_id
   WHERE w.token_hash=sha256(convert_to(p_token::text,'UTF8'));
 ELSE
   SELECT g.kind::text INTO k FROM scc."Vehicle" v JOIN scc."Garage" g ON g.id=v."garageId" WHERE v.id=p_vehicle;
 END IF;
 IF k='ORGANIZATION' THEN
   RETURN scc.company_driver_invitation_link_action(p_subject,p_session,p_action,p_vehicle,p_period,p_token,p_request,p_days,p_pilot);
 END IF;
 RETURN scc.driver_invitation_link_action(p_subject,p_session,p_action,p_vehicle,p_period,p_token,p_request,p_days,p_pilot);
END $$;
REVOKE ALL ON FUNCTION scc.company_driver_link_org(uuid,uuid,uuid,uuid),
 scc.company_driver_invitation_link_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean),
 scc.vehicle_driver_invitation_link_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_driver_invitation_link_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean) TO scc_app_login;
COMMIT;
