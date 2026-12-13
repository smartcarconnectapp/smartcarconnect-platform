BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000261'),('00000000-0000-4000-8000-000000000262');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000261','00000000-0000-4000-8000-000000000261'),('10000000-0000-4000-8000-000000000262','00000000-0000-4000-8000-000000000262');
SET LOCAL ROLE scc_app_login;
DO $proof$
DECLARE a uuid:='00000000-0000-4000-8000-000000000261'; b uuid:='00000000-0000-4000-8000-000000000262'; sa uuid:='10000000-0000-4000-8000-000000000261'; sb uuid:='10000000-0000-4000-8000-000000000262'; v uuid:='20000000-0000-4000-8000-000000000261'; t uuid:='40000000-0000-4000-8000-000000000261'; target uuid; p jsonb; r jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'owner admit'; END IF;
 target:=(scc.identity_admit(b,sb)->>'accountId')::uuid;
 IF target IS NULL THEN RAISE EXCEPTION 'recipient admit'; END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"make":"A15","model":"Privacy fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'garage'; END IF;
 p:=jsonb_build_object('action','preview','vehicleId',v,'recipientCode',target,'selection','[]'::jsonb);
 r:=scc.a15_transfer(a,sa,p);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'preview'; END IF;
 p:=p||jsonb_build_object('action','offer','transferId',t,'digest',r->>'digest');
 IF scc.personal_vehicle_identifiers(a,sa,v,'write',jsonb_build_object('registrationCiphertext','v1.'||repeat('a',16)||'.'||repeat('b',22)||'.cc','vinCiphertext',NULL,'keyVersion','v1'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'identifier fixture'; END IF;
 IF scc.a15_transfer(a,sa,p)->>'reason' IS DISTINCT FROM 'private_identifiers' THEN RAISE EXCEPTION 'private identifier fence'; END IF;
 IF scc.personal_vehicle_identifiers(a,sa,v,'read',NULL)->>'registrationCiphertext' IS NULL THEN RAISE EXCEPTION 'identifier lost'; END IF;
 IF scc.personal_vehicle_identifiers(a,sa,v,'write','{"registrationCiphertext":null,"vinCiphertext":null,"keyVersion":"v1"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'clear synthetic identifier'; END IF;
 IF scc.a15_transfer(a,sa,p)->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'offer'; END IF;
END $proof$;
RESET ROLE;
UPDATE scc."VehicleTransfer" SET "expiresAt"=clock_timestamp()-interval '1 second' WHERE id='40000000-0000-4000-8000-000000000261';
SET LOCAL ROLE scc_app_login;
DO $proof$
DECLARE a uuid:='00000000-0000-4000-8000-000000000261'; b uuid:='00000000-0000-4000-8000-000000000262'; sa uuid:='10000000-0000-4000-8000-000000000261'; sb uuid:='10000000-0000-4000-8000-000000000262'; v uuid:='20000000-0000-4000-8000-000000000261'; t uuid:='40000000-0000-4000-8000-000000000261'; t2 uuid:='40000000-0000-4000-8000-000000000262'; p jsonb; r jsonb; d text; target uuid;
BEGIN
 r:=scc.a15_transfer(b,sb,'{"action":"list"}');d:=r->'transfers'->0->>'digest';
 IF r->'transfers'->0->>'state' IS DISTINCT FROM 'EXPIRED' OR r->'transfers'->0->>'snapshot' IS NOT NULL THEN RAISE EXCEPTION 'expired disclosure'; END IF;
 IF scc.a15_transfer(b,sb,jsonb_build_object('action','accept','transferId',t,'digest',d))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'expired accept'; END IF;
 target:=(scc.identity_admit(b,sb)->>'accountId')::uuid;
 p:=jsonb_build_object('action','preview','vehicleId',v,'recipientCode',target,'selection','[]'::jsonb);r:=scc.a15_transfer(a,sa,p);
 IF scc.a15_transfer(a,sa,p||jsonb_build_object('action','offer','transferId',t2,'digest',r->>'digest'))->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'replacement offer'; END IF;
END $proof$;
RESET ROLE;
-- Deliberately inject failure at final audit insert only in isolated transaction.
CREATE FUNCTION scc.a15_fixture_fail() RETURNS trigger LANGUAGE plpgsql AS $fail$ BEGIN IF NEW.action='A15_TRANSFER_COMPLETED' THEN RAISE EXCEPTION 'a15_fixture_rollback'; END IF; RETURN NEW; END $fail$;
CREATE TRIGGER a15_fixture_fail BEFORE INSERT ON scc."AuditEvent" FOR EACH ROW EXECUTE FUNCTION scc.a15_fixture_fail();
SET LOCAL ROLE scc_app_login;
DO $proof$
DECLARE b uuid:='00000000-0000-4000-8000-000000000262'; sb uuid:='10000000-0000-4000-8000-000000000262'; t uuid:='40000000-0000-4000-8000-000000000262'; d text;
BEGIN
 SELECT x->>'digest' INTO d FROM jsonb_array_elements(scc.a15_transfer(b,sb,'{"action":"list"}')->'transfers') x WHERE x->>'id'=t::text;
 BEGIN
  PERFORM scc.a15_transfer(b,sb,jsonb_build_object('action','accept','transferId',t,'digest',d));
  RAISE EXCEPTION 'rollback injection did not occur';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'a15_fixture_rollback' THEN RAISE; END IF; END;
END $proof$;
RESET ROLE;
DO $proof$
DECLARE v uuid:='20000000-0000-4000-8000-000000000261';
BEGIN
 IF (SELECT count(*) FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=v)<>1 OR NOT EXISTS(SELECT 1 FROM scc."Vehicle" ve JOIN scc."Garage" g ON g.id=ve."garageId" JOIN scc."AppUser" u ON u.id=g."createdById" WHERE ve.id=v AND u."authSubject"='00000000-0000-4000-8000-000000000261') THEN RAISE EXCEPTION 'rollback ownership'; END IF;
 IF (SELECT state FROM scc."VehicleTransfer" WHERE id='40000000-0000-4000-8000-000000000262')<>'PENDING' THEN RAISE EXCEPTION 'rollback offer state'; END IF;
END $proof$;
DROP TRIGGER a15_fixture_fail ON scc."AuditEvent";
DROP FUNCTION scc.a15_fixture_fail();
ROLLBACK;
