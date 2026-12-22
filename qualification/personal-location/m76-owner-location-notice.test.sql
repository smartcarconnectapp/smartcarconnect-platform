RESET ROLE;
BEGIN;
CREATE FUNCTION pg_temp.u(i integer) RETURNS uuid LANGUAGE sql AS $$SELECT ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid$$;
INSERT INTO scc."AppUser" VALUES(pg_temp.u(1),pg_temp.u(11),'ACTIVE'),(pg_temp.u(2),pg_temp.u(12),'ACTIVE'),(pg_temp.u(3),pg_temp.u(13),'ACTIVE'),(pg_temp.u(4),pg_temp.u(14),'ACTIVE');
INSERT INTO scc."Garage" VALUES(pg_temp.u(100),'PERSONAL'),(pg_temp.u(101),'ORGANIZATION');
INSERT INTO scc."Vehicle" VALUES(pg_temp.u(200),pg_temp.u(100),'ACTIVE','Private','Test','A'),(pg_temp.u(201),pg_temp.u(101),'ACTIVE','Company','Test','B');
INSERT INTO scc."VehicleOwnershipPeriod" VALUES(pg_temp.u(300),pg_temp.u(200),pg_temp.u(100),now()-interval '3 days',NULL),(pg_temp.u(301),pg_temp.u(201),pg_temp.u(101),now()-interval '3 days',NULL);
INSERT INTO scc."GarageMembership" VALUES(pg_temp.u(100),pg_temp.u(1),'OWNER','ACTIVE',NULL);
INSERT INTO scc."FleetOrganization" VALUES(pg_temp.u(102),pg_temp.u(101),'ACTIVE');
INSERT INTO scc."FleetMembership" VALUES(pg_temp.u(101),pg_temp.u(2),'OWNER','ACTIVE',NULL),(pg_temp.u(101),pg_temp.u(3),'OWNER','ACTIVE',NULL),(pg_temp.u(101),pg_temp.u(4),'DRIVER','ACTIVE',NULL);
INSERT INTO scc."DurableAndroidDevice" VALUES(pg_temp.u(410),NULL);
INSERT INTO scc."PersonalLocationShare" VALUES(pg_temp.u(400),pg_temp.u(200),pg_temp.u(300),pg_temp.u(100),pg_temp.u(410),NULL,NULL),(pg_temp.u(401),pg_temp.u(201),pg_temp.u(301),pg_temp.u(101),pg_temp.u(410),NULL,NULL);
INSERT INTO scc.stationary_notice VALUES(pg_temp.u(501),pg_temp.u(400),now()-interval '12 minutes',20);
INSERT INTO scc.location_gap_notice VALUES(pg_temp.u(502),pg_temp.u(401),now()-interval '10 minutes',20);
DO $$DECLARE r jsonb; t text; BEGIN
 IF NOT has_function_privilege('scc_app_login','scc.owner_location_notice_inbox(uuid,uuid,uuid,text)','EXECUTE')
 OR has_function_privilege('anon','scc.owner_location_notice_inbox(uuid,uuid,uuid,text)','EXECUTE')
 OR has_function_privilege('authenticated','scc.owner_location_notice_inbox(uuid,uuid,uuid,text)','EXECUTE')
 OR has_function_privilege('service_role','scc.owner_location_notice_inbox(uuid,uuid,uuid,text)','EXECUTE')
 OR has_table_privilege('scc_app_login','scc.location_notice_ack','SELECT,INSERT,UPDATE,DELETE')
 OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='scc.location_notice_ack'::regclass)
 THEN RAISE EXCEPTION 'grant boundary failed'; END IF;
 r:=scc.owner_location_notice_inbox(pg_temp.u(11),pg_temp.u(11),NULL,NULL);
 IF jsonb_array_length(r->'events')<>1 OR r#>>'{events,0,label}'<>'Private' OR r#>'{events,0,acknowledgedAt}' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'private read failed: %',r; END IF;
 IF scc.owner_location_notice_inbox(pg_temp.u(11),pg_temp.u(12),pg_temp.u(501),'stationary')->>'status'<>'denied'
 OR scc.owner_location_notice_inbox(pg_temp.u(11),pg_temp.u(11),pg_temp.u(502),'signal_lost')->>'status'<>'denied'
 OR scc.owner_location_notice_inbox(pg_temp.u(14),pg_temp.u(14),pg_temp.u(502),'signal_lost')->>'status'<>'denied'
 OR scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),pg_temp.u(502),'stationary')->>'status'<>'denied'
 OR scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),pg_temp.u(502),'bad')->>'status'<>'invalid'
 THEN RAISE EXCEPTION 'cross audience/wrong session/driver/type accepted'; END IF;
 r:=scc.owner_location_notice_inbox(pg_temp.u(11),pg_temp.u(11),pg_temp.u(501),'stationary');
 IF r->>'status'<>'ready' OR r->>'acknowledgedAt' IS NULL THEN RAISE EXCEPTION 'private acknowledgement failed'; END IF;
 r:=scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),pg_temp.u(502),'signal_lost');t:=r->>'acknowledgedAt';
 IF r->>'status'<>'ready' OR t IS NULL THEN RAISE EXCEPTION 'company acknowledgement failed'; END IF;
 IF scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),pg_temp.u(502),'signal_lost')->>'acknowledgedAt' IS DISTINCT FROM t THEN RAISE EXCEPTION 'retry changed timestamp'; END IF;
 r:=scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),NULL,NULL);
 IF r#>>'{events,0,acknowledgedAt}' IS DISTINCT FROM t THEN RAISE EXCEPTION 'acknowledgement not durable'; END IF;
 r:=scc.owner_location_notice_inbox(pg_temp.u(13),pg_temp.u(13),NULL,NULL);
 IF r#>'{events,0,acknowledgedAt}' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'different owner ack leaked'; END IF;
 INSERT INTO scc.location_gap_notice VALUES(pg_temp.u(503),pg_temp.u(401),now(),20);
 r:=scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),NULL,NULL);
 IF r#>>'{events,0,id}'<>pg_temp.u(503)::text OR r#>'{events,0,acknowledgedAt}' IS DISTINCT FROM 'null'::jsonb
 OR r#>>'{events,1,acknowledgedAt}' IS DISTINCT FROM t THEN RAISE EXCEPTION 'new incident suppressed or history removed'; END IF;
 IF (SELECT count(*) FROM scc.location_gap_notice)<>2 OR (SELECT count(*) FROM scc.stationary_notice)<>1 THEN RAISE EXCEPTION 'notice data mutated'; END IF;
 UPDATE scc."FleetMembership" SET "revokedAt"=now() WHERE "userId"=pg_temp.u(2);
 IF scc.owner_location_notice_inbox(pg_temp.u(12),pg_temp.u(12),pg_temp.u(503),'signal_lost')->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked owner can acknowledge'; END IF;
 DELETE FROM scc.location_gap_notice WHERE id=pg_temp.u(502);
 IF EXISTS(SELECT 1 FROM scc.location_notice_ack WHERE gap_notice_id=pg_temp.u(502)) THEN RAISE EXCEPTION 'retention did not cascade'; END IF;
END $$;
ROLLBACK;
SELECT 'M76_OWNER_ACK_EXACT_AUTHORIZATION_RETENTION_PASS';
