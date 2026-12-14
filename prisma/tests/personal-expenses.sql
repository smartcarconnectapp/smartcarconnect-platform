BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000041'),('00000000-0000-4000-8000-000000000042');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000041'),('10000000-0000-4000-8000-000000000042','00000000-0000-4000-8000-000000000042');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000041'; b uuid:='00000000-0000-4000-8000-000000000042'; sa uuid:='10000000-0000-4000-8000-000000000041'; sb uuid:='10000000-0000-4000-8000-000000000042'; v uuid:='20000000-0000-4000-8000-000000000041'; w uuid:='20000000-0000-4000-8000-000000000042'; p jsonb; r jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status'<>'active' OR scc.identity_admit(b,sb)->>'status'<>'active' THEN RAISE EXCEPTION 'identity';END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"nickname":"A04 car"}')->>'status'<>'ready' OR scc.personal_garage(a,sa,'create',w,'{"nickname":"A04 second"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'garage';END IF;
 IF scc.personal_usage(a,sa,v,'{"action":"fuel","requestId":"30000000-0000-4000-8000-000000000041","occurredAt":"2025-01-31T17:00:00Z","amount":"1000"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'prior energy';END IF;
 p:='{"action":"record","period":"2025-02","scope":"vehicle","requestId":"30000000-0000-4000-8000-000000000042","occurredAt":"2025-02-01T01:00:00Z","amount":"150.25","category":"CAR_WASH"}';
 r:=scc.personal_expenses(a,sa,v,p);IF r->>'status'<>'ready' OR r->>'count'<>'2' OR (r->'totals'->0->>'amount')::numeric IS DISTINCT FROM 1150.25 THEN RAISE EXCEPTION 'canonical sum %',r;END IF;
 r:=scc.personal_expenses(a,sa,v,p);IF r->>'replayed'<>'true' OR r->>'count'<>'2' THEN RAISE EXCEPTION 'retry';END IF;
 IF scc.personal_expenses(a,sa,v,p||'{"amount":"150.26"}')->>'status'<>'invalid' OR scc.personal_expenses(a,sa,w,p)->>'status'<>'invalid' THEN RAISE EXCEPTION 'conflicting request';END IF;
 IF scc.personal_expenses(b,sb,v,p)->>'status'<>'denied' OR scc.personal_expenses(a,sb,v,p)->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign';END IF;
 IF scc.personal_expenses(a,sa,w,p||'{"requestId":"30000000-0000-4000-8000-000000000043","category":"FUEL"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'no duplicate fuel category';END IF;
 r:=scc.personal_expenses(a,sa,w,p||'{"requestId":"30000000-0000-4000-8000-000000000043","amount":"0.10","category":"PARKING"}');IF r->>'count'<>'1' OR (r->'totals'->0->>'amount')::numeric IS DISTINCT FROM 0.10 THEN RAISE EXCEPTION 'second car';END IF;
 r:=scc.personal_expenses(a,sa,v,'{"action":"list","period":"2025","scope":"all"}');IF r->>'count'<>'3' OR (r->'totals'->0->>'amount')::numeric IS DISTINCT FROM 1150.35 OR jsonb_array_length(r->'byVehicle')<>2 OR jsonb_array_length(r->'entries')<>3 THEN RAISE EXCEPTION 'year/all/export %',r;END IF;
 r:=scc.personal_expenses(a,sa,v,'{"action":"list","period":"2025-01","scope":"all"}');IF r->>'count'<>'0' THEN RAISE EXCEPTION 'Bangkok boundary';END IF;
 IF scc.personal_expenses(a,sa,v,p||'{"requestId":"30000000-0000-4000-8000-000000000044","amount":"0.001"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'fractional satang';END IF;
 IF scc.personal_expenses(a,sa,v,'{"action":"list","period":"2025-13","scope":"all"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'invalid period';END IF;
 IF scc.personal_expenses(a,sa,v,'{"action":"list","period":"2025","scope":"all","garageId":"foreign"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'scope injection';END IF;
 IF scc.personal_usage(a,sa,v,'{"action":"odometer","requestId":"30000000-0000-4000-8000-000000000045","occurredAt":"2025-01-31T16:59:00Z","odometerKm":"1000"}')->>'status'<>'ready' OR scc.personal_usage(a,sa,v,'{"action":"odometer","requestId":"30000000-0000-4000-8000-000000000046","occurredAt":"2025-02-01T02:00:00Z","odometerKm":"1100"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'odometer fixture';END IF;
 r:=scc.personal_expenses(a,sa,v,'{"action":"list","period":"2025","scope":"vehicle"}');IF (r->'cashPerKm'->>'cashPerKm')::numeric IS DISTINCT FROM 11.50 THEN RAISE EXCEPTION 'known cash interval %',r;END IF;
 p:='{"action":"record","period":"2025-02","scope":"vehicle","requestId":"30000000-0000-4000-8000-000000000047","occurredAt":"2025-02-01T03:00:00Z","amount":"50","category":"PARKING","odometerKm":"1150"}';
 r:=scc.personal_expenses(a,sa,v,p);IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'count' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'activity expense %',r;END IF;
 r:=scc.personal_expenses(a,sa,v,p);IF r->>'replayed' IS DISTINCT FROM 'true' OR r->>'count' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'activity retry %',r;END IF;
 IF scc.personal_expenses(a,sa,v,p||'{"odometerKm":"1151"}')->>'status' IS DISTINCT FROM 'invalid' OR scc.personal_expenses(a,sa,v,p-'odometerKm')->>'status' IS DISTINCT FROM 'invalid' OR scc.personal_expenses(b,sb,v,p)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'activity replay/scope';END IF;
 IF scc.personal_expenses(a,sa,v,p||'{"requestId":"30000000-0000-4000-8000-000000000048","odometerKm":"-1"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'invalid mileage';END IF;
 r:=scc.personal_usage(a,sa,v,'{"action":"list"}');IF r->'latestActual'->>'valueKm' IS DISTINCT FROM '1150' THEN RAISE EXCEPTION 'canonical actual %',r;END IF;
 IF scc.personal_garage(a,sa,'archive',w,NULL)->>'status'<>'ready' OR scc.personal_expenses(a,sa,w,p)->>'status'<>'denied' THEN RAISE EXCEPTION 'archived write';END IF;
END $test$;
RESET ROLE;
DO $ux02$ BEGIN
 IF (SELECT count(*) FROM scc."Expense" e JOIN scc."OdometerRecord" o ON o.id=e."odometerRecordId" AND o."vehicleId"=e."vehicleId" AND o."periodId"=e."periodId" WHERE e.id='30000000-0000-4000-8000-000000000047' AND o."valueKm"=1150)<>1 THEN RAISE EXCEPTION 'atomic linked observation';END IF;
 IF EXISTS(SELECT 1 FROM scc."Expense" WHERE id='30000000-0000-4000-8000-000000000048') OR EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE id='30000000-0000-4000-8000-000000000048') THEN RAISE EXCEPTION 'invalid event persisted';END IF;
END $ux02$;
ROLLBACK;
