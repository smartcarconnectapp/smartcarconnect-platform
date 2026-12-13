-- Disposable PostgreSQL only; no hosted customer data.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000261'),('00000000-0000-4000-8000-000000000262'),('00000000-0000-4000-8000-000000000263');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000261','00000000-0000-4000-8000-000000000261'),('10000000-0000-4000-8000-000000000262','00000000-0000-4000-8000-000000000262'),('10000000-0000-4000-8000-000000000263','00000000-0000-4000-8000-000000000263');
SET LOCAL ROLE scc_app_login;
DO $a16$
DECLARE a uuid:='00000000-0000-4000-8000-000000000261'; b uuid:='00000000-0000-4000-8000-000000000262'; c uuid:='00000000-0000-4000-8000-000000000263'; sa uuid:='10000000-0000-4000-8000-000000000261'; sb uuid:='10000000-0000-4000-8000-000000000262'; sc uuid:='10000000-0000-4000-8000-000000000263'; v uuid:='20000000-0000-4000-8000-000000000261'; pr uuid:='30000000-0000-4000-8000-000000000261'; qr uuid:='30000000-0000-4000-8000-000000000262'; l uuid:='40000000-0000-4000-8000-000000000261'; m uuid:='40000000-0000-4000-8000-000000000262'; od uuid:='50000000-0000-4000-8000-000000000261'; r jsonb; inv jsonb; port jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status'<>'active' OR scc.identity_admit(b,sb)->>'status'<>'active' OR scc.identity_admit(c,sc)->>'status'<>'active' THEN RAISE EXCEPTION 'identity'; END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"make":"Fixture","model":"A16 car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle'; END IF;
 IF scc.personal_usage(a,sa,v,jsonb_build_object('action','odometer','requestId',od,'occurredAt','2025-01-01T00:00:00Z','odometerKm','1234'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'odometer'; END IF;
 inv:=jsonb_build_object('action','register','providerId',pr,'name','Engine fixture');
 IF scc.a16_partner_workspace(b,sb,inv)->>'status' IS DISTINCT FROM 'ready' OR scc.a16_partner_workspace(b,sb,inv)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'register/replay'; END IF;
 IF scc.a16_partner_workspace(c,sc,jsonb_build_object('action','register','providerId',qr,'name','Insurance fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second partner'; END IF;
 IF scc.a16_partner_workspace(c,sc,inv)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'foreign registration replay'; END IF;
 port:=jsonb_build_object('action','portfolio','providerId',pr);
 IF scc.a16_partner_workspace(c,sc,port)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign portfolio'; END IF;
 inv:=jsonb_build_object('action','invite','providerId',pr,'vehicleId',v,'linkId',l);
 IF scc.a16_provider_link(a,sa,inv)->>'state' IS DISTINCT FROM 'PENDING' OR scc.a16_provider_link(a,sa,inv)->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'owner invite replay'; END IF;
 r:=scc.a16_partner_workspace(b,sb,port);
 IF r->'links'->0->>'state' IS DISTINCT FROM 'PENDING' OR r->'links'->0->>'vehicleId' IS NOT NULL OR r->'links'->0->>'basic' IS NOT NULL OR r->'links'->0->>'odometer' IS NOT NULL THEN RAISE EXCEPTION 'pending data leak %',r; END IF;
 IF scc.a16_provider_link(c,sc,jsonb_build_object('action','accept','linkId',l))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign acceptance'; END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l))->>'state' IS DISTINCT FROM 'ACTIVE' OR scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'provider acceptance/replay'; END IF;
 r:=scc.a16_partner_workspace(b,sb,port);
 IF r->'links'->0->>'odometer' IS DISTINCT FROM '1234' OR r->'links'->0->'basic'->>'model' IS DISTINCT FROM 'A16 car' THEN RAISE EXCEPTION 'default scope %',r; END IF;
 IF scc.a16_provider_link(c,sc,jsonb_build_object('action','invite','providerId',qr,'vehicleId',v,'linkId',m))->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'provider invite'; END IF;
 r:=scc.a16_provider_link(a,sa,jsonb_build_object('action','list','vehicleId',v));
 IF jsonb_array_length(r->'links')<>2 THEN RAISE EXCEPTION 'owner complete provider list'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','accept','linkId',m))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'owner acceptance'; END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','policy','linkId',l,'categories','[]'::jsonb))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'provider policy escalation'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["COMPLIANCE"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner policy'; END IF;
 r:=scc.a16_partner_workspace(b,sb,port);
 IF r->'links'->0->>'odometer' IS NOT NULL OR r->'links'->0->>'basic' IS NOT NULL OR r->'links'->0->'categories' IS DISTINCT FROM '["COMPLIANCE"]'::jsonb THEN RAISE EXCEPTION 'restricted scope %',r; END IF;
 r:=scc.a16_partner_workspace(c,sc,jsonb_build_object('action','portfolio','providerId',qr));
 IF r->'links'->0->>'odometer' IS DISTINCT FROM '1234' THEN RAISE EXCEPTION 'independent scope'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','revoke','linkId',l))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'revoke'; END IF;
 IF jsonb_array_length(scc.a16_partner_workspace(b,sb,port)->'links')<>0 THEN RAISE EXCEPTION 'revoked access'; END IF;
 IF jsonb_array_length(scc.a16_partner_workspace(c,sc,jsonb_build_object('action','portfolio','providerId',qr))->'links')<>1 THEN RAISE EXCEPTION 'independent provider lost'; END IF;
 IF scc.personal_garage(a,sa,'archive',v,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'archive'; END IF;
 IF jsonb_array_length(scc.a16_partner_workspace(c,sc,jsonb_build_object('action','portfolio','providerId',qr))->'links')<>0 THEN RAISE EXCEPTION 'archived grant'; END IF;
END $a16$;
RESET ROLE;
DO $a16_native$
BEGIN
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id='20000000-0000-4000-8000-000000000261')<>1 THEN RAISE EXCEPTION 'duplicate canonical vehicle'; END IF;
 IF (SELECT count(*) FROM scc."ProviderVehicleLink" WHERE "vehicleId"='20000000-0000-4000-8000-000000000261' AND status='REVOKED')<>2 THEN RAISE EXCEPTION 'revocation persistence'; END IF;
 IF has_table_privilege('scc_app_login','scc."ProviderVehicleLink"','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('authenticated','scc.a16_provider_link(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('anon','scc.a16_partner_workspace(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL'; END IF;
 RAISE NOTICE 'PASS A16 isolated two-way invitation, multi-provider, owner policy, independent revocation, scope and archive fence';
END $a16_native$;
ROLLBACK;


-- Provider-first intake, recipient binding and shared canonical writing (disposable only).
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000271'),('00000000-0000-4000-8000-000000000272'),('00000000-0000-4000-8000-000000000273');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000271','00000000-0000-4000-8000-000000000271'),('10000000-0000-4000-8000-000000000272','00000000-0000-4000-8000-000000000272'),('10000000-0000-4000-8000-000000000273','00000000-0000-4000-8000-000000000273');
SET LOCAL ROLE scc_app_login;
DO $intake_test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000271'; b uuid:='00000000-0000-4000-8000-000000000272'; z uuid:='00000000-0000-4000-8000-000000000273'; sa uuid:='10000000-0000-4000-8000-000000000271'; sb uuid:='10000000-0000-4000-8000-000000000272'; sz uuid:='10000000-0000-4000-8000-000000000273'; p uuid:='20000000-0000-4000-8000-000000000271'; i uuid:='30000000-0000-4000-8000-000000000271'; j uuid:='30000000-0000-4000-8000-000000000272'; v uuid:='40000000-0000-4000-8000-000000000271'; s uuid:='50000000-0000-4000-8000-000000000271'; doc uuid:='60000000-0000-4000-8000-000000000271'; ac uuid; l uuid; r jsonb; payload jsonb; q jsonb; k uuid:='30000000-0000-4000-8000-000000000273'; proposal uuid:='80000000-0000-4000-8000-000000000271';
BEGIN
 ac:=(scc.identity_admit(a,sa)->>'accountId')::uuid;
 IF ac IS NULL OR scc.identity_admit(b,sb)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(z,sz)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'admit actors'; END IF;
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',p,'name','Intake fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider workspace';END IF;
 payload:=jsonb_build_object('action','draft','providerId',p,'intakeId',i,'make','Fixture','model','Owner first','modelYear',2020,'customerGroup','Group A','insuranceExpiresOn','2027-04-01');
 IF scc.a16_intake(b,sb,payload)->>'state' IS DISTINCT FROM 'DRAFT' OR scc.a16_intake(b,sb,payload)->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'draft/replay'; END IF;
 IF scc.a16_intake(z,sz,payload)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign draft'; END IF;
 payload:=jsonb_build_object('action','addService','intakeId',i,'proposalId',proposal,'performedAt','2025-02-01T00:00:00Z','workType','Pre-claim brake service','part','Brake pad','task','BRAKE_SERVICE');
 IF scc.a16_intake(z,sz,payload)->>'status' IS DISTINCT FROM 'denied' OR scc.a16_intake(b,sb,payload)->>'state' IS DISTINCT FROM 'DRAFT' OR scc.a16_intake(b,sb,payload)->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'proposal admission/retry';END IF;
 IF jsonb_array_length(scc.a16_intake(a,sa,'{"action":"inbox"}')->'intakes')<>0 THEN RAISE EXCEPTION 'uninvited inbox';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',i,'recipientCode',ac))->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'targeted invite';END IF;
 IF jsonb_array_length(scc.a16_intake(a,sa,'{"action":"inbox"}')->'intakes')<>1 OR jsonb_array_length(scc.a16_intake(z,sz,'{"action":"inbox"}')->'intakes')<>0 THEN RAISE EXCEPTION 'private inbox'; END IF;
 IF scc.a16_intake(b,sb,payload)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'invited proposal must be immutable';END IF;
 r:=scc.a16_intake(a,sa,'{"action":"inbox"}');
 IF jsonb_array_length(r->'intakes'->0->'serviceProposals')<>1 THEN RAISE EXCEPTION 'owner proposal review';END IF;
 q:=jsonb_build_object('action','claim','intakeId',i,'newVehicle',true,'vehicleId',null,'importDates',true,'importServices',true,'categories',null);
 IF scc.a16_intake(z,sz,q)->>'status' IS DISTINCT FROM 'denied' OR scc.a16_intake(b,sb,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign/self claim';END IF;
 r:=scc.a16_intake(a,sa,q);
 IF r->>'state' IS DISTINCT FROM 'CLAIMED' OR r->>'vehicleId' IS DISTINCT FROM i::text THEN RAISE EXCEPTION 'owner new claim %',r; END IF;
 IF scc.a16_intake(a,sa,q)->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'claim retry'; END IF;
 r:=scc.a16_provider_link(a,sa,jsonb_build_object('action','list','vehicleId',i));
 l:=(r->'links'->0->>'id')::uuid;
 IF l IS NULL OR jsonb_array_length(r->'links')<>1 THEN RAISE EXCEPTION 'claim relationship';END IF;
 payload:=jsonb_build_object('action','service','linkId',l,'details',jsonb_build_object('action','record','requestId',s::text,'performedAt','2025-03-01T00:00:00Z','workType','Oil change','lines',jsonb_build_array(jsonb_build_object('id','70000000-0000-4000-8000-000000000271','type','PART','description','Oil filter')),'tasks','["ENGINE_OIL"]'::jsonb));
 IF scc.a16_partner_write(b,sb,payload)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'write before owner grant'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','writePolicy','linkId',l,'categories','["SERVICE","COMPLIANCE"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner grants writes';END IF;
 IF scc.a16_partner_write(z,sz,payload)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign write'; END IF;
 r:=scc.a16_partner_write(b,sb,payload);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r ? 'entries' OR r ? 'eligible' OR r->>'recordId' IS DISTINCT FROM s::text THEN RAISE EXCEPTION 'canonical provider service %',r; END IF;
 IF scc.a16_partner_write(b,sb,payload)->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'service idempotency';END IF;
 IF scc.a16_partner_write(b,sb,jsonb_set(payload,'{details,payments}','[]'::jsonb))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'provider money admission'; END IF;
 r:=scc.a16_partner_write(b,sb,jsonb_build_object('action','compliance','linkId',l,'details',jsonb_build_object('action','record','requestId',doc::text,'type','ROAD_TAX','expiresOn','2027-05-01')));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r ? 'documents' OR r ? 'eligible' THEN RAISE EXCEPTION 'canonical provider expiry %',r;END IF;
 IF scc.a16_partner_write(b,sb,jsonb_build_object('action','compliance','linkId',l,'details',jsonb_build_object('action','record','requestId','60000000-0000-4000-8000-000000000272','type','ROAD_TAX','expiresOn','2028-05-01')))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'duplicate current expiry'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["BASIC"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' OR scc.a16_partner_write(b,sb,payload)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'category removal stops write';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories',null))->>'status' IS DISTINCT FROM 'ready' OR scc.a16_partner_write(b,sb,payload)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'read reset cannot restore write';END IF;
 -- Existing car: attach the claim to selected canonical identity, not the draft UUID.
 IF scc.personal_garage(a,sa,'create',v,'{"make":"Fixture","model":"Existing car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'existing vehicle';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','draft','providerId',p,'intakeId',j,'make','Fixture','model','Existing car'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'draft existing';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',j,'recipientCode',ac))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'invite existing';END IF;
 q:=jsonb_build_object('action','claim','intakeId',j,'newVehicle',false,'vehicleId',v,'importDates',false,'categories','["BASIC"]'::jsonb);
 IF scc.a16_intake(a,sa,q)->>'vehicleId' IS DISTINCT FROM v::text THEN RAISE EXCEPTION 'reconcile existing vehicle';END IF;
 -- Second intake for an already-linked vehicle must not expand sharing or duplicate service.
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["BASIC"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'existing policy';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','draft','providerId',p,'intakeId',k,'make','Fixture','model','Owner first','taxExpiresOn','2028-01-01'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second intake';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','addService','intakeId',k,'proposalId',proposal,'performedAt','2025-02-01T00:00:00Z','workType','Pre-claim brake service','part','Brake pad','task','BRAKE_SERVICE'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second proposal';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',k,'recipientCode',ac))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second invite';END IF;
 q:=jsonb_build_object('action','claim','intakeId',k,'newVehicle',false,'vehicleId',i,'importDates',false,'importServices',true,'categories',null);
 IF scc.a16_intake(a,sa,q)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'ambiguous duplicate must roll back';END IF;
 IF scc.a16_intake(a,sa,jsonb_set(q,'{importServices}','false'::jsonb))->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'existing link reconcile';END IF;
 r:=scc.a16_provider_link(a,sa,jsonb_build_object('action','list','vehicleId',i));
 IF jsonb_array_length(r->'links')<>1 OR r->'links'->0->>'id' IS DISTINCT FROM l::text OR r->'links'->0->'categories' IS DISTINCT FROM '["BASIC"]'::jsonb THEN RAISE EXCEPTION 'existing grant silently expanded';END IF;
END $intake_test$;
RESET ROLE;
DO $native_intake$
BEGIN
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id IN ('30000000-0000-4000-8000-000000000271','40000000-0000-4000-8000-000000000271'))<>2 OR EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id='30000000-0000-4000-8000-000000000272') THEN RAISE EXCEPTION 'duplicate vehicle'; END IF;
 IF (SELECT count(*) FROM scc."ProviderVehicleIntake" WHERE id IN ('30000000-0000-4000-8000-000000000271','30000000-0000-4000-8000-000000000272') AND state='CLAIMED')<>2 THEN RAISE EXCEPTION 'claim persistence';END IF;
 IF (SELECT count(*) FROM scc."ServiceRecord" s JOIN scc."ServiceLocation" sl ON sl.id=s."providerLocationId" WHERE s.id='50000000-0000-4000-8000-000000000271' AND sl."providerId"='20000000-0000-4000-8000-000000000271')<>1 THEN RAISE EXCEPTION 'provider provenance'; END IF;
 IF (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"='30000000-0000-4000-8000-000000000271' AND "providerLinkId" IS NOT NULL)<>2 OR EXISTS(SELECT 1 FROM scc."Expense" WHERE "vehicleId"='30000000-0000-4000-8000-000000000271') THEN RAISE EXCEPTION 'canonical expiry/money integrity';END IF;
 IF (SELECT count(*) FROM scc."ServiceRecord" sr JOIN scc."ServiceLocation" sl ON sl.id=sr."providerLocationId" WHERE sr."vehicleId"='30000000-0000-4000-8000-000000000271' AND sr."workType"='Pre-claim brake service' AND sl."providerId"='20000000-0000-4000-8000-000000000271')<>1 OR NOT EXISTS(SELECT 1 FROM scc."AuditEvent" WHERE action='A16_INTAKE_SERVICE_ADOPT' AND "safeMetadata"->>'proposalId'='80000000-0000-4000-8000-000000000271') OR EXISTS(SELECT 1 FROM scc."ProviderVehicleIntake" WHERE state='CLAIMED' AND jsonb_array_length("serviceProposals")<>0) THEN RAISE EXCEPTION 'adopted service provenance or duplicate staging';END IF;
 IF has_table_privilege('scc_app_login','scc."ProviderVehicleIntake"','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('scc_app_login','scc.a16_services_core(uuid,uuid,uuid,jsonb,uuid)','EXECUTE') OR has_function_privilege('authenticated','scc.a16_intake(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'private ACL';END IF;
 RAISE NOTICE 'PASS A16 verified recipient claim, canonical history write and no money/identity duplication';
END $native_intake$;
ROLLBACK;

-- 2,000 scoped rows in disposable PostgreSQL; no customer data or hosted writes.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000281'),('00000000-0000-4000-8000-000000000282');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000281','00000000-0000-4000-8000-000000000281'),('10000000-0000-4000-8000-000000000282','00000000-0000-4000-8000-000000000282');
DO $portfolio_seed$
DECLARE a uuid:='00000000-0000-4000-8000-000000000281'; b uuid:='00000000-0000-4000-8000-000000000282'; sa uuid:='10000000-0000-4000-8000-000000000281'; sb uuid:='10000000-0000-4000-8000-000000000282'; pr uuid:='20000000-0000-4000-8000-000000000281'; u uuid; g uuid; owner_id uuid;
BEGIN
 owner_id:=(scc.identity_admit(a,sa)->>'accountId')::uuid;
 u:=(scc.identity_admit(b,sb)->>'accountId')::uuid;
 IF scc.personal_garage(a,sa,'create','20000000-0000-4000-8000-000000000282','{"make":"Scale setup"}')->>'status' IS DISTINCT FROM 'ready' OR scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Scale fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'scale setup';END IF;
 SELECT id INTO g FROM scc."Garage" WHERE "createdById"=owner_id AND kind='PERSONAL';
 IF g IS NULL THEN RAISE EXCEPTION 'personal garage';END IF;
 INSERT INTO scc."Vehicle"(id,"garageId","enteredMake","enteredModel","updatedAt") SELECT md5('a16-scale-v'||n)::uuid,g,'Scale fixture',CASE WHEN n=2000 THEN 'Needle' ELSE 'Regular' END,now() FROM generate_series(1,2000) n;
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") SELECT md5('a16-scale-p'||n)::uuid,md5('a16-scale-v'||n)::uuid,g,now()-interval '1 year',now() FROM generate_series(1,2000) n;
 INSERT INTO scc."ProviderVehicleLink"(id,"providerId","vehicleId","periodId","invitedById",status,"ownerApprovedAt","providerAcceptedAt","expiresAt","readCategories","customRead","customerGroup","updatedAt")
 SELECT md5('a16-scale-l'||n)::uuid,pr,md5('a16-scale-v'||n)::uuid,md5('a16-scale-p'||n)::uuid,u,'ACTIVE',now(),now(),now()+interval '1 day',CASE WHEN n=1999 THEN ARRAY['SERVICE']::scc."ProviderReadCategory"[] ELSE ARRAY['BASIC','COMPLIANCE']::scc."ProviderReadCategory"[] END,true,CASE WHEN n IN (1999,2000) THEN 'Fleet B' ELSE 'Fleet A' END,now() FROM generate_series(1,2000) n;
 INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","updatedAt") SELECT md5('a16-scale-d'||n)::uuid,md5('a16-scale-v'||n)::uuid,md5('a16-scale-p'||n)::uuid,'ROAD_TAX',(now() AT TIME ZONE 'Asia/Bangkok')::date+5,now() FROM generate_series(1999,2000) n;
END $portfolio_seed$;
SET LOCAL ROLE scc_app_login;
DO $portfolio_check$
DECLARE b uuid:='00000000-0000-4000-8000-000000000282'; sb uuid:='10000000-0000-4000-8000-000000000282'; a uuid:='00000000-0000-4000-8000-000000000281'; sa uuid:='10000000-0000-4000-8000-000000000281'; pr uuid:='20000000-0000-4000-8000-000000000281'; r jsonb; q jsonb; curs text; seen int:=0; pages int:=0;
BEGIN
 q:=jsonb_build_object('action','portfolio','providerId',pr);
 LOOP
  r:=scc.a16_partner_workspace(b,sb,q||jsonb_build_object('after',curs));
  IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'portfolio query %',r;END IF;
  seen:=seen+jsonb_array_length(r->'links');pages:=pages+1;curs:=r->>'next';EXIT WHEN curs IS NULL OR pages>21;
 END LOOP;
 IF seen<>2000 OR pages>21 THEN RAISE EXCEPTION 'portfolio pagination % %',seen,pages;END IF;
 r:=scc.a16_partner_workspace(b,sb,q||'{"query":"needle","group":"Fleet B","due":"DUE30","dueType":"ROAD_TAX"}');
 IF jsonb_array_length(r->'links')<>1 OR r->'links'->0->'basic'->>'model' IS DISTINCT FROM 'Needle' THEN RAISE EXCEPTION 'global filtered match %',r;END IF;
 r:=scc.a16_partner_workspace(b,sb,q||'{"group":"Fleet B","due":"DUE30","dueType":"ROAD_TAX"}');
 IF jsonb_array_length(r->'links')<>1 THEN RAISE EXCEPTION 'hidden compliance inference %',r;END IF;
 IF scc.a16_partner_workspace(a,sa,q||'{"query":"needle"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign portfolio search';END IF;
 RAISE NOTICE 'PASS A16 2000 canonical links, global filter and hidden-category inference denial';
END $portfolio_check$;
RESET ROLE;
ROLLBACK;
