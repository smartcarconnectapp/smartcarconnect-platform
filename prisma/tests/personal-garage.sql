BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000011'),('00000000-0000-4000-8000-000000000012');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000011'),('10000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000012');

INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt") VALUES('30000000-0000-4000-8000-000000000011','ci-make','CI Make','ACTIVE',now()),('30000000-0000-4000-8000-000000000012','ci-make2','CI Other','ACTIVE',now());
INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt") VALUES('31000000-0000-4000-8000-000000000011','30000000-0000-4000-8000-000000000011','ci-model','CI Model','ACTIVE',now());
INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES('32000000-0000-4000-8000-000000000011','isolated fixture','urn:ci:fixture',now(),'VERIFIED',now());
INSERT INTO scc."VehicleVariant"(id,"modelId",code,market,"yearFrom","yearTo","evidenceId",status,"updatedAt") VALUES('33000000-0000-4000-8000-000000000011','31000000-0000-4000-8000-000000000011','ci-variant','TH',2000,2010,'32000000-0000-4000-8000-000000000011','ACTIVE',now()),('33000000-0000-4000-8000-000000000012','31000000-0000-4000-8000-000000000011','ci-unverified','TH',2000,2010,NULL,'ACTIVE',now());
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000011'; b uuid:='00000000-0000-4000-8000-000000000012'; sa uuid:='10000000-0000-4000-8000-000000000011'; sb uuid:='10000000-0000-4000-8000-000000000012'; v uuid:='20000000-0000-4000-8000-000000000011'; w uuid:='20000000-0000-4000-8000-000000000012'; d jsonb:='{"make":"Toyota","model":"Fortuner","modelYear":2008,"vehicleType":"CAR"}'; r jsonb; g uuid; pid uuid;
BEGIN
 IF scc.identity_admit(a,sa)->>'status'<>'active' OR scc.identity_admit(b,sb)->>'status'<>'active' THEN RAISE EXCEPTION 'identity admission'; END IF;
 r:=scc.personal_garage(a,sa,'list',NULL,NULL);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'vehicles')<>0 THEN RAISE EXCEPTION 'empty list'; END IF;
 r:=scc.personal_garage(a,sa,'create',v,d);
 IF r->>'status'<>'ready' OR r->>'selectedVehicleId'<>v::text OR jsonb_array_length(r->'vehicles')<>1 THEN RAISE EXCEPTION 'first vehicle %',r; END IF;
 g:=(r->>'garageId')::uuid;pid:=(r->'vehicles'->0->>'periodId')::uuid;
 r:=scc.personal_garage(a,sa,'create',v,d);
 IF r->>'garageId'<>g::text OR jsonb_array_length(r->'vehicles')<>1 OR r->'vehicles'->0->>'periodId'<>pid::text THEN RAISE EXCEPTION 'duplicate create'; END IF;
 r:=scc.personal_garage(a,sa,'create',w,'{"nickname":"Second"}');
 IF r->>'selectedVehicleId'<>w::text OR jsonb_array_length(r->'vehicles')<>2 THEN RAISE EXCEPTION 'multiple vehicles'; END IF;
 IF scc.personal_garage(a,sa,'select',v,NULL)->>'selectedVehicleId'<>v::text THEN RAISE EXCEPTION 'select'; END IF;
 IF scc.personal_garage(a,sa,'list',NULL,NULL)->>'selectedVehicleId'<>v::text THEN RAISE EXCEPTION 'persistent selection'; END IF;
 IF scc.personal_garage(a,sa,'edit',v,d||'{"nickname":"Updated"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'edit'; END IF;
 IF scc.personal_garage(a,sa,'archive',v,NULL)->>'selectedVehicleId'<>w::text THEN RAISE EXCEPTION 'archive fallback'; END IF;
 IF scc.personal_garage(a,sa,'restore',v,NULL)->>'status'<>'ready' THEN RAISE EXCEPTION 'restore'; END IF;
 IF jsonb_array_length(scc.personal_garage(b,sb,'list',NULL,NULL)->'vehicles')<>0 THEN RAISE EXCEPTION 'cross user list'; END IF;
 IF scc.personal_garage(b,sb,'edit',v,d)->>'status'<>'denied' OR scc.personal_garage(b,sb,'create',v,d)->>'status'<>'denied' OR scc.personal_garage(b,sb,'select',v,NULL)->>'status'<>'denied' OR scc.personal_garage(b,sb,'archive',v,NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign mutation'; END IF;
 IF scc.personal_garage(a,sb,'list',NULL,NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign session'; END IF;
 IF scc.personal_garage(a,sa,'create',gen_random_uuid(),'{"nickname":"x","garageId":"x"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'client garage injection'; END IF;

 r:=scc.personal_garage(a,sa,'list',NULL,NULL);
 IF jsonb_array_length(r->'catalog'->'variants')<>1 THEN RAISE EXCEPTION 'catalog evidence selection'; END IF;
 IF scc.personal_garage(a,sa,'edit',v,'{"makeId":"30000000-0000-4000-8000-000000000012","modelId":"31000000-0000-4000-8000-000000000011"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'cross make model'; END IF;
 IF scc.personal_garage(a,sa,'edit',v,'{"makeId":"30000000-0000-4000-8000-000000000011","modelId":"31000000-0000-4000-8000-000000000011","variantId":"33000000-0000-4000-8000-000000000012"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'unverified variant'; END IF;
 IF scc.personal_garage(a,sa,'edit',v,'{"makeId":"30000000-0000-4000-8000-000000000011","modelId":"31000000-0000-4000-8000-000000000011","variantId":"33000000-0000-4000-8000-000000000011","modelYear":2020}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'year mismatch'; END IF;
 r:=scc.personal_garage(a,sa,'edit',v,'{"makeId":"30000000-0000-4000-8000-000000000011","modelId":"31000000-0000-4000-8000-000000000011","variantId":"33000000-0000-4000-8000-000000000011","modelYear":2008}');
 IF r->>'status'<>'ready' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=v::text AND x->>'catalogVariant'='ci-variant') THEN RAISE EXCEPTION 'valid catalog selection'; END IF;
 IF scc.personal_garage(a,sa,'edit',v,d)->>'status'<>'ready' THEN RAISE EXCEPTION 'manual fallback'; END IF;
 r:=scc.personal_vehicle_identifiers(a,sa,v,'read',NULL);
 IF r->>'status'<>'ready' OR r->>'registrationCiphertext' IS NOT NULL THEN RAISE EXCEPTION 'empty identifiers'; END IF;
 IF scc.personal_vehicle_identifiers(a,sa,v,'write','{"registrationCiphertext":"plaintext","vinCiphertext":null,"keyVersion":"v1"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'plaintext accepted'; END IF;
 r:=scc.personal_vehicle_identifiers(a,sa,v,'write','{"registrationCiphertext":"v1.AAAAAAAAAAAAAAAA.AAAAAAAAAAAAAAAAAAAAAA.AAAA","vinCiphertext":null,"keyVersion":"v1"}');
 IF r->>'status'<>'ready' OR r->>'registrationCiphertext' IS DISTINCT FROM 'v1.AAAAAAAAAAAAAAAA.AAAAAAAAAAAAAAAAAAAAAA.AAAA' THEN RAISE EXCEPTION 'encrypted storage'; END IF;
 IF scc.personal_vehicle_identifiers(b,sb,v,'read',NULL)->>'status'<>'denied' OR scc.personal_vehicle_identifiers(b,sb,v,'write','{"registrationCiphertext":null,"vinCiphertext":null,"keyVersion":"v1"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign private identifiers'; END IF;
 IF scc.personal_garage(a,sa,'list',NULL,NULL)::text LIKE '%registrationCiphertext%' THEN RAISE EXCEPTION 'list private leak'; END IF;
 BEGIN PERFORM id FROM scc."VehiclePrivateIdentifier"; RAISE EXCEPTION 'raw identifier access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM id FROM scc."Vehicle";RAISE EXCEPTION 'raw vehicle access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $test$;
RESET ROLE;
DO $test$ BEGIN
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id IN ('20000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000012'))<>2 THEN RAISE EXCEPTION 'vehicle count'; END IF;
 IF (SELECT count(*) FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId" IN ('20000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000012'))<>2 THEN RAISE EXCEPTION 'ownership count'; END IF;
 IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id IN ('20000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000012') AND ("makeId" IS NOT NULL OR "modelId" IS NOT NULL OR "variantId" IS NOT NULL)) THEN RAISE EXCEPTION 'unverified catalog mutation'; END IF;
 IF has_function_privilege('anon','scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') OR has_function_privilege('service_role','scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'unexpected public grant'; END IF;
END $test$;
UPDATE scc."GarageMembership" SET status='REVOKED',"revokedAt"=now() WHERE "userId"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000011');
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.personal_garage('00000000-0000-4000-8000-000000000011','10000000-0000-4000-8000-000000000011','list',NULL,NULL)->>'status'<>'denied' OR scc.personal_vehicle_identifiers('00000000-0000-4000-8000-000000000011','10000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000011','read',NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked owner admitted'; END IF;
END $test$;
RESET ROLE;
UPDATE scc."GarageMembership" SET status='ACTIVE',"revokedAt"=NULL WHERE "userId"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000011');
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000011';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN IF scc.personal_garage('00000000-0000-4000-8000-000000000011','10000000-0000-4000-8000-000000000011','list',NULL,NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked session admitted'; END IF; END $test$;
RESET ROLE;
ROLLBACK;
SELECT 'A02 isolated garage boundary PASS' AS evidence;

-- A13 independently exercised on the disposable schema after existing A02 proof.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000131'),('00000000-0000-4000-8000-000000000132'),('00000000-0000-4000-8000-000000000133');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000131','00000000-0000-4000-8000-000000000131'),('10000000-0000-4000-8000-000000000132','00000000-0000-4000-8000-000000000132'),('10000000-0000-4000-8000-000000000133','00000000-0000-4000-8000-000000000133');
SET LOCAL ROLE scc_app_login;
DO $family_test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000131'; b uuid:='00000000-0000-4000-8000-000000000132'; c uuid:='00000000-0000-4000-8000-000000000133';
 sa uuid:='10000000-0000-4000-8000-000000000131'; sb uuid:='10000000-0000-4000-8000-000000000132'; sc uuid:='10000000-0000-4000-8000-000000000133';
 v uuid:='20000000-0000-4000-8000-000000000131'; w uuid:='20000000-0000-4000-8000-000000000132';
 inv uuid:='30000000-0000-4000-8000-000000000131'; inv2 uuid:='30000000-0000-4000-8000-000000000132';
 target uuid; r jsonb; invite jsonb; pay jsonb; fuel jsonb; service jsonb; own jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status'<>'active' OR scc.identity_admit(c,sc)->>'status'<>'active' THEN RAISE EXCEPTION 'family identity'; END IF;
 target:=(scc.identity_admit(b,sb)->>'accountId')::uuid;
 IF target IS NULL THEN RAISE EXCEPTION 'family recipient'; END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"nickname":"Family fixture"}')->>'status'<>'ready' OR scc.personal_garage(a,sa,'create',w,'{"nickname":"Private second car"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'family vehicles'; END IF;
 invite:=jsonb_build_object('action','invite','vehicleId',v,'recipientCode',target,'role','VIEWER','inviteId',inv);
 IF scc.a13_family(a,sb,invite)->>'status'<>'denied' OR scc.a13_family(c,sc,invite)->>'status'<>'denied' OR scc.a13_family(a,sa,invite||'{"role":"OWNER"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'invite authorization'; END IF;
 r:=scc.a13_family(a,sa,invite);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'outgoing')<>1 OR r->'outgoing'->0->>'state'<>'PENDING' THEN RAISE EXCEPTION 'invite pending %',r; END IF;
 IF jsonb_array_length(scc.a13_family(a,sa,invite)->'outgoing')<>1 THEN RAISE EXCEPTION 'invite idempotency'; END IF;
 IF scc.personal_usage(b,sb,v,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'pending access'; END IF;
 IF jsonb_array_length(scc.a13_family(c,sc,'{"action":"list"}')->'incoming')<>0 OR scc.a13_family(c,sc,jsonb_build_object('action','accept','inviteId',inv))->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign invitation'; END IF;
 IF scc.a13_family(a,sa,jsonb_build_object('action','accept','inviteId',inv))->>'status'<>'denied' THEN RAISE EXCEPTION 'owner accepted on recipient behalf'; END IF;
 r:=scc.a13_family(b,sb,jsonb_build_object('action','accept','inviteId',inv));
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'shared')<>1 OR r->'shared'->0->>'role'<>'VIEWER' THEN RAISE EXCEPTION 'accept %',r; END IF;
 IF scc.personal_usage(b,sb,v,'{"action":"list"}')->>'status'<>'ready' OR scc.personal_services(b,sb,v,'{"action":"list"}')->>'status'<>'ready' THEN RAISE EXCEPTION 'viewer read'; END IF;
 r:=scc.personal_maintenance(b,sb,v,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'items')=0 OR r->'warranties'<>'[]'::jsonb OR r->'eligible'<>'[]'::jsonb OR EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') x WHERE x ?| ARRAY['evidence','planRevision','conditionNotes']) THEN RAISE EXCEPTION 'family care projection %',r; END IF;
 IF scc.personal_maintenance(b,sb,v,'{"action":"setPlan"}')->>'status'<>'denied' OR scc.personal_maintenance(b,sb,w,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'family plan write or foreign care'; END IF;
 IF scc.personal_usage(b,sb,v,'{"action":"odometer"}')->>'status'<>'denied' OR scc.personal_services(b,sb,v,'{"action":"record"}')->>'status'<>'denied' OR scc.personal_expenses(b,sb,v,'{"action":"record","period":"2025","scope":"vehicle"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'viewer write'; END IF;
 IF scc.personal_expenses(b,sb,v,'{"action":"list","period":"2025","scope":"all"}')->>'status'<>'denied' OR scc.personal_usage(b,sb,w,'{"action":"list"}')->>'status'<>'denied' OR scc.personal_vehicle_identifiers(b,sb,v,'read',NULL)->>'status'<>'denied' OR scc.personal_garage(b,sb,'archive',v,NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'shared privacy'; END IF;
 IF scc.a13_family(b,sb,invite||jsonb_build_object('role','EDITOR','inviteId',inv2))->>'status'<>'denied' THEN RAISE EXCEPTION 'self escalation'; END IF;
 IF scc.a13_family(a,sa,invite||jsonb_build_object('role','EDITOR','inviteId',inv2))->>'status'<>'conflict' THEN RAISE EXCEPTION 'active grant silently changed'; END IF;
 IF scc.a13_family(a,sa,jsonb_build_object('action','revoke','inviteId',inv))->>'status'<>'ready' OR scc.personal_usage(b,sb,v,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'revocation with existing session'; END IF;
 IF scc.a13_family(b,sb,jsonb_build_object('action','accept','inviteId',inv))->>'status'<>'conflict' THEN RAISE EXCEPTION 'revoked invite replay'; END IF;
 IF scc.a13_family(a,sa,invite||jsonb_build_object('role','EDITOR','inviteId',inv2))->>'status'<>'ready' THEN RAISE EXCEPTION 'editor reinvite'; END IF;
 IF scc.a13_family(b,sb,jsonb_build_object('action','accept','inviteId',inv2))->'shared'->0->>'role'<>'EDITOR' THEN RAISE EXCEPTION 'editor accept'; END IF;
 pay:='{"action":"record","period":"2025","scope":"vehicle","requestId":"40000000-0000-4000-8000-000000000131","occurredAt":"2025-06-01T00:00:00Z","amount":"125.50","category":"CAR_WASH"}';
 fuel:='{"action":"fuel","requestId":"40000000-0000-4000-8000-000000000132","occurredAt":"2025-06-02T00:00:00Z","amount":"500.00","odometerKm":"1000"}';
 service:='{"action":"record","requestId":"40000000-0000-4000-8000-000000000133","performedAt":"2025-06-03T00:00:00Z","workType":"fixture service","noPayment":"true"}';
 IF scc.personal_expenses(b,sb,v,pay)->>'status'<>'ready' OR scc.personal_expenses(b,sb,v,pay)->>'replayed'<>'true' THEN RAISE EXCEPTION 'shared expense replay'; END IF;
 IF scc.personal_usage(b,sb,v,fuel)->>'status'<>'ready' OR scc.personal_usage(b,sb,v,fuel)->>'replayed'<>'true' THEN RAISE EXCEPTION 'shared energy replay'; END IF;
 IF scc.personal_services(b,sb,v,service)->>'status'<>'ready' OR scc.personal_services(b,sb,v,service)->>'replayed'<>'true' THEN RAISE EXCEPTION 'shared service replay'; END IF;
 IF scc.personal_services(b,sb,v,service||'{"warranties":[{}]}')->>'status'<>'denied' OR scc.personal_usage(b,sb,v,'{"action":"reset"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'restricted editor action'; END IF;
 own:=scc.personal_expenses(a,sa,v,'{"action":"list","period":"2025","scope":"vehicle"}');
 IF own->>'count'<>'2' OR own->'totals'->0->>'amount'<>'625.50' THEN RAISE EXCEPTION 'canonical expense once %',own; END IF;
 IF scc.personal_garage(a,sa,'archive',v,NULL)->>'status'<>'ready' OR scc.personal_garage(a,sa,'restore',v,NULL)->>'status'<>'ready' OR scc.personal_usage(b,sb,v,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'archive restored share'; END IF;
 IF scc.a13_family(a,sa,invite)->>'status'<>'conflict' THEN RAISE EXCEPTION 'historical invite replay'; END IF;
END $family_test$;
RESET ROLE;
-- Expiry uses an actually expired isolated grant, not a modified production clock.
SET LOCAL ROLE scc_app_login;
DO $expiry$
DECLARE target uuid;
BEGIN
 target:=(scc.identity_admit('00000000-0000-4000-8000-000000000132','10000000-0000-4000-8000-000000000132')->>'accountId')::uuid;
 IF scc.a13_family('00000000-0000-4000-8000-000000000131','10000000-0000-4000-8000-000000000131',jsonb_build_object('action','invite','vehicleId','20000000-0000-4000-8000-000000000131','recipientCode',target,'role','VIEWER','inviteId','30000000-0000-4000-8000-000000000136'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'expiry fixture grant'; END IF;
END $expiry$;
RESET ROLE;
UPDATE scc."VehicleMembership" SET "shareExpiresAt"=clock_timestamp()-interval '1 second' WHERE "shareInviteId"='30000000-0000-4000-8000-000000000136';
SET LOCAL ROLE scc_app_login;
DO $expiry$
DECLARE b uuid:='00000000-0000-4000-8000-000000000132';sb uuid:='10000000-0000-4000-8000-000000000132';v uuid:='20000000-0000-4000-8000-000000000131';
BEGIN
 IF scc.a13_family(b,sb,'{"action":"accept","inviteId":"30000000-0000-4000-8000-000000000136"}')->>'status' IS DISTINCT FROM 'conflict' OR scc.personal_usage(b,sb,v,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' OR jsonb_array_length(scc.a13_family(b,sb,'{"action":"list"}')->'incoming') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'expired grant admitted'; END IF;
END $expiry$;
RESET ROLE;
DO $family_verify$
BEGIN
 IF (SELECT count(*) FROM scc."Expense" WHERE id IN ('40000000-0000-4000-8000-000000000131','40000000-0000-4000-8000-000000000132') AND "recordedById"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000132'))<>2 THEN RAISE EXCEPTION 'editor attribution'; END IF;
 IF has_function_privilege('anon','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('service_role','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.a13_shared_scope(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'family ACL'; END IF;
END $family_verify$;
ROLLBACK;
SELECT 'A13 isolated explicit family sharing, role denial, canonical records and revocation qualified' AS evidence;
