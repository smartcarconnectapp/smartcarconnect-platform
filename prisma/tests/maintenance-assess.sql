-- A06 deterministic calculation and isolation fixture; no production rules.
DO $test$
BEGIN
 IF scc.maintenance_assess('TIME','2024-01-31',NULL,NULL,NULL,1,'2024-02-29')->>'state'<>'DUE' THEN RAISE EXCEPTION 'calendar clamp';END IF;
 IF scc.maintenance_assess('EITHER','2025-01-01',NULL,NULL,10000,12,'2026-01-01')->>'state'<>'DUE' THEN RAISE EXCEPTION 'either known due';END IF;
 IF scc.maintenance_assess('EITHER','2025-01-01',NULL,NULL,10000,12,'2025-01-02')->>'state'<>'UNKNOWN' THEN RAISE EXCEPTION 'missing distance';END IF;
 IF scc.maintenance_assess('DISTANCE','2025-01-01',1000,10500,10000,NULL,'2025-01-02')->>'state'<>'DUE_SOON' THEN RAISE EXCEPTION 'distance near';END IF;
 IF scc.maintenance_assess('DISTANCE','2025-01-01',1000,500,10000,NULL,'2025-01-02')->>'state'<>'UNKNOWN' THEN RAISE EXCEPTION 'decrease';END IF;
 IF scc.maintenance_assess('CONDITION',NULL,NULL,NULL,NULL,NULL,'2025-01-02')->>'state'<>'INSPECT' THEN RAISE EXCEPTION 'condition';END IF;
 IF scc.maintenance_assess(NULL,'2025-01-01',1000,10000,10000,12,'2025-01-02')->>'state'<>'UNKNOWN' THEN RAISE EXCEPTION 'missing rule';END IF;
END $test$;
