-- B00 architecture rehearsal ONLY. Temporary contracts, synthetic coordinates, no production writer.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr() IS DISTINCT FROM inet '127.0.0.1' OR inet_server_port()<>55432 OR current_user<>'scc' THEN RAISE EXCEPTION 'not isolated B00 fixture'; END IF;
 IF EXISTS(SELECT 1 FROM scc."TelemetryObservation") THEN RAISE EXCEPTION 'expected empty fixture'; END IF;
END $$;
CREATE TEMP TABLE cycle_contract(
 id uuid PRIMARY KEY, garage_id uuid NOT NULL, start_at timestamptz NOT NULL, end_at timestamptz NOT NULL,
 deadline timestamptz NOT NULL, policy_revision integer NOT NULL, zone text NOT NULL,
 frozen_sha text, choice text NOT NULL CHECK(choice IN ('NONE','ARCHIVE','DISCARD')),
 archive_sha text, receipt_confirmed boolean NOT NULL DEFAULT false, confirmed_by uuid,
 state text NOT NULL DEFAULT 'OPEN' CHECK(state IN ('OPEN','CLEARED','PARTIAL_HOLD')),
 CHECK(start_at<end_at AND end_at<deadline), UNIQUE(garage_id,start_at,end_at)
);
CREATE TEMP TABLE notice_contract(cycle_id uuid REFERENCES cycle_contract(id), ordinal int CHECK(ordinal BETWEEN 1 AND 3), delivered_at timestamptz, deadline timestamptz NOT NULL, PRIMARY KEY(cycle_id,ordinal));
CREATE TEMP TABLE hold_contract(garage_id uuid, observation_id uuid, PRIMARY KEY(garage_id,observation_id));
CREATE TEMP TABLE evidence_contract(garage_id uuid, observation_id uuid, observed_at timestamptz, source_kind text, latitude numeric, longitude numeric, reason text, PRIMARY KEY(garage_id,observation_id));
CREATE TEMP TABLE purge_receipt(cycle_id uuid PRIMARY KEY REFERENCES cycle_contract(id), mode text, executed_at timestamptz, removed bigint, held bigint, snapshot_sha text);
CREATE FUNCTION pg_temp.archive_payload(p_cycle uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER AS $$
 SELECT COALESCE(jsonb_agg(jsonb_build_object('id',o.id,'vehicleId',o."vehicleId",'periodId',o."periodId",'sourceId',o."sourceId",'sourceKind',o."sourceKind",'observedAt',o."occurredAt",'receivedAt',o."receivedAt",'latitude',o.latitude,'longitude',o.longitude,'accuracyMeters',o."accuracyMeters",'speedMps',o."speedMps",'headingDegrees',o."headingDegrees") ORDER BY o."occurredAt",o.id),'[]'::jsonb)
 FROM scc."TelemetryObservation" o JOIN pg_temp.cycle_contract c ON c.id=p_cycle AND o."garageId"=c.garage_id AND o."occurredAt">=c.start_at AND o."occurredAt"<c.end_at
$$;
CREATE FUNCTION pg_temp.archive_sha(p_cycle uuid) RETURNS text LANGUAGE sql STABLE SECURITY INVOKER AS $$
 SELECT encode(sha256(convert_to(pg_temp.archive_payload(p_cycle)::text,'UTF8')),'hex')
$$;
-- Test-only policy executor. p_now is a virtual clock, never a caller-controlled production clock.
CREATE FUNCTION pg_temp.rehearse_clear(p_cycle uuid,p_actor uuid,p_now timestamptz,p_mode text) RETURNS text LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE c pg_temp.cycle_contract%ROWTYPE; n bigint; h bigint;
BEGIN
 SELECT * INTO STRICT c FROM pg_temp.cycle_contract WHERE id=p_cycle FOR UPDATE;
 IF p_mode NOT IN ('MANUAL','SCHEDULED') THEN RETURN 'DENY_MODE'; END IF;
 IF p_mode='MANUAL' AND NOT EXISTS(SELECT 1 FROM scc."FleetMembership" fm WHERE fm."garageId"=c.garage_id AND fm."userId"=p_actor AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL) THEN RETURN 'DENY_AUTHORITY'; END IF;
 IF p_mode='SCHEDULED' AND p_actor IS NOT NULL THEN RETURN 'DENY_MODE'; END IF;
 IF c.state<>'OPEN' THEN RETURN 'ALREADY_PROCESSED'; END IF;
 IF p_now<c.end_at THEN RETURN 'DENY_OPEN_CYCLE'; END IF;
 IF c.frozen_sha IS NULL OR c.frozen_sha<>pg_temp.archive_sha(c.id) THEN RETURN 'DENY_SNAPSHOT_CHANGED'; END IF;
 IF c.choice='ARCHIVE' AND (NOT c.receipt_confirmed OR c.archive_sha IS DISTINCT FROM c.frozen_sha) THEN RETURN 'DENY_ARCHIVE_RECEIPT'; END IF;
 IF p_mode='MANUAL' THEN
  IF c.choice='NONE' OR c.confirmed_by IS DISTINCT FROM p_actor THEN RETURN 'DENY_CONFIRMATION'; END IF;
 ELSE
  IF p_now<c.deadline THEN RETURN 'DENY_EARLY'; END IF;
  IF (SELECT count(*) FROM pg_temp.notice_contract z WHERE z.cycle_id=c.id AND z.deadline=c.deadline AND z.delivered_at IS NOT NULL AND z.delivered_at>=c.end_at AND z.delivered_at<c.deadline)<>3 THEN RETURN 'DENY_NOTICE'; END IF;
 END IF;
 -- Automatic policy respects row-level maximum expiry; manual deletion may be earlier only under explicit choice.
 IF p_mode='SCHEDULED' AND EXISTS(SELECT 1 FROM scc."TelemetryObservation" o WHERE o."garageId"=c.garage_id AND o."occurredAt">=c.start_at AND o."occurredAt"<c.end_at AND o."expiresAt">p_now) THEN RETURN 'DENY_EXPIRY'; END IF;
 SELECT count(*) INTO h FROM scc."TelemetryObservation" o JOIN pg_temp.hold_contract hld ON hld.garage_id=o."garageId" AND hld.observation_id=o.id WHERE o."garageId"=c.garage_id AND o."occurredAt">=c.start_at AND o."occurredAt"<c.end_at;
 DELETE FROM scc."TelemetryObservation" o WHERE o."garageId"=c.garage_id AND o."occurredAt">=c.start_at AND o."occurredAt"<c.end_at AND NOT EXISTS(SELECT 1 FROM pg_temp.hold_contract hld WHERE hld.garage_id=o."garageId" AND hld.observation_id=o.id);
 GET DIAGNOSTICS n=ROW_COUNT;
 INSERT INTO pg_temp.purge_receipt VALUES(c.id,p_mode,p_now,n,h,c.frozen_sha);
 UPDATE pg_temp.cycle_contract SET state=CASE WHEN h>0 THEN 'PARTIAL_HOLD' ELSE 'CLEARED' END WHERE id=c.id;
 RETURN 'CLEARED';
END $$;
DO $trial$
DECLARE
 t timestamptz:=date_trunc('hour',clock_timestamp())-interval '35 days';
 u uuid; g uuid; v uuid; p uuid; s uuid; b uuid; c uuid; w uuid; pol uuid; hw uuid;
 g1 uuid; g2 uuid; u1 uuid; u2 uuid; v1 uuid; v2 uuid;
 c0 uuid:=gen_random_uuid(); c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); c3 uuid:=gen_random_uuid();
 i int; j int; tick timestamptz; held_observation_id uuid; alert_id uuid; payload jsonb; serialized text; digest text; n bigint; other_before text;
