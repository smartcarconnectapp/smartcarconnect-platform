-- Isolated fixtures; all rolled back. No real organization, partner or user.
BEGIN;
DO $$
DECLARE
 u uuid := gen_random_uuid(); d uuid := gen_random_uuid(); other uuid := gen_random_uuid();
 g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); gp uuid := gen_random_uuid();
 v uuid := gen_random_uuid(); v2 uuid := gen_random_uuid(); p uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
 fm uuid := gen_random_uuid(); fa uuid := gen_random_uuid(); cat uuid := gen_random_uuid();
 ev uuid := gen_random_uuid(); ip uuid := gen_random_uuid(); partner uuid := gen_random_uuid(); ag uuid := gen_random_uuid(); plan uuid := gen_random_uuid(); req uuid := gen_random_uuid(); qt uuid := gen_random_uuid(); refid uuid := gen_random_uuid(); consent uuid := gen_random_uuid();
BEGIN
 INSERT INTO scc."AppUser" (id,"authSubject","updatedAt") VALUES (u,u,now()),(d,d,now()),(other,other,now());
 INSERT INTO scc."Garage" (id,kind,name,"createdById","updatedAt") VALUES (g,'ORGANIZATION','fixture 1',u,now()),(g2,'ORGANIZATION','fixture 2',other,now()),(gp,'PERSONAL','personal fixture',u,now());
 INSERT INTO scc."FleetOrganization" (id,"garageId","displayName","updatedAt") VALUES (gen_random_uuid(),g,'fixture 1',now()),(gen_random_uuid(),g2,'fixture 2',now());
 BEGIN
 INSERT INTO scc."FleetOrganization" (id,"garageId","displayName","updatedAt") VALUES (gen_random_uuid(),gp,'wrong',now());
 RAISE EXCEPTION 'personal garage admitted as organization';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS fleet organization kind'; END;
 INSERT INTO scc."Vehicle" (id,"garageId","updatedAt") VALUES (v,g,now()),(v2,g2,now());
 INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","updatedAt") VALUES (p,v,g,now(),now()),(p2,v2,g2,now(),now());
 INSERT INTO scc."FleetMembership" (id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES (fm,g,d,'DRIVER',now(),u,now());
 INSERT INTO scc."FleetDriverAssignment" (id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","updatedAt") VALUES (fa,fm,g,d,v,p,u,now(),now());
 BEGIN
 INSERT INTO scc."FleetDriverAssignment" (id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","updatedAt") VALUES (gen_random_uuid(),fm,g,d,v2,p2,u,now(),now());
 RAISE EXCEPTION 'foreign organization assignment accepted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS cross-organization assignment rejected'; END;
 INSERT INTO scc."ExpenseCategory" (id,code,name,"updatedAt") VALUES (cat,'fleet-ci','fixture',now());
 INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","driverAssignmentId","updatedAt") VALUES (gen_random_uuid(),v,p,cat,now(),1500,d,fa,now());
 BEGIN
 INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","driverAssignmentId","updatedAt") VALUES (gen_random_uuid(),v2,p2,cat,now(),1,d,fa,now());
 RAISE EXCEPTION 'driver attribution on foreign vehicle accepted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS expense assignment vehicle scope'; END;
 BEGIN
 INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","driverAssignmentId","updatedAt") VALUES (gen_random_uuid(),v,p,cat,now(),1,other,fa,now());
 RAISE EXCEPTION 'driver attribution on foreign user accepted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS expense assignment user scope'; END;
 IF (SELECT sum(e.amount) FROM scc."Expense" e JOIN scc."VehicleOwnershipPeriod" o ON o.id=e."periodId" WHERE o."garageId"=g) <> 1500 THEN RAISE EXCEPTION 'fleet aggregation'; END IF;
 RAISE NOTICE 'PASS fleet expense attribution and aggregate';
 INSERT INTO scc."EvidenceSource" (id,title,reference,"observedAt","updatedAt") VALUES (ev,'fixture','fixture',now(),now());
 INSERT INTO scc."InsuranceProvider" (id,code,name,"updatedAt") VALUES (ip,'ci-insurer','fixture',now());
 INSERT INTO scc."InsuranceCommercePartner" (id,code,"displayName","updatedAt") VALUES (partner,'ci-partner','fixture',now());
 INSERT INTO scc."InsurancePartnerAgreement" (id,"partnerId",version,channel,"updatedAt") VALUES (ag,partner,1,'fixture',now());
 BEGIN
 UPDATE scc."InsuranceCommercePartner" SET status='ACTIVE' WHERE id=partner;
 RAISE EXCEPTION 'unverified partner activated';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS partner evidence requirement'; END;
 BEGIN
 UPDATE scc."InsurancePartnerAgreement" SET state='AUTHORIZED' WHERE id=ag;
 RAISE EXCEPTION 'unverified agreement activated';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS agreement evidence requirement'; END;
 INSERT INTO scc."InsurancePlan" (id,"providerId",code,version,type,name,terms,"evidenceId","updatedAt") VALUES (plan,ip,'ci-plan',1,'VOLUNTARY_INSURANCE','fixture','{}',ev,now());
 INSERT INTO scc."InsuranceQuoteRequest" (id,"vehicleId","periodId","requesterId",type,"idempotencyKey","updatedAt") VALUES (req,v,p,u,'VOLUNTARY_INSURANCE','fixture',now());
 INSERT INTO scc."InsuranceQuote" (id,"requestId","partnerId","agreementId","planId",type,"externalQuoteKey",premium,"observedAt","expiresAt","termsSnapshot","evidenceId","updatedAt") VALUES (qt,req,partner,ag,plan,'VOLUNTARY_INSURANCE','fixture',8000,now(),now()+interval '1 day','{}',ev,now());
 INSERT INTO scc."InsuranceReferral" (id,"requestId","quoteId","partnerId","agreementId","requesterId","vehicleId","periodId",type,"trackingCode","disclosureVersion","updatedAt") VALUES (refid,req,qt,partner,ag,u,v,p,'VOLUNTARY_INSURANCE','fixture','1',now());
 BEGIN
 UPDATE scc."InsuranceQuote" SET premium=-1 WHERE id=qt;
 RAISE EXCEPTION 'negative premium accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS negative premium rejected'; END;
 BEGIN
 UPDATE scc."InsuranceReferral" SET "sharesPersonalData"=true WHERE id=refid;
 RAISE EXCEPTION 'sharing without consent accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS consent reference required'; END;
 INSERT INTO scc."Consent" (id,"userId",purpose,"policyVersion","grantedAt","updatedAt") VALUES (consent,other,'insurance-referral','1',now(),now());
 BEGIN
 UPDATE scc."InsuranceReferral" SET "sharesPersonalData"=true,"consentId"=consent WHERE id=refid;
 RAISE EXCEPTION 'foreign consent accepted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS cross-user consent rejected'; END;
 RAISE NOTICE 'PASS draft insurance fixture';
END $$;
ROLLBACK;
