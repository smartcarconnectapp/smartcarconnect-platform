-- B01 function-only Protected Writer. Candidate migration: no data or table grants.
BEGIN;
CREATE OR REPLACE FUNCTION scc.b01_android_enrollment(p_subject uuid,p_session uuid,p_action text,
 p_assignment uuid,p_source uuid,p_proof text,p_device text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 u uuid; a scc."FleetDriverAssignment"%ROWTYPE; src scc."TelemetrySource"%ROWTYPE;
 old scc."TelemetryCredential"%ROWTYPE; t timestamptz(3); lim timestamptz(3);
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('issue','redeem','revoke','list') OR (p_action<>'list' AND p_source IS NULL) OR p_assignment IS NULL THEN
   RETURN '{"status":"invalid"}'; END IF;
 IF p_action IN ('issue','redeem') AND (p_proof IS NULL OR p_proof !~ '^[0-9a-f]{64}$')
    OR p_action='redeem' AND (p_device IS NULL OR p_device !~ '^[0-9a-f]{64}$') THEN
   RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_source IS NOT NULL THEN PERFORM pg_advisory_xact_lock(hashtextextended('scc-b01:'||p_source::text,0)); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=p_assignment FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action IN ('issue','revoke','list') AND NOT EXISTS(
    SELECT 1 FROM scc."FleetMembership" fm JOIN scc."FleetOrganization" org ON org."garageId"=fm."garageId"
    WHERE fm."garageId"=a."garageId" AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE'
      AND fm."revokedAt" IS NULL AND org.status='ACTIVE' FOR SHARE OF fm,org)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='list' THEN
   RETURN jsonb_build_object('status','ready','devices',coalesce((SELECT jsonb_agg(row_to_json(x)) FROM (
     SELECT z.id AS "sourceId",z."enrolledAt",CASE WHEN EXISTS(SELECT 1 FROM scc."TelemetryCredential" c WHERE c."sourceId"=z.id AND c."revokedAt" IS NULL AND c."validUntil">t AND starts_with(c."keyRef",'b01-device:'||p_assignment::text||':')) THEN 'ENROLLED' ELSE 'PENDING' END AS state
     FROM scc."TelemetrySource" z WHERE z."garageId"=a."garageId" AND z."revokedAt" IS NULL
       AND EXISTS(SELECT 1 FROM scc."TelemetryCredential" c WHERE c."sourceId"=z.id AND c."revokedAt" IS NULL AND c."validUntil">t
        AND (starts_with(c."keyRef",'b01-device:'||p_assignment::text||':') OR starts_with(c."keyRef",'b01-pair:'||p_assignment::text||':')))
     ORDER BY z."enrolledAt" DESC,z.id LIMIT 20) x),'[]'::jsonb));
 END IF;
 IF p_action='revoke' THEN
   -- A stale assignment cannot revoke a source outside its original vehicle and tenant.
   UPDATE scc."TelemetrySource" s SET "revokedAt"=greatest(s."enrolledAt",t)
   WHERE s.id=p_source AND s."garageId"=a."garageId" AND s."sourceKind"='PERSONAL_PHONE'
    AND s."revokedAt" IS NULL AND EXISTS(SELECT 1 FROM scc."TelemetryCredential" c WHERE c."sourceId"=s.id AND (starts_with(c."keyRef",'b01-device:'||p_assignment::text||':') OR starts_with(c."keyRef",'b01-pair:'||p_assignment::text||':'))) AND EXISTS(SELECT 1 FROM scc."TelemetryBinding" b
     WHERE b."sourceId"=s.id AND b."vehicleId"=a."vehicleId" AND b."periodId"=a."periodId");
   IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."TelemetryCredential" SET "revokedAt"=greatest("validFrom",t) WHERE "sourceId"=p_source AND "revokedAt" IS NULL;
   UPDATE scc."MobileTrackingSession" SET "revokedAt"=greatest("startsAt",t) WHERE "sourceId"=p_source AND "revokedAt" IS NULL;
   RETURN '{"status":"ready"}';
 END IF;
 IF a."revokedAt" IS NOT NULL OR t<a."startsAt" OR (a."endsAt" IS NOT NULL AND t>=a."endsAt")
    OR NOT EXISTS(SELECT 1 FROM scc."FleetMembership" m
      JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId"
      JOIN scc."AppUser" d ON d.id=m."userId"
      JOIN scc."VehicleOwnershipPeriod" op ON op.id=a."periodId" AND op."vehicleId"=a."vehicleId"
      JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId"
      WHERE m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId" AND m.role='DRIVER'
        AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND d.status='ACTIVE' AND o.status='ACTIVE'
        AND v.status='ACTIVE' AND op."endedAt" IS NULL AND t>=op."startedAt" FOR SHARE OF m,o,d,op,v)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF a."fleetUseId" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."FleetVehicleUse" f
   WHERE f.id=a."fleetUseId" AND f."revokedAt" IS NULL AND t>=f."startsAt"
    AND (f."endsAt" IS NULL OR t<f."endsAt") FOR SHARE)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='issue' THEN
   INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","enrolledById","enrolledAt")
     VALUES(p_source,a."garageId",'PERSONAL_PHONE',u,t);
   INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","fleetUseId","boundById","startsAt","endsAt")
     VALUES(gen_random_uuid(),p_source,a."garageId",'PERSONAL_PHONE',a."vehicleId",a."periodId",a."ownedPeriodGarageId",a."fleetUseId",u,t,a."endsAt");
   lim:=least(a."endsAt",t+interval '10 minutes');
   INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil","createdAt")
     VALUES(gen_random_uuid(),p_source,a."garageId",'PERSONAL_PHONE','b01-pair:'||p_assignment::text||':'||p_proof,t,lim,t);
   RETURN jsonb_build_object('status','ready','validUntil',lim);
 END IF;
 IF u<>a."userId" THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO src FROM scc."TelemetrySource" WHERE id=p_source AND "garageId"=a."garageId"
   AND "sourceKind"='PERSONAL_PHONE' AND "revokedAt" IS NULL FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc."TelemetryBinding" b WHERE b."sourceId"=p_source
   AND b."vehicleId"=a."vehicleId" AND b."periodId"=a."periodId" AND b."fleetUseId" IS NOT DISTINCT FROM a."fleetUseId"
   AND b."revokedAt" IS NULL AND b."startsAt"<=t AND (b."endsAt" IS NULL OR t<b."endsAt"))
 THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO old FROM scc."TelemetryCredential" WHERE "sourceId"=p_source AND "keyRef"='b01-pair:'||p_assignment::text||':'||p_proof
   AND "revokedAt" IS NULL AND t>="validFrom" AND t<"validUntil" FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 UPDATE scc."TelemetryCredential" SET "revokedAt"=t WHERE id=old.id;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-b01-consent:'||u::text||':'||a."garageId"::text,0));
 lim:=least(a."endsAt",t+interval '30 days');
 IF NOT EXISTS(SELECT 1 FROM scc."Consent" WHERE "userId"=u AND purpose='PHASE2_LOCATION_WORK_TIME'
   AND "policyVersion"='b01-candidate-v1:'||a."garageId"::text AND "revokedAt" IS NULL) THEN
   INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt")
    VALUES(gen_random_uuid(),u,'PHASE2_LOCATION_WORK_TIME','b01-candidate-v1:'||a."garageId"::text,t,t);
 END IF;
 INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil","createdAt")
   VALUES(gen_random_uuid(),p_source,a."garageId",'PERSONAL_PHONE','b01-device:'||p_assignment::text||':'||p_device,t,lim,t);
 RETURN jsonb_build_object('status','ready','validUntil',lim);
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $body$;

