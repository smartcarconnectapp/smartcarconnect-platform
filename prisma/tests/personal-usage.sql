BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000031'),('00000000-0000-4000-8000-000000000032');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000031'),('10000000-0000-4000-8000-000000000032','00000000-0000-4000-8000-000000000032');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000031'; b uuid:='00000000-0000-4000-8000-000000000032'; sa uuid:='10000000-0000-4000-8000-000000000031'; sb uuid:='10000000-0000-4000-8000-000000000032'; v uuid:='20000000-0000-4000-8000-000000000031'; w uuid:='20000000-0000-4000-8000-000000000032'; p jsonb; r jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status'<>'active' OR scc.identity_admit(b,sb)->>'status'<>'active' THEN RAISE EXCEPTION 'admission';END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"nickname":"A03 car"}')->>'status'<>'ready' OR scc.personal_garage(a,sa,'create',w,'{"nickname":"A03 second"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'garage';END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"list"}');IF r->>'status'<>'ready' OR r->'latestActual'<>'null'::jsonb OR jsonb_array_length(r->'energy')<>0 THEN RAISE EXCEPTION 'empty usage';END IF;
 p:='{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000031","occurredAt":"2025-01-01T00:00:00Z","amount":"500.00"}';
 r:=scc.personal_usage(a,sa,v,p);IF r->>'status'<>'ready' OR jsonb_array_length(r->'energy')<>1 OR r->'energy'->0->'quantity'<>'null'::jsonb OR r->'energy'->0->'fullTank'<>'null'::jsonb THEN RAISE EXCEPTION 'quick amount-only %',r;END IF;
 r:=scc.personal_usage(a,sa,v,p);IF r->>'replayed'<>'true' OR jsonb_array_length(r->'energy')<>1 THEN RAISE EXCEPTION 'idempotency';END IF;
 IF scc.personal_usage(a,sa,v,p||'{"amount":"501.00"}')->>'status'<>'invalid' OR scc.personal_usage(a,sa,w,p)->>'status'<>'invalid' THEN RAISE EXCEPTION 'mismatched replay';END IF;
 IF scc.personal_usage(b,sb,v,p)->>'status'<>'denied' OR scc.personal_usage(a,sb,v,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign';END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000032","occurredAt":"2025-02-01T00:00:00Z","amount":"1000","quantity":"40","fuelType":"DIESEL","fullTank":true,"odometerKm":"1000"}');IF r->>'status'<>'ready' THEN RAISE EXCEPTION 'full 1';END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000033","occurredAt":"2025-02-02T00:00:00Z","amount":"250","unitPrice":"25","fuelType":"DIESEL","fullTank":false}');IF r->>'status'<>'ready' OR r->'energy'->0->>'quantitySource'<>'CALCULATED' THEN RAISE EXCEPTION 'derived quantity';END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000034","occurredAt":"2025-02-03T00:00:00Z","amount":"750","quantity":"30","fuelType":"DIESEL","fullTank":true,"odometerKm":"1400"}');IF r->>'status'<>'ready' OR (r->'metrics'->>'kmPerL')::numeric IS DISTINCT FROM 10 OR (r->'metrics'->>'fuelCostPerKm')::numeric IS DISTINCT FROM 2.5 THEN RAISE EXCEPTION 'full-to-full including partial %',r;END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"correction","requestId":"30000000-0000-4000-8000-000000000035","correctionOfId":"30000000-0000-4000-8000-000000000034","odometerKm":"1440"}');IF r->>'status'<>'ready' OR (r->'metrics'->>'kmPerL')::numeric IS DISTINCT FROM 11 OR r->'latestActual'->>'valueKm'<>'1440' THEN RAISE EXCEPTION 'correction provenance %',r;END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"estimate","requestId":"30000000-0000-4000-8000-000000000036","occurredAt":"2025-02-04T00:00:00Z","odometerKm":"1500"}');IF r->>'status'<>'ready' OR r->'latestActual'->>'valueKm'<>'1440' OR r->'latestEstimate'->>'estimatedKm'<>'1500' THEN RAISE EXCEPTION 'actual/estimate separation';END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"reset","requestId":"30000000-0000-4000-8000-000000000037","occurredAt":"2025-02-02T12:00:00Z","odometerKm":"0","resetReason":"meter replaced"}');IF r->>'status'<>'ready' OR r->'metrics'<>'null'::jsonb THEN RAISE EXCEPTION 'reset must suppress interval';END IF;
 r:=scc.personal_usage(a,sa,w,'{"action":"charging","requestId":"30000000-0000-4000-8000-000000000038","occurredAt":"2025-02-03T00:00:00Z","amount":"100","quantity":"20","unitPrice":"5","chargingMode":"AC"}');IF r->>'status'<>'ready' OR jsonb_array_length(r->'energy')<>1 OR r->'energy'->0->>'kind'<>'CHARGING' THEN RAISE EXCEPTION 'charging';END IF;
 IF scc.personal_usage(a,sa,w,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000039","occurredAt":"2025-02-04T00:00:00Z","amount":"0"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'zero money';END IF;
 IF scc.personal_usage(a,sa,w,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000039","occurredAt":"2025-02-04T00:00:00Z","amount":"100","quantity":"10","unitPrice":"20"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'inconsistent money';END IF;
 IF scc.personal_usage(a,sa,w,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000039","occurredAt":"2025-02-04T00:00:00Z","amount":"100","quantity":"10","fuelType":"CNG"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'CNG units';END IF;
 IF scc.personal_usage(a,sa,w,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000039","occurredAt":"2025-02-04T00:00:00Z","amount":"100","periodId":"foreign"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'client period injection';END IF;
 IF scc.personal_garage(a,sa,'archive',w,NULL)->>'status'<>'ready' OR scc.personal_usage(a,sa,w,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'archive boundary';END IF;
 BEGIN PERFORM id FROM scc."Expense";RAISE EXCEPTION 'raw expense grant';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $test$;
RESET ROLE;
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000031';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.personal_usage('00000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked session';END IF;
END $test$;
RESET ROLE;
DO $test$ BEGIN
 IF (SELECT count(*) FROM scc."Expense" WHERE "vehicleId" IN ('20000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000032'))<>5 THEN RAISE EXCEPTION 'canonical expense count';END IF;
 IF (SELECT count(*) FROM scc."FuelRecord" WHERE "vehicleId"='20000000-0000-4000-8000-000000000031')<>4 OR (SELECT count(*) FROM scc."ChargingRecord" WHERE "vehicleId"='20000000-0000-4000-8000-000000000032')<>1 THEN RAISE EXCEPTION 'exclusive details';END IF;
 IF has_function_privilege('anon','scc.personal_usage(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','scc.personal_usage(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('service_role','scc.personal_usage(uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'broad function grant';END IF;
END $test$;
SET CONSTRAINTS ALL IMMEDIATE;
ROLLBACK;

