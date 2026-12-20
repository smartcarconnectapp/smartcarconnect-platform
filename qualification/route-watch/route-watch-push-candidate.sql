-- Requires the route-watch candidate, and a separate owner decision before runtime grants.
BEGIN;
ALTER TABLE scc.route_watch_incident ADD COLUMN detected_at timestamptz NOT NULL DEFAULT clock_timestamp();
CREATE INDEX route_watch_incident_detected ON scc.route_watch_incident(detected_at DESC);
CREATE TABLE scc.route_watch_subscription (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 subject uuid NOT NULL, session_id uuid NOT NULL,
 endpoint text NOT NULL UNIQUE CHECK (length(endpoint) BETWEEN 15 AND 2048),
 opted_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX route_watch_subscription_subject ON scc.route_watch_subscription(subject);
CREATE TABLE scc.route_watch_delivery (
 incident uuid REFERENCES scc.route_watch_incident(id) ON DELETE CASCADE,
 subscription uuid REFERENCES scc.route_watch_subscription(id) ON DELETE CASCADE,
 ticket uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 attempt smallint NOT NULL CHECK (attempt BETWEEN 1 AND 3),
 state text NOT NULL CHECK (state IN ('leased','retry','accepted','rejected')),
 due timestamptz NOT NULL,
 PRIMARY KEY (incident,subscription)
);
ALTER TABLE scc.route_watch_subscription ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.route_watch_delivery ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.route_watch_subscription,scc.route_watch_delivery FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE VIEW scc.route_watch_push_context AS
 SELECT i.id incident,i.opened_at,i.detected_at,sh."startedAt" share_start,sh."vehicleId" vehicle,sh."periodId" period,
  CASE g.kind WHEN 'PERSONAL' THEN 'PERSONAL' ELSE 'COMPANY' END AS kind,
  coalesce(f.id,g.id) scope,
  coalesce(nullif(trim(v.nickname),''),nullif(trim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'') AS label
 FROM scc.route_watch_incident i JOIN scc.route_watch_consent c ON c.share_id=i.share_id
 JOIN scc."PersonalLocationShare" sh ON sh.id=i.share_id
 JOIN scc."Garage" g ON g.id=sh."garageId"
 JOIN scc."Vehicle" v ON v.id=sh."vehicleId"
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND g.kind='ORGANIZATION' AND f.status='ACTIVE'
 WHERE sh."stoppedAt" IS NULL AND sh."endsAt">statement_timestamp() AND c.expires_at>statement_timestamp()
 AND (g.kind='PERSONAL' OR f.id IS NOT NULL);
REVOKE ALL ON scc.route_watch_push_context FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_authorized(p_sub uuid,p_session uuid,x scc.route_watch_push_context)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT coalesce(a->>'status'='ready' AND a->>'sharingState'='sharing'
   AND (a->>'startedAt')::timestamptz=x.share_start,false)
 FROM (SELECT CASE x.kind WHEN 'PERSONAL' THEN scc.b09_personal_owner_guest_location(p_sub,p_session,x.vehicle,x.period,x.scope)
 ELSE scc.b09_company_owner_location(p_sub,p_session,x.vehicle,x.period,x.scope) END a) q;
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_authorized(uuid,uuid,scc.route_watch_push_context) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_owner(p_sub uuid,p_session uuid,p_action text,p_endpoint text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE has_owner boolean; existing boolean;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_sub,p_session),false)
   OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE "authSubject"=p_sub AND status='ACTIVE')
  THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='revoke' THEN
  DELETE FROM scc.route_watch_subscription WHERE endpoint=p_endpoint AND subject=p_sub;
  RETURN '{"status":"ready","registered":false}';
 END IF;
 SELECT EXISTS(
  SELECT 1 FROM scc."AppUser" u JOIN scc."GarageMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   JOIN scc."Garage" g ON g.id=m."garageId" AND g.kind='PERSONAL'
   JOIN scc."Vehicle" v ON v."garageId"=g.id AND v.status='ACTIVE'
   WHERE u."authSubject"=p_sub
  UNION ALL
  SELECT 1 FROM scc."AppUser" u JOIN scc."FleetMembership" m ON m."userId"=u.id
   AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
   JOIN scc."FleetOrganization" f ON f."garageId"=m."garageId" AND f.status='ACTIVE'
   JOIN scc."Vehicle" v ON v."garageId"=f."garageId" AND v.status='ACTIVE'
   WHERE u."authSubject"=p_sub) INTO has_owner;
 IF NOT has_owner THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='inbox' THEN
  RETURN jsonb_build_object('status','ready','events',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',x.incident,'openedAt',x.opened_at,'vehicleId',x.vehicle,
     'periodId',x.period,'scopeId',x.scope,'kind',x.kind,'label',left(x.label,100)) ORDER BY x.detected_at DESC)
   FROM (SELECT * FROM scc.route_watch_push_context c
    WHERE c.detected_at>statement_timestamp()-interval '24 hours' AND scc.route_watch_push_authorized(p_sub,p_session,c)
    ORDER BY c.detected_at DESC LIMIT 20) x),'[]'::jsonb));
 END IF;
 IF p_action='register' THEN
  -- Serialize per account to bound active installations. Never transfer an endpoint to another account.
  PERFORM 1 FROM scc."AppUser" WHERE "authSubject"=p_sub FOR UPDATE;
  IF p_endpoint IS NULL OR p_endpoint !~ '^https://' THEN RETURN '{"status":"invalid"}'; END IF;
  IF NOT EXISTS(SELECT 1 FROM scc.route_watch_subscription WHERE subject=p_sub AND endpoint=p_endpoint)
    AND (SELECT count(*) FROM scc.route_watch_subscription WHERE subject=p_sub)>=8
  THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.route_watch_subscription(subject,session_id,endpoint) VALUES(p_sub,p_session,p_endpoint)
   ON CONFLICT(endpoint) DO UPDATE SET session_id=excluded.session_id,
   opted_at=CASE WHEN scc.route_watch_subscription.session_id=excluded.session_id THEN scc.route_watch_subscription.opted_at ELSE clock_timestamp() END
   WHERE scc.route_watch_subscription.subject=excluded.subject;
  IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
 ELSIF p_action IS DISTINCT FROM 'status' THEN RETURN '{"status":"invalid"}';
 END IF;
 SELECT EXISTS(SELECT 1 FROM scc.route_watch_subscription WHERE subject=p_sub AND endpoint=p_endpoint
   AND coalesce(scc_auth_private.is_live_session(subject,session_id),false)) INTO existing;
 RETURN jsonb_build_object('status','ready','registered',existing);