CREATE OR REPLACE FUNCTION scc.b01_android_work(p_source uuid,p_assignment uuid,p_device text,
 p_action text,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $body$
DECLARE
 t timestamptz(3); a scc."FleetDriverAssignment"%ROWTYPE; b scc."TelemetryBinding"%ROWTYPE;
 src scc."TelemetrySource"%ROWTYPE; cred scc."TelemetryCredential"%ROWTYPE;
 w scc."TrackingWorkWindow"%ROWTYPE; pol scc."TrackingPolicyRevision"%ROWTYPE;
 m scc."MobileTrackingSession"%ROWTYPE; co scc."Consent"%ROWTYPE; old scc."TelemetryObservation"%ROWTYPE;
 op scc."VehicleOwnershipPeriod"%ROWTYPE; u scc."FleetVehicleUse"%ROWTYPE;
 sid uuid; eid uuid; at_time timestamptz(3); cutoff timestamptz(3); expiry timestamptz(3);
 lat numeric; lon numeric; acc numeric; new_id uuid;
 control_rev bigint; last_rev bigint:=0; control_action text; control_sid text; consent_key text;
BEGIN
 IF p_source IS NULL OR p_assignment IS NULL OR p_device IS NULL OR p_device !~ '^[0-9a-f]{64}$'
   OR p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest','rotate','verify','withdraw')
   OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS k
     WHERE NOT ((p_action='start' AND k IN ('sessionId','permission','consent','controlRevision'))
         OR (p_action='permit' AND k='sessionId')
         OR (p_action IN ('stop','withdraw') AND k IN ('sessionId','controlRevision'))
         OR (p_action='rotate' AND k='nextDigest')
         OR (p_action='ingest' AND k IN ('sessionId','eventId','occurredAt','latitude','longitude','accuracyMeters'))))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_action NOT IN ('rotate','verify') THEN
   IF jsonb_typeof(p_payload->'sessionId') IS DISTINCT FROM 'string' OR (p_payload->>'sessionId') !~*
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   THEN RETURN '{"status":"invalid"}'; END IF;
   sid:=(p_payload->>'sessionId')::uuid;
 END IF;
 IF p_action IN ('start','stop','withdraw') THEN
   IF jsonb_typeof(p_payload->'controlRevision') IS DISTINCT FROM 'number'
      OR (p_payload->>'controlRevision') !~ '^[1-9][0-9]{0,14}$'
   THEN RETURN '{"status":"invalid"}'; END IF;
   control_rev:=(p_payload->>'controlRevision')::bigint;
 END IF;
 IF p_action='start' AND (p_payload->'permission' IS DISTINCT FROM 'true'::jsonb
   OR p_payload->'consent' IS DISTINCT FROM 'true'::jsonb)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='ingest' THEN
   IF jsonb_typeof(p_payload->'eventId') IS DISTINCT FROM 'string' OR (p_payload->>'eventId') !~*
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string'
     OR (p_payload->>'occurredAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
     OR jsonb_typeof(p_payload->'latitude') IS DISTINCT FROM 'number'
     OR jsonb_typeof(p_payload->'longitude') IS DISTINCT FROM 'number'
     OR jsonb_typeof(p_payload->'accuracyMeters') IS DISTINCT FROM 'number'
   THEN RETURN '{"status":"invalid"}'; END IF;
   eid:=(p_payload->>'eventId')::uuid; at_time:=(p_payload->>'occurredAt')::timestamptz;
   lat:=(p_payload->>'latitude')::numeric; lon:=(p_payload->>'longitude')::numeric;
   acc:=(p_payload->>'accuracyMeters')::numeric;
   IF lat NOT BETWEEN -90 AND 90 OR lon NOT BETWEEN -180 AND 180 OR acc<=0 OR acc>1000
      OR lat<>round(lat,6) OR lon<>round(lon,6) OR acc<>round(acc,2)
   THEN RETURN '{"status":"invalid"}'; END IF;
 END IF;
 IF p_source IS NOT NULL THEN PERFORM pg_advisory_xact_lock(hashtextextended('scc-b01:'||p_source::text,0)); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 SELECT * INTO src FROM scc."TelemetrySource" WHERE id=p_source AND "sourceKind"='PERSONAL_PHONE'
   AND "enrolledAt"<=t FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO cred FROM scc."TelemetryCredential" WHERE "sourceId"=p_source
   AND "keyRef"='b01-device:'||p_assignment::text||':'||p_device AND t>="validFrom" FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF src."revokedAt" IS NOT NULL OR cred."revokedAt" IS NOT NULL THEN RETURN '{"status":"revoked"}'; END IF;
 IF t>=cred."validUntil" AND (p_action NOT IN ('rotate','stop','withdraw') OR t>=cred."validUntil"+interval '48 hours')
 THEN RETURN '{"status":"expired"}'; END IF;
 SELECT (e."safeMetadata"->>'revision')::bigint,e.action,e."requestId"
   INTO last_rev,control_action,control_sid FROM scc."AuditEvent" e
   WHERE e."entityType"='B01_ANDROID_CONTROL' AND e."entityRef"=p_source::text
   ORDER BY (e."safeMetadata"->>'revision')::bigint DESC LIMIT 1;
 last_rev:=coalesce(last_rev,0);
 IF p_action IN ('start','stop','withdraw') AND (control_rev<last_rev
   OR (control_rev=last_rev AND (control_action IS DISTINCT FROM p_action OR control_sid IS DISTINCT FROM sid::text)))
 THEN RETURN '{"status":"conflict"}'; END IF;
 IF p_action IN ('stop','withdraw') THEN
   -- Commit the fence even for a session that never reached us. This blocks a delayed Start.
   IF control_rev>last_rev THEN
     UPDATE scc."MobileTrackingSession" SET "revokedAt"=greatest("startsAt",t)
      WHERE "sourceId"=p_source AND "driverAssignmentId"=p_assignment AND "revokedAt" IS NULL;
     IF p_action='withdraw' THEN
       PERFORM pg_advisory_xact_lock(hashtextextended('scc-b01-consent:'||(SELECT a3."userId"::text FROM scc."FleetDriverAssignment" a3 WHERE a3.id=p_assignment)||':'||src."garageId"::text,0));
       UPDATE scc."Consent" c SET "revokedAt"=t,"updatedAt"=t
        FROM scc."FleetDriverAssignment" a2
        WHERE a2.id=p_assignment AND a2."garageId"=src."garageId" AND c."userId"=a2."userId"
          AND c.purpose='PHASE2_LOCATION_WORK_TIME' AND c."policyVersion"='b01-candidate-v1:'||src."garageId"::text
          AND c."revokedAt" IS NULL;
     END IF;
     INSERT INTO scc."AuditEvent"(id,action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
       VALUES(gen_random_uuid(),p_action,'B01_ANDROID_CONTROL',p_source::text,t,sid::text,jsonb_build_object('revision',control_rev),t);
   END IF;
   RETURN jsonb_build_object('status','ready','controlRevision',control_rev);
 END IF;
 SELECT * INTO a FROM scc."FleetDriverAssignment" WHERE id=p_assignment AND "garageId"=src."garageId"
   AND "startsAt"<=t AND "revokedAt" IS NULL AND ("endsAt" IS NULL OR t<"endsAt") FOR SHARE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc."FleetMembership" fm
     JOIN scc."AppUser" au ON au.id=fm."userId" JOIN scc."FleetOrganization" org ON org."garageId"=fm."garageId"
     WHERE fm.id=a."membershipId" AND fm."garageId"=a."garageId" AND fm."userId"=a."userId"
     AND fm.status='ACTIVE' AND fm.role='DRIVER' AND fm."revokedAt" IS NULL AND au.status='ACTIVE' AND org.status='ACTIVE'
     FOR SHARE OF fm,au,org)
 THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO b FROM scc."TelemetryBinding" WHERE "sourceId"=p_source AND "garageId"=a."garageId" AND "vehicleId"=a."vehicleId"
    AND "periodId"=a."periodId" AND "fleetUseId" IS NOT DISTINCT FROM a."fleetUseId"
    AND "revokedAt" IS NULL AND "startsAt"<=t AND ("endsAt" IS NULL OR t<"endsAt") FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO op FROM scc."VehicleOwnershipPeriod" WHERE id=b."periodId" AND "vehicleId"=b."vehicleId"
   AND "garageId"=b."ownershipGarageId" AND "startedAt"<=t AND "endedAt" IS NULL FOR SHARE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc."Vehicle" v WHERE v.id=b."vehicleId" AND v.status='ACTIVE'
   AND v."garageId"=op."garageId" FOR SHARE)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF a."fleetUseId" IS NOT NULL THEN
   SELECT * INTO u FROM scc."FleetVehicleUse" WHERE id=a."fleetUseId" AND "revokedAt" IS NULL
     AND "startsAt"<=t AND ("endsAt" IS NULL OR t<"endsAt") FOR SHARE;
   IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 consent_key:='b01-candidate-v1:'||a."garageId"::text;
 IF p_action IN ('verify','rotate') AND NOT EXISTS(
    SELECT 1 FROM scc."Consent" WHERE "userId"=a."userId" AND purpose='PHASE2_LOCATION_WORK_TIME'
      AND "policyVersion"=consent_key AND "revokedAt" IS NULL AND "grantedAt"<=cred."createdAt" FOR SHARE)
 THEN RETURN '{"status":"consent_required"}'; END IF;
 IF p_action='verify' THEN
   RETURN jsonb_build_object('status','ready','validUntil',cred."validUntil",'serverNow',t,'controlRevision',last_rev);
 END IF;
 IF p_action='rotate' THEN
   IF jsonb_typeof(p_payload->'nextDigest') IS DISTINCT FROM 'string' OR (p_payload->>'nextDigest') !~ '^[0-9a-f]{64}$'
    THEN RETURN '{"status":"invalid"}'; END IF;
   UPDATE scc."TelemetryCredential" SET "revokedAt"=greatest("validFrom",t) WHERE id=cred.id;
   cutoff:=least(a."endsAt",b."endsAt",u."endsAt",t+interval '30 days');
   INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil","createdAt")
     VALUES(gen_random_uuid(),p_source,a."garageId",src."sourceKind",'b01-device:'||p_assignment::text||':'||(p_payload->>'nextDigest'),t,cutoff,t);
   RETURN jsonb_build_object('status','ready','validUntil',cutoff);
 END IF;
 SELECT * INTO m FROM scc."MobileTrackingSession" WHERE id=sid AND "sourceId"=p_source AND "driverAssignmentId"=p_assignment FOR UPDATE;
 IF p_action='start' AND ((m.id IS NULL AND control_rev=last_rev) OR (m.id IS NOT NULL AND control_rev<>last_rev))
 THEN RETURN '{"status":"conflict"}'; END IF;
 IF p_action IN ('ingest','permit') OR m.id IS NOT NULL THEN
   IF m.id IS NULL OR m."bindingId"<>b.id OR m."revokedAt" IS NOT NULL OR t>=m."endsAt" THEN
    RETURN '{"status":"denied"}'; END IF;
   SELECT * INTO w FROM scc."TrackingWorkWindow" WHERE id=m."windowId"
     AND "revokedAt" IS NULL AND t>="startsAt" AND t<"endsAt" FOR SHARE;
 ELSE
   -- Ambiguity is denied rather than selecting an arbitrary overlapping work window.
   IF (SELECT count(*) FROM scc."TrackingWorkWindow" x WHERE x."driverAssignmentId"=a.id AND x."revokedAt" IS NULL
     AND t>=x."startsAt" AND t<x."endsAt")<>1 THEN RETURN '{"status":"denied"}'; END IF;
   SELECT * INTO w FROM scc."TrackingWorkWindow" WHERE "driverAssignmentId"=a.id
     AND "revokedAt" IS NULL AND t>="startsAt" AND t<"endsAt" FOR SHARE;
 END IF;
 IF NOT FOUND OR w."driverAssignmentId"<>a.id OR w."garageId"<>src."garageId" THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO pol FROM scc."TrackingPolicyRevision" WHERE id=w."policyId" AND "revokedAt" IS NULL AND t>="effectiveFrom"
    AND ("effectiveUntil" IS NULL OR t<"effectiveUntil") AND "retentionSeconds"<=2678400 FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 cutoff:=least(w."endsAt",a."endsAt",b."endsAt",pol."effectiveUntil",u."endsAt");
 IF p_action='start' AND m.id IS NULL THEN
   SELECT * INTO co FROM scc."Consent" c WHERE c."userId"=a."userId" AND c.purpose='PHASE2_LOCATION_WORK_TIME'
       AND c."policyVersion"='b01-candidate-v1:'||a."garageId"::text
       AND c."revokedAt" IS NULL AND c."grantedAt"<=cred."createdAt" ORDER BY c."grantedAt" DESC,c.id LIMIT 1 FOR SHARE;
   IF NOT FOUND THEN RETURN '{"status":"consent_required"}'; END IF;
   UPDATE scc."MobileTrackingSession" SET "revokedAt"=greatest("startsAt",t)
     WHERE "sourceId"=p_source AND "driverAssignmentId"=p_assignment AND "revokedAt" IS NULL;
   INSERT INTO scc."AuditEvent"(id,action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
     VALUES(gen_random_uuid(),'start','B01_ANDROID_CONTROL',p_source::text,t,sid::text,jsonb_build_object('revision',control_rev),t);
   INSERT INTO scc."MobileTrackingSession"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","windowId","driverAssignmentId","userId","consentId","permissionGrantedAt","startsAt","endsAt")
    VALUES(sid,b.id,p_source,b."garageId",b."sourceKind",b."vehicleId",b."periodId",w.id,a.id,a."userId",co.id,t,t,cutoff)
    RETURNING * INTO m;
 ELSE
   SELECT * INTO co FROM scc."Consent" WHERE id=m."consentId" AND "userId"=a."userId"
     AND purpose='PHASE2_LOCATION_WORK_TIME' AND "policyVersion"='b01-candidate-v1:'||a."garageId"::text
     AND "revokedAt" IS NULL AND "grantedAt"<=cred."createdAt" AND "grantedAt"<=m."startsAt" FOR SHARE;
   IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 cutoff:=least(cutoff,m."endsAt",cred."validUntil");
 IF t>=cutoff THEN RAISE EXCEPTION 'work authority expired' USING ERRCODE='P0101'; END IF;
 IF p_action IN ('start','permit') THEN
   RETURN jsonb_build_object('status','ready','sessionId',sid,'startsAt',m."startsAt",'validUntil',cutoff,
       'serverNow',t,'intervalSeconds',300,'maxDelaySeconds',pol."maxDelaySeconds");
 END IF;
 IF at_time>t OR at_time<m."startsAt" OR at_time<cred."validFrom" OR t>at_time+make_interval(secs=>pol."maxDelaySeconds")
 OR at_time<op."startedAt" OR (u.id IS NOT NULL AND at_time<u."startsAt")
 THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO old FROM scc."TelemetryObservation" WHERE "sourceId"=p_source AND "producerEventId"=eid::text;
 IF FOUND THEN
   IF old."mobileSessionId" IS DISTINCT FROM sid OR old."occurredAt" IS DISTINCT FROM at_time
     OR old.latitude IS DISTINCT FROM lat OR old.longitude IS DISTINCT FROM lon OR old."accuracyMeters" IS DISTINCT FROM acc
   THEN RETURN '{"status":"conflict"}'; END IF;
   IF old."expiresAt"<=t THEN RETURN '{"status":"denied"}'; END IF;
   RETURN jsonb_build_object('status','ready','eventId',eid,'receiptId',old.id,'receivedAt',old."receivedAt",'replayed',true);
 END IF;
 expiry:=at_time+make_interval(secs=>pol."retentionSeconds");
 IF expiry<=t THEN RETURN '{"status":"denied"}'; END IF;
 INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","mobileSessionId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(gen_random_uuid(),b.id,p_source,b."garageId",b."sourceKind",b."vehicleId",b."periodId",cred.id,sid,pol.id,eid::text,at_time,t,expiry,lat,lon,acc)
 RETURNING id INTO new_id;
 RETURN jsonb_build_object('status','ready','eventId',eid,'receiptId',new_id,'receivedAt',t,'replayed',false);
EXCEPTION WHEN unique_violation OR exclusion_violation THEN RETURN '{"status":"conflict"}';
 WHEN check_violation OR foreign_key_violation OR SQLSTATE 'P0101' THEN RETURN '{"status":"denied"}';
 WHEN invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR numeric_value_out_of_range
  THEN RETURN '{"status":"invalid"}';
END $body$;
ALTER FUNCTION scc.b01_android_enrollment(uuid,uuid,text,uuid,uuid,text,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b01_android_work(uuid,uuid,text,text,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b01_android_enrollment(uuid,uuid,text,uuid,uuid,text,text),scc.b01_android_work(uuid,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b01_android_enrollment(uuid,uuid,text,uuid,uuid,text,text),scc.b01_android_work(uuid,uuid,text,text,jsonb) TO scc_app_login;
COMMIT;
