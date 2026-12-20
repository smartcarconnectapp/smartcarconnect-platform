-- Candidate for disposable PostgreSQL. No writes, no new grants on source tables.
BEGIN;
CREATE FUNCTION scc.b07_owner_answer(p_subject uuid,p_session uuid,p_assignment uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz;
 route_read jsonb;
 visible jsonb;
 routing jsonb;
 reviewed jsonb;
 cases jsonb;
 cost jsonb;
 a scc."FleetDriverAssignment"%ROWTYPE;
 start_day timestamptz;
 stopped boolean := false;
BEGIN
 route_read:=scc.b04_route_review(p_subject,p_session,p_assignment,'read','{}'::jsonb);
 IF route_read->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=p_assignment;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 visible:=scc.b02_android_visibility(p_subject,p_session,p_assignment);
 IF visible->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}'; END IF;
 IF visible->>'authority'='inactive' THEN
   -- No consent, no device, expired window or stale data is not proof of an explicit Stop.
   SELECT coalesce((SELECT e.action='stop' FROM scc."AuditEvent" e
     JOIN scc."TelemetryBinding" b ON e."entityRef"=b."sourceId"::text
     JOIN scc."TelemetrySource" src ON src.id=b."sourceId" AND src."revokedAt" IS NULL
     JOIN scc."MobileTrackingSession" ms ON ms."bindingId"=b.id AND ms."driverAssignmentId"=a.id
     JOIN scc."Consent" c ON c.id=ms."consentId" AND c."userId"=a."userId" AND c."revokedAt" IS NULL
     WHERE e."entityType"='B01_ANDROID_CONTROL' AND e."requestId"=ms.id::text AND e."occurredAt">t-interval '24 hours'
       AND b."garageId"=a."garageId" AND b."vehicleId"=a."vehicleId" AND b."periodId"=a."periodId"
       AND b."revokedAt" IS NULL AND (b."endsAt" IS NULL OR t<b."endsAt")
       AND EXISTS(SELECT FROM scc."TelemetryCredential" cr WHERE cr."sourceId"=src.id AND cr."revokedAt" IS NULL
         AND cr."validFrom"<=t AND cr."validUntil">t AND starts_with(cr."keyRef",'b01-device:'||a.id::text||':'))
     ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 1),false) INTO stopped;
 END IF;
 routing:=CASE WHEN route_read->>'mode'='routine' AND visible->>'authority'='active'
   THEN scc.b04_route_review(p_subject,p_session,p_assignment,'inputs','{}'::jsonb) ELSE NULL END;
 reviewed:=scc.b06_route_review_case(p_subject,p_session,p_assignment,NULL,'list','{}'::jsonb);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',i.id,'state',r.item->>'status',
     'observedAtMs',floor(extract(epoch FROM i.opened_at)*1000)::bigint,
     'validUntilMs',floor(extract(epoch FROM i.expires_at)*1000)::bigint)
    ORDER BY i.opened_at DESC),'[]'::jsonb) INTO cases
 FROM jsonb_array_elements(coalesce(reviewed->'items','[]'::jsonb)) r(item)
 JOIN scc."RouteReviewIncident" i ON i.id=(r.item->>'id')::uuid
 JOIN scc."RouteReviewProfile" p ON p.id=i.profile_id AND p.assignment_id=a.id
 WHERE i.expires_at>t;
 start_day:=date_trunc('day',t AT TIME ZONE 'Asia/Bangkok') AT TIME ZONE 'Asia/Bangkok';
 IF t>start_day THEN cost:=scc.b05_vehicle_cost(p_subject,p_session,p_assignment,start_day,t); END IF;
 IF cost->>'status'='ready' THEN
   cost:=jsonb_build_object('periodFromMs',floor(extract(epoch FROM start_day)*1000)::bigint,
     'periodToMs',floor(extract(epoch FROM t)*1000)::bigint,
     'verifiedCash',jsonb_array_length(cost->'cash')>0,'completeDistance',coalesce((cost->>'verifiedMeters')::numeric>0,false));
 ELSE cost:=NULL; END IF;
 -- Raw positioning inputs are confined to the private app RPC. HTTP returns status/attention only.
 RETURN jsonb_build_object('status','ready','serverNow',t,'visible',visible,'stopped',stopped,
    'mode',route_read->>'mode','routing',routing,'cases',cases,'cost',cost);
END $body$;
ALTER FUNCTION scc.b07_owner_answer(uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b07_owner_answer(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b07_owner_answer(uuid,uuid,uuid) TO scc_app_login;
COMMIT;