DO $$
DECLARE usr uuid:='10000000-0000-4000-a000-000000000001'; subj uuid:='10000000-0000-4000-a000-000000000002'; sid uuid:='10000000-0000-4000-a000-000000000003'; car uuid:='10000000-0000-4000-a000-000000000004'; per uuid:='10000000-0000-4000-a000-000000000005'; sc uuid:='10000000-0000-4000-a000-000000000006'; d1 uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); rid uuid; newer uuid;
BEGIN
 INSERT INTO scc."AppUser" VALUES(usr,subj,'ACTIVE');
 INSERT INTO scc.fixture_session VALUES(sid);
 INSERT INTO scc."DurableAndroidDevice" VALUES(d1,usr,repeat('a',64),NULL,now()+interval '1 day'),(d2,usr,repeat('b',64),NULL,now()+interval '1 day');
 IF scc.home_share_issue(subj,sid,d1,'PERSONAL',car,per,sc,'start',NULL,false) IS NOT NULL THEN RAISE 'Started without consent'; END IF;
 IF scc.home_share_issue(subj,sid,d1,'PERSONAL',gen_random_uuid(),per,sc,'start',NULL,true) IS NOT NULL THEN RAISE 'Wrong vehicle'; END IF;
 rid:=scc.home_share_issue(subj,sid,d1,'PERSONAL',car,per,sc,'start',NULL,true);
 IF rid IS NULL THEN RAISE 'No issue'; END IF;
 IF scc.home_share_claim(rid,d2,repeat('b',64)) IS NOT NULL OR scc.home_share_claim(rid,d1,repeat('b',64)) IS NOT NULL THEN RAISE 'Wrong handset'; END IF;
 IF (scc.home_share_claim(rid,d1,repeat('a',64))->>'vehicleId') IS DISTINCT FROM car::text THEN RAISE 'No correct claim'; END IF;
 IF scc.home_share_claim(rid,d1,repeat('a',64)) IS NOT NULL THEN RAISE 'Command replayed'; END IF;
 rid:=scc.home_share_issue(subj,sid,d1,'PERSONAL',car,per,sc,'start',NULL,true);
 newer:=scc.home_share_issue(subj,sid,d1,'PERSONAL',car,per,sc,'stop',NULL,false);
 IF newer IS NULL OR scc.home_share_claim(rid,d1,repeat('a',64)) IS NOT NULL THEN RAISE 'New stop left old start pending'; END IF;
 DELETE FROM scc.fixture_session WHERE id=sid;
 IF scc.home_share_claim(newer,d1,repeat('a',64)) IS NOT NULL THEN RAISE 'Revoked session accepted'; END IF;
 INSERT INTO scc.fixture_session VALUES(sid);
 rid:=scc.home_share_issue(subj,sid,d1,'PERSONAL',car,per,sc,'start',NULL,true);
 UPDATE scc.home_share_request SET issued_at=now()-interval '2 min', expires_at=now()-interval '30 seconds' WHERE id=rid;
 IF scc.home_share_claim(rid,d1,repeat('a',64)) IS NOT NULL THEN RAISE 'Expired request accepted'; END IF;
 IF has_table_privilege('scc_app_login','scc.home_share_request','SELECT') OR has_function_privilege('authenticated','scc.home_share_claim(uuid,uuid,text)','EXECUTE') THEN RAISE 'Unexpected grant'; END IF;
END $$;
SELECT 'SCC_HOME_SHARE_HANDOFF_PG_PASS';
