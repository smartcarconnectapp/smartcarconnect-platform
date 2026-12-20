-- Storage-format microbenchmark only: dedicated disposable PG, TEMP rows, no auth or ingress SLA.
SET statement_timeout='45s';
DO $guard$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet OR
 (SELECT count(*) FROM scc."TelemetryObservation")<>0 THEN RAISE EXCEPTION 'disposable empty loopback only'; END IF;
END $guard$;
BEGIN;
CREATE TEMP TABLE b08_observation (LIKE scc."TelemetryObservation" INCLUDING ALL) ON COMMIT DROP;
CREATE TEMP TABLE b08_receipt(result jsonb) ON COMMIT DROP;
DO $work$
DECLARE
 cut timestamptz(3):=clock_timestamp();
 started timestamptz;
 inserted_ms numeric;
 latest_read_ms numeric;
 purged_ms numeric;
 initial_bytes bigint;
 before_count integer;
 read_count integer;
 purged integer;
 left_count integer;
BEGIN
 started:=clock_timestamp();
 INSERT INTO b08_observation(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId",
    "mobileSessionId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT md5('obs-'||g::text)::uuid,md5('binding-'||truck)::uuid,md5('source-'||truck)::uuid,
   md5('garage-'||(truck/10)::text)::uuid,'PERSONAL_PHONE',md5('vehicle-'||truck)::uuid,md5('period-'||truck)::uuid,
   md5('cred-'||truck)::uuid,md5('work-'||truck||'-'||shift_no)::uuid,md5('policy')::uuid,md5('producer-'||g)::uuid::text,
   happened,happened,happened+interval '24 hours',13+(truck::numeric/10000),100+(sample_no::numeric/10000),8
 FROM generate_series(0,19199) g
 CROSS JOIN LATERAL (SELECT (g/192) truck,((g/96)%2)::text shift_no, g%96 sample_no,
   cut-interval '48 hours'+ (g/96%2)*interval '24 hours'+(g%96)*interval '5 minutes' AS happened) formats;
 inserted_ms:=round(extract(epoch FROM clock_timestamp()-started)*1000,3);
 SELECT count(*) INTO before_count FROM b08_observation;
 initial_bytes:=pg_total_relation_size('pg_temp.b08_observation'::regclass);
 ANALYZE b08_observation;
 started:=clock_timestamp();
 SELECT count(*) INTO read_count FROM generate_series(0,99) n
 JOIN LATERAL (SELECT id FROM b08_observation p
  WHERE p."garageId"=md5('garage-'||(n/10)::text)::uuid AND p."vehicleId"=md5('vehicle-'||n::text)::uuid
    AND p."periodId"=md5('period-'||n::text)::uuid
  ORDER BY p."occurredAt" DESC LIMIT 1) s ON true;
 latest_read_ms:=round(extract(epoch FROM clock_timestamp()-started)*1000,3);
 started:=clock_timestamp();
 DELETE FROM b08_observation WHERE "expiresAt"<=cut;
 GET DIAGNOSTICS purged=ROW_COUNT;
 purged_ms:=round(extract(epoch FROM clock_timestamp()-started)*1000,3);
 SELECT count(*) INTO left_count FROM b08_observation;
 IF before_count<>19200 OR read_count<>100 OR purged<>9700 OR left_count<>9500
  OR EXISTS(SELECT FROM b08_observation WHERE "expiresAt"<=cut)
  OR EXISTS(SELECT FROM scc."TelemetryObservation")
  THEN RAISE EXCEPTION 'storage/expiry fence counts: %, %, %, %',before_count,read_count,purged,left_count; END IF;
 INSERT INTO b08_receipt VALUES(jsonb_build_object('rows',before_count,'totalBytes',initial_bytes,'insertMs',inserted_ms,
  'latestReads',read_count,'readTotalMs',latest_read_ms,'purgedRows',purged,'retainedRows',left_count,'purgeMs',purged_ms,
  'nonTempRows',0,'dbVersion',current_setting('server_version')));
END $work$;
SELECT 'B08_STORAGE_RECEIPT '||result::text FROM b08_receipt;
ROLLBACK;
