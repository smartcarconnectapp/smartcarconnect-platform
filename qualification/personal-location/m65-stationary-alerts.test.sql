BEGIN;
-- Synthetic loopback fixtures only. Use server receipt timestamps as the writer would.
CREATE FUNCTION pg_temp.u(i integer) RETURNS uuid LANGUAGE sql AS $$ SELECT ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid $$;
INSERT INTO scc."AppUser" VALUES(pg_temp.u(1),pg_temp.u(11),'ACTIVE'),(pg_temp.u(2),pg_temp.u(12),'ACTIVE'),(pg_temp.u(3),pg_temp.u(13),'ACTIVE');
INSERT INTO scc."Garage" VALUES(pg_temp.u(100),'PERSONAL'),(pg_temp.u(101),'ORGANIZATION');
INSERT INTO scc."Vehicle" VALUES(pg_temp.u(200),pg_temp.u(100),'ACTIVE','Private','Test','A'),(pg_temp.u(201),pg_temp.u(101),'ACTIVE','Company','Test','B');
INSERT INTO scc."VehicleOwnershipPeriod" VALUES(pg_temp.u(300),pg_temp.u(200),pg_temp.u(100),now()-interval '3 days',NULL),(pg_temp.u(301),pg_temp.u(201),pg_temp.u(101),now()-interval '3 days',NULL);
INSERT INTO scc."GarageMembership" VALUES(pg_temp.u(100),pg_temp.u(1),'OWNER','ACTIVE',NULL);
INSERT INTO scc."FleetOrganization" VALUES(pg_temp.u(102),pg_temp.u(101),'ACTIVE');
INSERT INTO scc."FleetMembership" VALUES(pg_temp.u(101),pg_temp.u(2),'OWNER','ACTIVE',NULL),(pg_temp.u(101),pg_temp.u(3),'DRIVER','ACTIVE',NULL);
INSERT INTO scc."DurableAndroidDevice" VALUES(pg_temp.u(410),NULL);
INSERT INTO scc."PersonalLocationShare" VALUES
 (pg_temp.u(400),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(410),NULL,NULL,now()-interval '3 hours',NULL,now()+interval '1 hour'),
 (pg_temp.u(401),pg_temp.u(201),pg_temp.u(301),pg_temp.u(101),pg_temp.u(410),NULL,NULL,now()-interval '3 hours',NULL,now()+interval '1 hour');
DO $$ BEGIN
 IF (SELECT tgenabled FROM pg_trigger WHERE tgrelid='scc."PersonalLocationPoint"'::regclass AND tgname='scc_stationary_after_accepted_fix')<>'D'
 OR has_function_privilege('scc_app_login','scc.owner_stationary_alerts(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean)','EXECUTE') THEN RAISE EXCEPTION 'Gate open by default'; END IF;
END $$;
ALTER TABLE scc."PersonalLocationPoint" ENABLE TRIGGER scc_stationary_after_accepted_fix;
CREATE FUNCTION pg_temp.fix(s integer,i integer,m integer,lat numeric DEFAULT 15.7,acc numeric DEFAULT 100,delay integer DEFAULT 1) RETURNS void LANGUAGE sql AS $$
 INSERT INTO scc."PersonalLocationPoint" VALUES(pg_temp.u(s),pg_temp.u(i),now()-interval '3 hours'+make_interval(mins=>m,secs=>delay),now()-interval '3 hours'+make_interval(mins=>m),lat,100.13,acc)
