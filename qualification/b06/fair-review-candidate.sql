-- Disposable B06 candidate; not a migration or authorization to publish.
BEGIN;
CREATE TABLE scc."FairRouteReviewEvent"(
 incident_id uuid NOT NULL REFERENCES scc."RouteReviewIncident"(id) ON DELETE RESTRICT,
 version integer NOT NULL CHECK(version BETWEEN 1 AND 100),
 actor_user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 actor_role text NOT NULL CHECK(actor_role IN ('owner','assigned_driver')),
 kind text NOT NULL CHECK(kind IN ('explanation','request_clarification','corrected','resolved','reopened')),
 label text NOT NULL CHECK(label IN ('normal_exception','insufficient_evidence','record_corrected','clarification_needed','new_evidence','other')),
 note text CHECK(length(note)<=500),
 status_after text NOT NULL CHECK(status_after IN ('open','awaiting_context','resolved')),
 created_at timestamptz NOT NULL,
 PRIMARY KEY(incident_id,version)
);
ALTER TABLE scc."FairRouteReviewEvent" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."FairRouteReviewEvent" OWNER TO scc_migration_login;
REVOKE ALL ON TABLE scc."FairRouteReviewEvent" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.b06_route_review_case(p_subject uuid,p_session uuid,p_assignment uuid,p_case uuid,p_action text,p_body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz;
 a scc."FleetDriverAssignment"%ROWTYPE;
 u uuid;
 role_now text;
 incident scc."RouteReviewIncident"%ROWTYPE;
 latest scc."FairRouteReviewEvent"%ROWTYPE;
 items jsonb;
 revision integer;
 state text;
 kind text;
 label text;
 note text;
BEGIN
 IF p_assignment IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-b04:'||p_assignment::text,0));
 t:=clock_timestamp();
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT x.* INTO a FROM scc."FleetDriverAssignment" x
 LEFT JOIN scc."FleetMembership" m ON m."garageId"=x."garageId" AND m."userId"=u
   AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 JOIN scc."FleetOrganization" org ON org."garageId"=x."garageId" AND org.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=x."periodId" AND op."vehicleId"=x."vehicleId"
   AND op."garageId"=x."ownedPeriodGarageId" AND op."startedAt"<=t AND op."endedAt" IS NULL
 JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."FleetMembership" dm ON dm.id=x."membershipId" AND dm."garageId"=x."garageId"
   AND dm."userId"=x."userId" AND dm.role='DRIVER' AND dm.status='ACTIVE' AND dm."revokedAt" IS NULL
 JOIN scc."AppUser" d ON d.id=x."userId" AND d.status='ACTIVE'
 WHERE x.id=p_assignment AND (m.id IS NOT NULL OR x."userId"=u) AND x."revokedAt" IS NULL AND x."startsAt"<=t
  AND (x."endsAt" IS NULL OR t<x."endsAt")
  AND (x."fleetUseId" IS NULL OR EXISTS (
    SELECT FROM scc."FleetVehicleUse" f WHERE f.id=x."fleetUseId" AND f."garageId"=x."garageId"
      AND f."vehicleId"=x."vehicleId" AND f."periodId"=x."periodId" AND f."revokedAt" IS NULL
      AND f."startsAt"<=t AND (f."endsAt" IS NULL OR t<f."endsAt")));
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 role_now:=CASE WHEN a."userId"=u THEN 'assigned_driver' ELSE 'owner' END;
 IF p_action IS NULL OR p_action NOT IN ('list','read','append') OR jsonb_typeof(p_body) IS DISTINCT FROM 'object'
   THEN RETURN '{"status":"invalid"}'; END IF;
 -- No case detail is visible after consent withdrawal or assignment/tenant revocation.
 IF NOT EXISTS (SELECT FROM scc."Consent" c WHERE c."userId"=a."userId" AND c.purpose='PHASE2_LOCATION_WORK_TIME'
    AND c."policyVersion"='b01-candidate-v1:'||a."garageId"::text AND c."revokedAt" IS NULL)
   THEN RETURN '{"status":"ready","items":[]}'; END IF;
 IF p_action='list' THEN
   SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z."openedAt" DESC,z.id),'[]'::jsonb) INTO items FROM (
     SELECT x.id,x.opened_at AS "openedAt",coalesce((SELECT e.status_after FROM scc."FairRouteReviewEvent" e
       WHERE e.incident_id=x.id ORDER BY e.version DESC LIMIT 1),'open') AS status
     FROM scc."RouteReviewIncident" x JOIN scc."RouteReviewProfile" p ON p.id=x.profile_id AND p.assignment_id=a.id
     WHERE x.expires_at>t ORDER BY x.opened_at DESC,x.id LIMIT 30
   ) z;
   RETURN jsonb_build_object('status','ready','items',items);
 END IF;
 SELECT x.* INTO incident FROM scc."RouteReviewIncident" x
 JOIN scc."RouteReviewProfile" p ON p.id=x.profile_id AND p.assignment_id=a.id
 WHERE x.id=p_case AND x.expires_at>t FOR SHARE OF x;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO latest FROM scc."FairRouteReviewEvent" WHERE incident_id=incident.id ORDER BY version DESC LIMIT 1;
 revision:=coalesce(latest.version,0);
 state:=coalesce(latest.status_after,'open');
 IF p_action='read' THEN
   SELECT coalesce(jsonb_agg(jsonb_build_object('version',e.version,'role',e.actor_role,'kind',e.kind,'label',e.label,
    'note',e.note,'at',e.created_at,'result',e.status_after) ORDER BY e.version),'[]'::jsonb) INTO items
    FROM scc."FairRouteReviewEvent" e WHERE e.incident_id=incident.id;
   RETURN jsonb_build_object('status','ready','revision',revision,'caseState',state,'expiresAt',incident.expires_at,'items',items);
 END IF;
 IF p_body-ARRAY['expectedVersion','kind','label','note']<>'{}'::jsonb
 OR jsonb_typeof(p_body->'expectedVersion') IS DISTINCT FROM 'number'
 OR coalesce(p_body->>'expectedVersion','') !~ '^[0-9]{1,3}$' THEN RETURN '{"status":"invalid"}'; END IF;
 IF (p_body->>'expectedVersion')::integer<>revision OR revision>=100 THEN RETURN '{"status":"conflict"}'; END IF;
 kind:=p_body->>'kind'; label:=p_body->>'label'; note:=nullif(btrim(p_body->>'note'),'');
 IF role_now='assigned_driver' AND kind IS DISTINCT FROM 'explanation' THEN RETURN '{"status":"denied"}'; END IF;
 IF kind IS NULL OR label IS NULL OR NOT (CASE kind
  WHEN 'explanation' THEN label IN ('normal_exception','insufficient_evidence','other')
  WHEN 'request_clarification' THEN label IN ('clarification_needed','insufficient_evidence')
  WHEN 'corrected' THEN label='record_corrected' AND note IS NOT NULL
  WHEN 'resolved' THEN label IN ('normal_exception','insufficient_evidence','record_corrected','other')
  WHEN 'reopened' THEN label IN ('clarification_needed','new_evidence','other')
  ELSE false END)
  OR (p_body ? 'note' AND jsonb_typeof(p_body->'note') NOT IN ('string','null'))
  OR length(note)>500 OR note ~ '[[:cntrl:]]' THEN RETURN '{"status":"invalid"}'; END IF;
 IF (kind='reopened') IS DISTINCT FROM (state='resolved') THEN RETURN '{"status":"conflict"}'; END IF;
 state:=CASE kind WHEN 'resolved' THEN 'resolved' WHEN 'request_clarification' THEN 'awaiting_context' ELSE 'open' END;
 INSERT INTO scc."FairRouteReviewEvent"(incident_id,version,actor_user_id,actor_role,kind,label,note,status_after,created_at)
 VALUES(incident.id,revision+1,u,role_now,kind,label,note,state,t);
 RETURN jsonb_build_object('status','ready','revision',revision+1,'caseState',state);
