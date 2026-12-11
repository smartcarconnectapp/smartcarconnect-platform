-- Isolated only: concatenate BEGIN, exact catalogue candidate, this proof, ROLLBACK.
-- Existing A05 fixture provides an isolated service anchor, not an owner vehicle.
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc."MaintenanceRule" WHERE id='62522000-0000-4000-8000-000000000006' AND "kmInterval"=10000 AND "monthInterval"=6 AND "triggerType"='EITHER')<>1 THEN RAISE EXCEPTION 'reference rule mismatch';END IF;
 IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE "variantId"='62522000-0000-4000-8000-000000000005') THEN RAISE EXCEPTION 'catalogue must not link personal vehicles';END IF;
END $t$;
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb; BEGIN
 r:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"list"}');
 IF r->>'status'<>'ready' OR EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') j WHERE j->>'state'<>'UNKNOWN' OR j->>'dueDate' IS NOT NULL OR j->>'dueKm' IS NOT NULL) THEN RAISE EXCEPTION 'unlinked fixture unexpectedly matched';END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "makeId"='62522000-0000-4000-8000-000000000003',"modelId"='62522000-0000-4000-8000-000000000004',"variantId"='62522000-0000-4000-8000-000000000005',"modelYear"=2020 WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;x jsonb; BEGIN
 r:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"list"}');
 SELECT j INTO x FROM jsonb_array_elements(r->'items') j WHERE j->>'code'='OIL_FILTER';
 IF x->>'state' IS DISTINCT FROM 'UNKNOWN' OR x->>'reason' IS DISTINCT FROM 'NO_CONFIRMED_COMPLETION' OR x->>'dueDate' IS NOT NULL OR x->>'dueKm' IS NOT NULL THEN RAISE EXCEPTION 'missing filter completion invented target: %',x;END IF;
END $t$;
RESET ROLE;
INSERT INTO scc."ServiceTaskCompletion"(id,"serviceRecordId","taskId","updatedAt") SELECT gen_random_uuid(),'30000000-0000-4000-8000-000000000051',id,now() FROM scc."MaintenanceTask" WHERE code='OIL_FILTER';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;x jsonb; BEGIN
 r:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"list"}');
 SELECT j INTO x FROM jsonb_array_elements(r->'items') j WHERE j->>'code'='OIL_FILTER';
 IF x->>'state' IS DISTINCT FROM 'DUE' OR x->>'dueDate' IS DISTINCT FROM '2025-10-02' OR x->>'dueKm' IS DISTINCT FROM '11100' OR x->>'ruleRevision' IS DISTINCT FROM '1' OR x->'evidence'->>'reference' NOT LIKE '%maintenance_lookup_all_duration?model=522%' THEN RAISE EXCEPTION 'exact manufacturer reference calculation failed: %',x;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') j WHERE j->>'code'<>'OIL_FILTER' AND (j->>'state'<>'UNKNOWN' OR j->>'dueDate' IS NOT NULL OR j->>'dueKm' IS NOT NULL)) THEN RAISE EXCEPTION 'unmatched task leaked';END IF;
END $t$;
RESET ROLE;
UPDATE scc."EvidenceSource" SET "reviewStatus"='REJECTED' WHERE id='62522000-0000-4000-8000-000000000002';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN
 r:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"list"}');
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') j WHERE j->>'state'<>'UNKNOWN' OR j->>'dueDate' IS NOT NULL OR j->>'dueKm' IS NOT NULL) THEN RAISE EXCEPTION 'rejected source retained target';END IF;
END $t$;
RESET ROLE;
ROLLBACK;
SELECT 'PASS isolated manufacturer reference: exact variant, missing completion, real reference interval, rejected evidence; rolled back' AS result;
DO $t$ BEGIN IF EXISTS(SELECT 1 FROM scc."MaintenanceRule" WHERE id='62522000-0000-4000-8000-000000000006') THEN RAISE EXCEPTION 'catalogue escaped isolation';END IF;END $t$;