$$;
DO $$ DECLARE n integer; result jsonb; BEGIN
 PERFORM pg_temp.fix(400,501,1);PERFORM pg_temp.fix(400,502,6,15.70012);PERFORM pg_temp.fix(400,503,11);PERFORM pg_temp.fix(400,504,16);
 IF EXISTS(SELECT 1 FROM scc.stationary_notice) THEN RAISE EXCEPTION 'Early notice'; END IF;
 PERFORM pg_temp.fix(400,505,21);PERFORM pg_temp.fix(400,506,26);PERFORM pg_temp.fix(400,507,31);
 SELECT count(*) INTO n FROM scc.stationary_notice;
 IF n<>1 THEN RAISE EXCEPTION 'Expected exactly one 20 min notice, got %',n; END IF;
 PERFORM pg_temp.fix(400,508,36,15.72);
 PERFORM pg_temp.fix(400,509,49,15.72); -- 13-minute gap resets, not added to elapsed evidence
 PERFORM pg_temp.fix(400,510,54,15.72,150); -- accuracy too low
 PERFORM pg_temp.fix(400,511,59,15.72,100,180); -- late fix
 PERFORM pg_temp.fix(400,512,64,15.72);PERFORM pg_temp.fix(400,513,69,15.72);
 SELECT count(*) INTO n FROM scc.stationary_notice;
 IF n<>1 THEN RAISE EXCEPTION 'Gap, movement or stale samples fired'; END IF;
 -- A noisy fix or a long gap must not create a duplicate notice in an already-notified area.
 PERFORM pg_temp.fix(401,540,1);PERFORM pg_temp.fix(401,541,6);PERFORM pg_temp.fix(401,542,11);
 PERFORM pg_temp.fix(401,543,16);PERFORM pg_temp.fix(401,544,21);
 PERFORM pg_temp.fix(401,545,26,15.7,160);PERFORM pg_temp.fix(401,546,41);
 PERFORM pg_temp.fix(401,547,46);PERFORM pg_temp.fix(401,548,51);PERFORM pg_temp.fix(401,549,56);PERFORM pg_temp.fix(401,550,61);
 SELECT count(*) INTO n FROM scc.stationary_notice;
 IF n<>2 THEN RAISE EXCEPTION 'Company notice missing or repeated after noisy data'; END IF;
 UPDATE scc."PersonalLocationShare" SET "stoppedAt"=now() WHERE id=pg_temp.u(400);
 PERFORM pg_temp.fix(400,514,74,15.72);PERFORM pg_temp.fix(400,515,79,15.72);PERFORM pg_temp.fix(400,516,84,15.72);
 SELECT count(*) INTO n FROM scc.stationary_notice;
 IF n<>2 THEN RAISE EXCEPTION 'Stopped share fired'; END IF;

 result:=scc.owner_stationary_alerts(pg_temp.u(13),pg_temp.u(13),'COMPANY',pg_temp.u(201),pg_temp.u(301),pg_temp.u(102),'set',5,false);
 IF result->>'status'<>'denied' THEN RAISE EXCEPTION 'Driver could set owner preferences'; END IF;
 result:=scc.owner_stationary_alerts(pg_temp.u(12),pg_temp.u(13),'COMPANY',pg_temp.u(201),pg_temp.u(301),pg_temp.u(102),'get',NULL,NULL);
 IF result->>'status'<>'denied' THEN RAISE EXCEPTION 'Wrong session could read'; END IF;
 result:=scc.owner_stationary_alerts(pg_temp.u(12),pg_temp.u(12),'COMPANY',pg_temp.u(201),pg_temp.u(301),pg_temp.u(102),'set',10,false);
 IF result->>'status'<>'ready' OR result->>'enabled'<>'false' THEN RAISE EXCEPTION 'Owner could not disable independently'; END IF;
 PERFORM pg_temp.fix(401,521,1);PERFORM pg_temp.fix(401,522,6);PERFORM pg_temp.fix(401,523,11);PERFORM pg_temp.fix(401,524,16);PERFORM pg_temp.fix(401,525,21);
 SELECT count(*) INTO n FROM scc.stationary_notice;
 IF n<>2 THEN RAISE EXCEPTION 'Disabled company vehicle fired'; END IF;

 result:=scc.owner_stationary_alerts(pg_temp.u(11),pg_temp.u(11),NULL,NULL,NULL,NULL,'inbox',NULL,NULL);
 IF jsonb_array_length(result->'events')<>1 OR result#>>'{events,0,label}'<>'Private' OR result#>>'{events,0,observedMinutes}'<>'20' THEN RAISE EXCEPTION 'Private owner inbox missing notice'; END IF;
 result:=scc.owner_stationary_alerts(pg_temp.u(12),pg_temp.u(12),NULL,NULL,NULL,NULL,'inbox',NULL,NULL);
 IF jsonb_array_length(result->'events')<>1 OR result#>>'{events,0,label}'<>'Company' THEN RAISE EXCEPTION 'Company owner saw wrong vehicle'; END IF;
 UPDATE scc."GarageMembership" SET "revokedAt"=now() WHERE "userId"=pg_temp.u(1);
 result:=scc.owner_stationary_alerts(pg_temp.u(11),pg_temp.u(11),NULL,NULL,NULL,NULL,'inbox',NULL,NULL);
 IF jsonb_array_length(result->'events')<>0 THEN RAISE EXCEPTION 'Revoked owner saw notice'; END IF;