END $body$;
ALTER FUNCTION scc.b06_route_review_case(uuid,uuid,uuid,uuid,text,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b06_route_review_case(uuid,uuid,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b06_route_review_case(uuid,uuid,uuid,uuid,text,jsonb) TO scc_app_login;
CREATE FUNCTION scc.b06_driver_assignment(p_subject uuid,p_session uuid,p_org uuid,p_vehicle uuid,p_period uuid)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$
 SELECT CASE WHEN count(*)=1 THEN (array_agg(q.id))[1] END FROM (
  SELECT a.id FROM scc."FleetDriverAssignment" a
  JOIN scc."FleetOrganization" org ON org."garageId"=a."garageId" AND org.id=p_org AND org.status='ACTIVE'
  JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId"
    AND m."userId"=a."userId" AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  JOIN scc."AppUser" u ON u.id=m."userId" AND u."authSubject"=p_subject AND u.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=a."vehicleId" AND v."garageId"=a."garageId" AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" op ON op.id=a."periodId" AND op."vehicleId"=a."vehicleId" AND op."garageId"=a."garageId"
    AND op."endedAt" IS NULL AND op."startedAt"<=statement_timestamp()
  WHERE coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
    AND a."vehicleId"=p_vehicle AND a."periodId"=p_period AND a."revokedAt" IS NULL AND a."fleetUseId" IS NULL
    AND a."startsAt"<=statement_timestamp() AND (a."endsAt" IS NULL OR statement_timestamp()<a."endsAt")
  LIMIT 2
 ) q
$f$;
ALTER FUNCTION scc.b06_driver_assignment(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b06_driver_assignment(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b06_driver_assignment(uuid,uuid,uuid,uuid,uuid) TO scc_app_login;

COMMIT;