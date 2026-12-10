BEGIN;
DO $$
DECLARE u uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); v2 uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid(); x uuid:=gen_random_uuid(); x2 uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); o2 uuid:=gen_random_uuid(); sp uuid:=gen_random_uuid(); sl uuid:=gen_random_uuid(); so uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
BEGIN
 INSERT INTO scc."AppUser" (id,"authSubject","updatedAt") VALUES (u,u,now());
 INSERT INTO scc."Garage" (id,kind,name,"createdById","updatedAt") VALUES (g,'PERSONAL','analytics fixture',u,now());
 INSERT INTO scc."Vehicle" (id,"garageId","updatedAt") VALUES (v,g,now()),(v2,g,now());
 INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","updatedAt") VALUES (p,v,g,now(),now()),(p2,v2,g,now(),now());
 INSERT INTO scc."VehicleDocumentExpiry" (id,"vehicleId","periodId",type,"expiresOn","updatedAt") VALUES (x,v,p,'ROAD_TAX',current_date,now()),(x2,v2,p2,'ROAD_TAX',current_date,now());
 INSERT INTO scc."CareOpportunity" (id,"vehicleId","periodId","expiryId","cycleKey","triggerState",eligibility,"triggerVersion","dueOn","detectedAt","actualDueAt","updatedAt") VALUES (o,v,p,x,'tax-1','DUE','ELIGIBLE','v1',current_date,now(),now(),now()),(o2,v2,p2,x2,'tax-1','DUE','ELIGIBLE','v1',current_date,now(),now(),now());
 BEGIN
 INSERT INTO scc."CareOpportunity" (id,"vehicleId","periodId","expiryId","cycleKey","triggerState","triggerVersion","dueOn","detectedAt","updatedAt") VALUES (gen_random_uuid(),v,p,x2,'bad','UPCOMING','v1',current_date,now(),now());
 RAISE EXCEPTION 'cross-vehicle due cycle admitted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS care source scope'; END;
 BEGIN
 INSERT INTO scc."CareOpportunity" (id,"vehicleId","periodId","expiryId","cycleKey","triggerState","triggerVersion","dueOn","detectedAt","updatedAt") VALUES (gen_random_uuid(),v,p,x,'tax-1','UPCOMING','v1',current_date,now(),now());
 RAISE EXCEPTION 'duplicate due cycle admitted';
 EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS due cycle dedupe'; END;
 INSERT INTO scc."ServiceProvider" (id,name,"updatedAt") VALUES (sp,'analytics fixture',now());
 INSERT INTO scc."ServiceLocation" (id,"providerId",name,"updatedAt") VALUES (sl,sp,'analytics fixture',now());
 INSERT INTO scc."ServiceOffering" (id,"locationId",name,"updatedAt") VALUES (so,sl,'analytics fixture',now());
 INSERT INTO scc."RecommendationExposure" (id,"opportunityId","vehicleId","periodId","serviceOfferingId","eventKey","presentedAt","rankingVersion",position,channel,"presentationVersion","updatedAt") VALUES (e,o,v,p,so,'analytics-exposure-1',now(),'r1',1,'fixture','p1',now());
 INSERT INTO scc."RecommendationEngagementEvent" (id,"exposureId","opportunityId","eventKey",kind,"occurredAt","updatedAt") VALUES (gen_random_uuid(),e,o,'analytics-click-1','CLICK',now(),now());
 BEGIN
 INSERT INTO scc."RecommendationEngagementEvent" (id,"exposureId","opportunityId","eventKey",kind,"occurredAt","updatedAt") VALUES (gen_random_uuid(),e,o2,'analytics-click-bad','CLICK',now(),now());
 RAISE EXCEPTION 'cross-cycle engagement admitted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS engagement scope'; END;
 BEGIN
 INSERT INTO scc."CareOutcome" (id,"opportunityId","vehicleId","periodId","exposureId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","occurredAt","observedAt","updatedAt") VALUES (gen_random_uuid(),o,v,p,e,'USER_REPORT','PURCHASE','CONFIRMED','PLATFORM_TRACKED','analytics-false','fixture','a1',now(),now(),now());
 RAISE EXCEPTION 'unverified conversion admitted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS unverified conversion rejected'; END;
 INSERT INTO scc."CareOutcome" (id,"opportunityId","vehicleId","periodId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","occurredAt","observedAt","updatedAt") VALUES (gen_random_uuid(),o,v,p,'USER_REPORT','CARE_COMPLETION','REPORTED','OUTSIDE_PLATFORM','analytics-report','fixture','a1',now(),now(),now());
 IF (SELECT count(*) FROM scc."CareOutcome" WHERE state='CONFIRMED') <> 0 THEN RAISE EXCEPTION 'click/report counted as confirmed'; END IF;
 RAISE NOTICE 'PASS reported outside care kept separate';
END $$;
ROLLBACK;