BEGIN
 FOR i IN 1..2 LOOP
  u:=gen_random_uuid();g:=gen_random_uuid();v:=gen_random_uuid();p:=gen_random_uuid();s:=gen_random_uuid();b:=gen_random_uuid();c:=gen_random_uuid();w:=gen_random_uuid();pol:=gen_random_uuid();hw:=gen_random_uuid();
  IF i=1 THEN g1:=g;u1:=u;v1:=v; ELSE g2:=g;u2:=u;v2:=v; END IF;
  INSERT INTO scc."AppUser"(id,"updatedAt") VALUES(u,t);
  INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','Archive synthetic tenant '||i,u,t);
  INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),g,'Archive synthetic tenant '||i,'ACTIVE',t);
  INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t-interval '1 day',u,t);
  INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
  INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
  INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById") VALUES(pol,g,1,'Asia/Bangkok',691200,10,300,600,t-interval '1 hour',u);
  INSERT INTO scc."TelemetryHardwareApproval"(id,manufacturer,"modelCode","firmwareVersion","protocolVersion","approvedById","approvedAt") VALUES(hw,'synthetic','archive-'||i,'fixture','fixture',u,t-interval '1 hour');
  INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","hardwareApprovalId","enrolledById","enrolledAt") VALUES(s,g,'HARDWARE',hw,u,t-interval '1 hour');
  INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil") VALUES(c,s,g,'HARDWARE','archive-fixture-'||i,t-interval '1 hour',t+interval '1 day');
  INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES(b,s,g,'HARDWARE',v,p,g,u,t-interval '1 hour');
  INSERT INTO scc."HardwareTrackingWindow"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","policyId","authorizedById",purpose,"startsAt","endsAt") VALUES(w,b,s,g,'HARDWARE',v,p,pol,u,'synthetic archive only',t-interval '1 hour',t+interval '1 day');
  FOR j IN 0..47 LOOP
   tick:=t+j*interval '5 minutes';
   INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","hardwareWindowId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
   VALUES(gen_random_uuid(),b,s,g,'HARDWARE',v,p,c,w,pol,'archive-'||j,tick,tick,t+(j/12+1)*interval '1 hour'+interval '7 days',0,0,10);
  END LOOP;
 END LOOP;
 INSERT INTO pg_temp.cycle_contract(id,garage_id,start_at,end_at,deadline,policy_revision,zone,choice) VALUES
 (c0,g1,t,t+interval '1 hour',t+interval '1 hour 7 days',1,'Asia/Bangkok','ARCHIVE'),
 (c1,g1,t+interval '1 hour',t+interval '2 hours',t+interval '2 hours 7 days',1,'Asia/Bangkok','NONE'),
 (c2,g1,t+interval '2 hours',t+interval '3 hours',t+interval '3 hours 7 days',1,'Asia/Bangkok','NONE'),
 (c3,g1,t+interval '3 hours',t+interval '4 hours',t+interval '4 hours 7 days',1,'Asia/Bangkok','DISCARD');
 UPDATE pg_temp.cycle_contract SET frozen_sha=pg_temp.archive_sha(id),confirmed_by=CASE WHEN id IN(c0,c3) THEN u1 ELSE NULL END;
 SELECT encode(sha256(convert_to(string_agg(to_jsonb(o)::text,'' ORDER BY o.id),'UTF8')),'hex') INTO other_before FROM scc."TelemetryObservation" o WHERE o."garageId"=g2;
 payload:=pg_temp.archive_payload(c0); serialized:=payload::text; digest:=encode(sha256(convert_to(serialized,'UTF8')),'hex');
 IF jsonb_array_length(serialized::jsonb)<>12 OR digest<>pg_temp.archive_sha(c0) OR EXISTS(SELECT 1 FROM jsonb_array_elements(payload) e WHERE e ? 'credentialId' OR e ? 'keyRef' OR e->>'vehicleId'<>v1::text) THEN RAISE EXCEPTION 'archive projection invalid'; END IF;
 RAISE NOTICE 'PASS 5-minute sampling fixture and scoped archive serialization SHA256';
 IF pg_temp.rehearse_clear(c0,u2,t+interval '1 day','MANUAL')<>'DENY_AUTHORITY' THEN RAISE EXCEPTION 'foreign owner admitted'; END IF;
 IF pg_temp.rehearse_clear(c0,u1,t+interval '1 day','MANUAL')<>'DENY_ARCHIVE_RECEIPT' THEN RAISE EXCEPTION 'archive cleared without receipt'; END IF;
 UPDATE pg_temp.cycle_contract SET archive_sha=digest,receipt_confirmed=true WHERE id=c0;
 UPDATE pg_temp.cycle_contract SET frozen_sha='invalid' WHERE id=c0;
 IF pg_temp.rehearse_clear(c0,u1,t+interval '1 day','MANUAL')<>'DENY_SNAPSHOT_CHANGED' THEN RAISE EXCEPTION 'changed snapshot admitted'; END IF;
 UPDATE pg_temp.cycle_contract SET frozen_sha=digest WHERE id=c0;
 IF pg_temp.rehearse_clear(c0,u1,t+interval '1 day','MANUAL')<>'CLEARED' THEN RAISE EXCEPTION 'manual archive clear failed'; END IF;
 RAISE NOTICE 'PASS manual archived clear, foreign actor, receipt and snapshot fences';
 INSERT INTO pg_temp.notice_contract SELECT c1,ns.ordinal,t+interval '2 hours'+CASE ns.ordinal WHEN 1 THEN interval '0 days' WHEN 2 THEN interval '4 days' ELSE interval '6 days' END,t+interval '2 hours 7 days' FROM generate_series(1,3) AS ns(ordinal);
 INSERT INTO pg_temp.notice_contract VALUES(c2,1,t+interval '3 hours',t+interval '3 hours 7 days'),(c2,2,NULL,t+interval '3 hours 7 days'),(c2,3,t+interval '3 hours 6 days',t+interval '3 hours 7 days');
 IF pg_temp.rehearse_clear(c1,NULL,t+interval '2 hours 6 days','SCHEDULED')<>'DENY_EARLY' THEN RAISE EXCEPTION 'early auto clear'; END IF;
 IF pg_temp.rehearse_clear(c2,NULL,t+interval '3 hours 7 days','SCHEDULED')<>'DENY_NOTICE' THEN RAISE EXCEPTION 'failed notice auto cleared'; END IF;
 SELECT id INTO held_observation_id FROM scc."TelemetryObservation" WHERE "garageId"=g1 AND "occurredAt"=t+interval '1 hour';
 SELECT id INTO alert_id FROM scc."TelemetryObservation" WHERE "garageId"=g1 AND "occurredAt"=t+interval '1 hour 5 minutes';
 INSERT INTO pg_temp.hold_contract VALUES(g1,held_observation_id);
 INSERT INTO pg_temp.evidence_contract SELECT "garageId",id,"occurredAt","sourceKind"::text,latitude,longitude,'synthetic exception' FROM scc."TelemetryObservation" WHERE id=alert_id;
 IF pg_temp.rehearse_clear(c1,NULL,t+interval '2 hours 7 days','SCHEDULED')<>'CLEARED' THEN RAISE EXCEPTION 'scheduled no-response clear failed'; END IF;
 IF pg_temp.rehearse_clear(c1,NULL,t+interval '2 hours 7 days','SCHEDULED')<>'ALREADY_PROCESSED' THEN RAISE EXCEPTION 'non-idempotent clear'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_temp.purge_receipt AS pr WHERE pr.cycle_id=c1 AND pr.removed=11 AND pr.held=1) OR NOT EXISTS(SELECT 1 FROM scc."TelemetryObservation" WHERE id=held_observation_id) OR EXISTS(SELECT 1 FROM scc."TelemetryObservation" WHERE id=alert_id) OR NOT EXISTS(SELECT 1 FROM pg_temp.evidence_contract WHERE observation_id=alert_id) THEN RAISE EXCEPTION 'alert/hold preservation mismatch'; END IF;
 RAISE NOTICE 'PASS scheduled nonresponse clear, early/notice denials, idempotent receipt, hold and minimal evidence';
 IF pg_temp.rehearse_clear(c3,u1,t+interval '3 hours 30 minutes','MANUAL')<>'DENY_OPEN_CYCLE' THEN RAISE EXCEPTION 'current cycle cleared'; END IF;
 IF (SELECT count(*) FROM scc."TelemetryObservation" WHERE "garageId"=g1)<>25 OR (SELECT count(*) FROM scc."TelemetryObservation" WHERE "garageId"=g2)<>48 THEN RAISE EXCEPTION 'range/tenant preservation mismatch'; END IF;
 IF other_before IS DISTINCT FROM (SELECT encode(sha256(convert_to(string_agg(to_jsonb(o)::text,'' ORDER BY o.id),'UTF8')),'hex') FROM scc."TelemetryObservation" o WHERE o."garageId"=g2) THEN RAISE EXCEPTION 'other tenant changed'; END IF;
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id IN(v1,v2))<>2 THEN RAISE EXCEPTION 'canonical vehicles changed'; END IF;
 -- Deliberate no-archive confirmation for the previously blocked cycle, after cycle close.
 UPDATE pg_temp.cycle_contract SET choice='DISCARD',confirmed_by=u1 WHERE id=c2;
 IF pg_temp.rehearse_clear(c2,u1,t+interval '4 hours','MANUAL')<>'CLEARED' THEN RAISE EXCEPTION 'manual discard failed'; END IF;
 IF (SELECT count(*) FROM scc."TelemetryObservation" WHERE "garageId"=g1)<>13 OR (SELECT sum(removed) FROM pg_temp.purge_receipt)<>35 THEN RAISE EXCEPTION 'final counts mismatch'; END IF;
 RAISE NOTICE 'PASS manual discard, untouched other tenant/new cycle, canonical vehicles; removed=35 held=1 newer=12 other=48';
END $trial$;
ROLLBACK;