END $f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_owner(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_claim() RETURNS TABLE(ticket uuid,endpoint text)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$
 WITH eligible AS MATERIALIZED (
 SELECT x.incident,b.id subscription
 FROM scc.route_watch_push_context x
 JOIN scc.route_watch_subscription b ON b.opted_at<=x.detected_at
 LEFT JOIN scc.route_watch_delivery d ON d.incident=x.incident AND d.subscription=b.id
 WHERE x.detected_at>statement_timestamp()-interval '5 minutes'
 AND (d.incident IS NULL OR (d.state IN ('leased','retry') AND d.attempt<3 AND d.due<=statement_timestamp()))
 AND scc.route_watch_push_authorized(b.subject,b.session_id,x)
 ORDER BY x.detected_at,b.id LIMIT 10
 ), claimed AS (
 INSERT INTO scc.route_watch_delivery AS d(incident,subscription,attempt,state,due)
 SELECT e.incident,e.subscription,1,'leased',statement_timestamp()+interval '45 seconds' FROM eligible e
 ON CONFLICT ON CONSTRAINT route_watch_delivery_pkey DO UPDATE SET ticket=gen_random_uuid(),attempt=d.attempt+1,state='leased',
 due=statement_timestamp()+interval '45 seconds'
 WHERE d.state IN ('leased','retry') AND d.attempt<3 AND d.due<=statement_timestamp()
 RETURNING d.ticket,d.subscription
 )
 SELECT c.ticket,b.endpoint FROM claimed c JOIN scc.route_watch_subscription b ON b.id=c.subscription;
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_claim() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_recheck(p_ticket uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT b.endpoint FROM scc.route_watch_delivery d JOIN scc.route_watch_subscription b ON b.id=d.subscription
 JOIN scc.route_watch_push_context x ON x.incident=d.incident
 WHERE d.ticket=p_ticket AND d.state='leased' AND d.due>statement_timestamp() AND b.opted_at<=x.detected_at
 AND x.detected_at>statement_timestamp()-interval '5 minutes'
 AND scc.route_watch_push_authorized(b.subject,b.session_id,x);
$f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_recheck(uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.route_watch_push_finish(p_ticket uuid,p_state text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN
 IF p_state='expired' THEN
  DELETE FROM scc.route_watch_subscription b USING scc.route_watch_delivery d
   WHERE d.ticket=p_ticket AND d.subscription=b.id AND d.state='leased' AND d.due>statement_timestamp();
 ELSIF p_state IN ('accepted','retry','rejected') THEN
  UPDATE scc.route_watch_delivery SET state=p_state,due=statement_timestamp()+interval '30 seconds'
   WHERE ticket=p_ticket AND state='leased' AND due>statement_timestamp();
 END IF;
END $f$;
REVOKE ALL ON FUNCTION scc.route_watch_push_finish(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