END $$;
-- Signal-loss scanner: sharing state is distinct from a parked observation.
UPDATE scc."GarageMembership" SET "revokedAt"=NULL WHERE "userId"=pg_temp.u(1);
UPDATE scc."DurableAndroidDevice" SET "userId"=pg_temp.u(1),"expiresAt"=now()+interval '1 day' WHERE id=pg_temp.u(410);
INSERT INTO scc."DurableAndroidDevice" VALUES(pg_temp.u(411),now(),pg_temp.u(1),now()+interval '1 day');
INSERT INTO scc."PersonalLocationShare" VALUES
 (pg_temp.u(402),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(410),NULL,NULL,now()-interval '40 minutes',NULL,now()+interval '1 hour'),
 (pg_temp.u(403),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(410),NULL,NULL,now()-interval '21 minutes',NULL,now()+interval '1 hour'),
 (pg_temp.u(404),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(410),NULL,NULL,now()-interval '41 minutes',now()-interval '25 minutes',now()+interval '1 hour'),
 (pg_temp.u(405),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(410),NULL,NULL,now()-interval '41 minutes',NULL,now()-interval '1 minute'),
 (pg_temp.u(406),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(411),NULL,NULL,now()-interval '41 minutes',NULL,now()+interval '1 hour');
INSERT INTO scc."PersonalLocationPoint" VALUES(pg_temp.u(402),pg_temp.u(580),now()-interval '7 minutes',now()-interval '7 minutes',15.7,100.13,100);
DO $gap$ DECLARE made integer; r jsonb; BEGIN
 SELECT scc.stationary_scan_signal_gaps() INTO made;
 IF made<>1 THEN RAISE EXCEPTION 'Expected one silent active session, got %',made; END IF;
 IF NOT EXISTS(SELECT FROM scc.location_gap_notice WHERE share_id=pg_temp.u(403)) THEN RAISE EXCEPTION 'Did not warn for no first fix after opt-in'; END IF;
 SELECT scc.stationary_scan_signal_gaps() INTO made;
 IF made<>0 THEN RAISE EXCEPTION 'Repeated same silence'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(pg_temp.u(403),pg_temp.u(581),now(),now(),15.7,100.13,100);
 SELECT scc.stationary_scan_signal_gaps() INTO made;
 IF made<>0 THEN RAISE EXCEPTION 'A fresh fix should clear the gap'; END IF;
 -- Separate new gap after a new receipt, simulated by moving only the test clock evidence.
 UPDATE scc."PersonalLocationShare" SET "startedAt"=now()-interval '1 hour' WHERE id=pg_temp.u(403);
 UPDATE scc."PersonalLocationPoint" SET "occurredAt"=now()-interval '20 minutes 2 seconds',"receivedAt"=now()-interval '20 minutes 1 second' WHERE "eventId"=pg_temp.u(581);
 SELECT scc.stationary_scan_signal_gaps() INTO made;
 IF made<>1 THEN RAISE EXCEPTION 'A later gap was not re-armed'; END IF;
 r:=scc.owner_stationary_alerts(pg_temp.u(11),pg_temp.u(11),NULL,NULL,NULL,NULL,'inbox',NULL,NULL);
 IF (SELECT count(*) FROM jsonb_array_elements(r->'events') e WHERE e->>'kind'='signal_lost')<>2
 OR (SELECT count(*) FROM jsonb_array_elements(r->'events') e WHERE e->>'kind'='stationary')<>1 THEN RAISE EXCEPTION 'Alert kinds mixed up'; END IF;
 IF has_function_privilege('scc_app_login','scc.stationary_scan_signal_gaps()','EXECUTE') THEN RAISE EXCEPTION 'App can invoke scheduler function'; END IF;
END $gap$;

ROLLBACK;
