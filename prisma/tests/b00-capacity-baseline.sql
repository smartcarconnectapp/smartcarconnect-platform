-- B00 synthetic database capacity baseline. Disposable local cluster only, no real coordinates or identifiers.
BEGIN;
DO $bench$
DECLARE
 t timestamptz:=date_trunc('milliseconds',clock_timestamp())-interval '1 hour';
 u uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); pol uuid:=gen_random_uuid(); hw uuid:=gen_random_uuid();
 i integer; j integer; v uuid; p uuid; s uuid; b uuid; c uuid; w uuid; tick timestamptz;
 started timestamptz; elapsed double precision; total_ms double precision; p95 double precision; read_p95 double precision; bytes bigint; heap bigint; wal_start pg_lsn; wal_bytes numeric; n bigint;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>inet '127.0.0.1' OR inet_server_port()<>55432 THEN RAISE EXCEPTION 'not B00 local disposable database'; END IF;
 IF EXISTS(SELECT 1 FROM scc."TelemetryObservation") THEN RAISE EXCEPTION 'telemetry must start empty'; END IF;
 CREATE TEMP TABLE bench_sources(source_id uuid,binding_id uuid,credential_id uuid,window_id uuid,vehicle_id uuid,period_id uuid);
 CREATE TEMP TABLE bench_times(ms double precision,read_ms double precision);
 INSERT INTO scc."AppUser"(id,"updatedAt") VALUES(u,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','Synthetic benchmark',u,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),g,'Synthetic benchmark','ACTIVE',t);
 INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById") VALUES(pol,g,1,'Asia/Bangkok',7200,10,10,300,t-interval '1 hour',u);
 INSERT INTO scc."TelemetryHardwareApproval"(id,manufacturer,"modelCode","firmwareVersion","protocolVersion","approvedById","approvedAt") VALUES(hw,'synthetic','benchmark','fixture','fixture',u,t-interval '1 hour');
 FOR i IN 1..100 LOOP
  v:=gen_random_uuid();p:=gen_random_uuid();s:=gen_random_uuid();b:=gen_random_uuid();c:=gen_random_uuid();w:=gen_random_uuid();
  INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
  INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
  INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","hardwareApprovalId","enrolledById","enrolledAt") VALUES(s,g,'HARDWARE',hw,u,t-interval '1 hour');
  INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil") VALUES(c,s,g,'HARDWARE','benchmark-fixture-'||i,t-interval '1 hour',t+interval '3 hours');
  INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES(b,s,g,'HARDWARE',v,p,g,u,t-interval '1 hour');
  INSERT INTO scc."HardwareTrackingWindow"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","policyId","authorizedById",purpose,"startsAt","endsAt") VALUES(w,b,s,g,'HARDWARE',v,p,pol,u,'synthetic benchmark only',t-interval '1 hour',t+interval '3 hours');
  INSERT INTO bench_sources VALUES(s,b,c,w,v,p);
 END LOOP;
 wal_start:=pg_current_wal_insert_lsn();
 FOR j IN 0..359 LOOP
  tick:=t+j*interval '10 seconds';started:=clock_timestamp();
  INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","hardwareWindowId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
   SELECT gen_random_uuid(),binding_id,source_id,g,'HARDWARE',vehicle_id,period_id,credential_id,window_id,pol,'synthetic-'||j,tick,tick,tick+interval '2 hours',0,0,10 FROM bench_sources;
  elapsed:=extract(epoch FROM clock_timestamp()-started)*1000;
  started:=clock_timestamp();
  PERFORM count(*) FROM scc."Vehicle" vv JOIN scc."VehicleOwnershipPeriod" pp ON pp."vehicleId"=vv.id WHERE vv."garageId"=g AND pp."endedAt" IS NULL;
  INSERT INTO bench_times VALUES(elapsed,extract(epoch FROM clock_timestamp()-started)*1000);
 END LOOP;
 SELECT count(*) INTO n FROM scc."TelemetryObservation";
 IF n<>36000 THEN RAISE EXCEPTION 'benchmark row count mismatch'; END IF;
 SELECT sum(ms),percentile_cont(0.95) WITHIN GROUP(ORDER BY ms),percentile_cont(0.95) WITHIN GROUP(ORDER BY read_ms) INTO total_ms,p95,read_p95 FROM bench_times;
 bytes:=pg_total_relation_size('scc."TelemetryObservation"');heap:=pg_relation_size('scc."TelemetryObservation"');wal_bytes:=pg_wal_lsn_diff(pg_current_wal_insert_lsn(),wal_start);
 RAISE NOTICE 'B00_CAPACITY %',jsonb_build_object('sources',100,'batches',360,'rows',n,'batch_rows',100,'insert_total_ms',round(total_ms::numeric,2),'batch_p95_ms',round(p95::numeric,2),'rows_per_second',round((n*1000/greatest(total_ms,0.001))::numeric,2),'interleaved_vehicle_read_p95_ms',round(read_p95::numeric,3),'heap_bytes',heap,'total_relation_bytes',bytes,'bytes_per_observation',round(bytes::numeric/n,2),'wal_delta_bytes',wal_bytes);
 -- Simulate expiry cut-off without altering clocks or live data; owner-only deletion rehearsal, not scheduled runtime purge.
 DELETE FROM scc."TelemetryObservation" WHERE "expiresAt"<=t+interval '2 hours 29 minutes 50 seconds';
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>18000 OR (SELECT count(*) FROM scc."TelemetryObservation")<>18000 THEN RAISE EXCEPTION 'expiry boundary mismatch'; END IF;
 IF (SELECT count(*) FROM scc."Vehicle" WHERE "garageId"=g)<>100 THEN RAISE EXCEPTION 'canonical vehicle data changed'; END IF;
 RAISE NOTICE 'B00_RETENTION expired_deleted=18000 remaining=18000 vehicle_rows=100';
END $bench$;
ROLLBACK;
