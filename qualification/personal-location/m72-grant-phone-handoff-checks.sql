SET ROLE scc_migration_login;
DO $checks$
DECLARE actor uuid:=gen_random_uuid(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid();
 other_actor uuid:=gen_random_uuid(); other_subj uuid:=gen_random_uuid(); other_sid uuid:=gen_random_uuid();
 garage uuid:=gen_random_uuid(); org uuid:=gen_random_uuid(); car uuid:=gen_random_uuid(); per uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); newg uuid:=gen_random_uuid(); attempt uuid:=gen_random_uuid(); dev uuid:=gen_random_uuid();
 wrongdev uuid:=gen_random_uuid(); rid uuid; later uuid; result jsonb;
BEGIN
 INSERT INTO scc."AppUser" VALUES(actor,subj,'ACTIVE'),(other_actor,other_subj,'ACTIVE');
 INSERT INTO scc.fixture_live VALUES(subj,sid),(other_subj,other_sid);
 INSERT INTO scc."Garage" VALUES(garage,'ORGANIZATION');
 INSERT INTO scc."FleetOrganization" VALUES(org,garage,'ACTIVE');
 INSERT INTO scc."Vehicle" VALUES(car,garage,'ACTIVE');
 INSERT INTO scc."VehicleOwnershipPeriod" VALUES(per,car,garage,now()-interval '1 day',NULL);
 INSERT INTO scc.company_vehicle_driver_grant VALUES(g,org,car,per,actor,NULL,NULL,NULL);
 IF scc.b09_m72_company_driver_issue_scope(subj,sid,car,org,per,attempt,repeat('a',64))
    OR scc.home_share_company_grant_context(subj,sid,car,per,org) IS NOT NULL THEN
   RAISE EXCEPTION 'pending grant admitted';
 END IF;
 UPDATE scc.company_vehicle_driver_grant SET accepted_at=now()-interval '1 second' WHERE id=g;
 IF NOT scc.b09_m72_company_grant_android_download(subj,sid,car,per,org) OR
    scc.b09_m72_company_grant_android_download(other_subj,other_sid,car,per,org) OR
    scc.b09_m72_company_grant_android_download(subj,sid,car,per,garage) OR
    scc.home_share_company_grant_context(subj,sid,car,per,org)->>'sharingState' IS DISTINCT FROM 'unavailable'
    OR scc.home_share_company_grant_context(other_subj,other_sid,car,per,org) IS NOT NULL
    OR scc.home_share_company_grant_context(subj,other_sid,car,per,org) IS NOT NULL
    OR scc.home_share_company_grant_context(subj,sid,car,per,garage) IS NOT NULL
    OR scc.home_share_company_grant_context(subj,sid,car,per,g) IS NOT NULL THEN RAISE EXCEPTION 'wrong authority context'; END IF;
 IF NOT scc.b09_m72_company_driver_issue_scope(subj,sid,car,org,per,attempt,repeat('a',64))
   OR scc.b09_m72_android_enrollment_status(subj,sid,attempt,false) IS DISTINCT FROM 'pending'
   OR scc.b09_m72_android_enrollment_status(other_subj,other_sid,attempt,false) IS NOT NULL
   OR scc.b09_m72_android_claim(attempt,repeat('c',64),dev,repeat('b',64),false) IS NOT NULL THEN RAISE EXCEPTION 'invalid issue/claim'; END IF;
 UPDATE scc.company_vehicle_driver_grant SET vehicle_id=gen_random_uuid() WHERE id=g;
 IF scc.b09_m72_android_claim(attempt,repeat('a',64),dev,repeat('b',64),false) IS NOT NULL THEN RAISE EXCEPTION 'moved grant inherited old enrollment'; END IF;
 UPDATE scc.company_vehicle_driver_grant SET vehicle_id=car WHERE id=g;
 TRUNCATE scc.fixture_live; -- reset synthetic sessions, then restore below
 IF scc.b09_m72_android_claim(attempt,repeat('a',64),dev,repeat('b',64),false) IS NOT NULL THEN RAISE EXCEPTION 'expired browser session enrolled'; END IF;
 INSERT INTO scc.fixture_live VALUES(subj,sid),(other_subj,other_sid);
 IF scc.b09_m72_android_claim(attempt,repeat('a',64),dev,repeat('b',64),false) IS DISTINCT FROM dev
   OR scc.b09_m72_android_claim(attempt,repeat('a',64),wrongdev,repeat('c',64),false) IS NOT NULL
   OR scc.b09_m72_android_enrollment_status(subj,sid,attempt,false) IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'honest claim or replay failure'; END IF;
 UPDATE scc."DurableAndroidDevice" SET "enrolledAt"=now()-interval '1 second' WHERE id=dev;
 IF scc.b09_m72_company_driver_issue_scope(subj,sid,car,org,per,gen_random_uuid(),repeat('b',64))
   OR scc.home_share_company_grant_context(subj,sid,car,per,org)->>'deviceId' IS DISTINCT FROM dev::text THEN RAISE EXCEPTION 'already-paired device lost or duplicated'; END IF;
 INSERT INTO scc."DurableAndroidDevice" VALUES(wrongdev,other_actor,repeat('c',64),now()-interval '1 day',now()+interval '1 day',NULL);
 IF scc.home_share_company_grant_issue(subj,sid,wrongdev,car,per,org,'start',true) IS NOT NULL
   OR scc.home_share_company_grant_issue(subj,sid,dev,car,per,org,'start',false) IS NOT NULL
   OR scc.home_share_company_grant_issue(subj,sid,dev,car,per,org,'stop',true) IS NOT NULL THEN RAISE EXCEPTION 'wrong device or consent admitted'; END IF;
 rid:=scc.home_share_company_grant_issue(subj,sid,dev,car,per,org,'start',true);
 IF rid IS NULL OR scc.home_share_company_grant_claim(rid,wrongdev,repeat('c',64)) IS NOT NULL
   OR scc.home_share_company_grant_claim(rid,dev,repeat('c',64)) IS NOT NULL THEN RAISE EXCEPTION 'wrong handset claim'; END IF;
 result:=scc.home_share_company_grant_claim(rid,dev,repeat('b',64));
 IF result IS DISTINCT FROM jsonb_build_object('kind','COMPANY','vehicleId',car,'periodId',per,'scopeId',org,'action','start','audienceOwnerId',NULL)
  OR scc.home_share_company_grant_claim(rid,dev,repeat('b',64)) IS NOT NULL THEN RAISE EXCEPTION 'wrong RC14 response or replay'; END IF;
 INSERT INTO scc."PersonalLocationShare" VALUES(dev,actor,car,per,g,now()-interval '1 minute',now()+interval '1 hour',NULL);
 IF scc.home_share_company_grant_context(subj,sid,car,per,org)->>'sharingState' IS DISTINCT FROM 'sharing' THEN RAISE EXCEPTION 'canonical grant status not visible'; END IF;
 rid:=scc.home_share_company_grant_issue(subj,sid,dev,car,per,org,'start',true);
 later:=scc.home_share_company_grant_issue(subj,sid,dev,car,per,org,'stop',false);
 IF later IS NULL OR scc.home_share_company_grant_claim(rid,dev,repeat('b',64)) IS NOT NULL THEN RAISE EXCEPTION 'new stop failed to supersede start'; END IF;
 UPDATE scc.company_vehicle_driver_grant SET closed_at=clock_timestamp() WHERE id=g;
 INSERT INTO scc.company_vehicle_driver_grant VALUES(newg,org,car,per,actor,now()-interval '1 second',NULL,NULL);
 IF scc.home_share_company_grant_claim(later,dev,repeat('b',64)) IS NOT NULL OR
    scc.home_share_company_grant_context(subj,sid,car,per,org)->>'sharingState' IS DISTINCT FROM 'unavailable'
    THEN RAISE EXCEPTION 'replacement grant inherited stale command/share'; END IF;
 IF has_table_privilege('scc_app_login','scc.company_grant_android_challenge','SELECT') OR
    has_table_privilege('scc_app_login','scc.home_share_company_grant_request','SELECT') OR
    has_function_privilege('authenticated','scc.home_share_company_grant_claim(uuid,uuid,text)','EXECUTE') OR
    has_function_privilege('scc_app_login','scc.b09_m72_lock_grant(uuid,uuid,uuid,uuid,uuid,uuid)','EXECUTE') OR
    NOT has_function_privilege('scc_app_login','scc.home_share_company_grant_claim(uuid,uuid,text)','EXECUTE')
    THEN RAISE EXCEPTION 'unexpected ACL'; END IF;
END $checks$;
SELECT 'SCC_M72_COMPANY_GRANT_PHONE_PG_PASS';
