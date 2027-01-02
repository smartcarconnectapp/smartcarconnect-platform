\set ON_ERROR_STOP on
-- Synthetic only. No export is released and no account deletion is executed.
BEGIN;
SET LOCAL ROLE scc_migration_login;
\ir account-vehicle-intent.candidate.sql
\ir account-stop.candidate.sql
RESET ROLE;
CREATE TEMP TABLE holder_type(kind text);
INSERT INTO holder_type VALUES (NULLIF(:'provider_type','LEGACY_UNSPECIFIED'));
DO $$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR current_user <> 'scc' THEN RAISE EXCEPTION 'isolated fixture only';END IF;
END $$;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000871'),('00000000-0000-4000-8000-000000000872'),('00000000-0000-4000-8000-000000000873');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000871','00000000-0000-4000-8000-000000000871'),('10000000-0000-4000-8000-000000000872','00000000-0000-4000-8000-000000000872'),('10000000-0000-4000-8000-000000000873','00000000-0000-4000-8000-000000000873');
CREATE TEMP TABLE holder_review (ex uuid,del uuid);
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000871'; b uuid:='00000000-0000-4000-8000-000000000872'; z uuid:='00000000-0000-4000-8000-000000000873'; sa uuid:='10000000-0000-4000-8000-000000000871'; sb uuid:='10000000-0000-4000-8000-000000000872'; sz uuid:='10000000-0000-4000-8000-000000000873'; pr uuid:='20000000-0000-4000-8000-000000000871'; i uuid:='30000000-0000-4000-8000-000000000871'; au uuid; f jsonb; q jsonb; r jsonb; token text; today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid; PERFORM scc.identity_admit(b,sb);PERFORM scc.identity_admit(z,sz);
 IF scc.a16_partner_workspace(b,sb,jsonb_strip_nulls(jsonb_build_object('action','register','providerId',pr,'name','M87 Provider','providerKind',(SELECT kind FROM holder_type))))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'register';END IF;
 f:=jsonb_build_object('action','draft','providerId',pr,'intakeId',i,'vehicleName','M87 new car','ownerName','private owner label','taxExpiresOn',today+31,'compulsoryExpiresOn',today+31);
 IF scc.a16_intake(b,sb,f)->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'draft';END IF;
 q:=jsonb_build_object('action','ownerLinkIssue','intakeId',i);
 IF scc.provider_owner_invite_action(z,sz,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign issue';END IF;
 r:=scc.provider_owner_invite_action(b,sb,q);token:=r->>'token';IF token !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'token';END IF;
 IF (SELECT "tokenHash" FROM scc."ProviderOwnerInviteLink" WHERE "intakeId"=i) IS DISTINCT FROM encode(sha256(convert_to(token,'UTF8')),'hex') THEN RAISE EXCEPTION 'hash';END IF;
 IF scc.provider_customer_rows(b,sb,jsonb_build_object('action','customerRows','providerId',pr,'due','ALL'))->'rows'->0->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'list status';END IF;
 r:=scc.provider_owner_invite_action(a,sa,jsonb_build_object('action','ownerLinkPreview','token',token));IF r->>'state' IS DISTINCT FROM 'OPEN' OR r->>'vehicleName' IS DISTINCT FROM 'M87 new car' OR r ? 'ownerName' OR r ? 'accountCode' OR r ? 'intakeId' OR jsonb_array_length(r->'owned')<>0 THEN RAISE EXCEPTION 'preview projection';END IF;
 IF (SELECT state FROM scc."ProviderVehicleIntake" WHERE id=i)<>'DRAFT' OR EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=i) THEN RAISE EXCEPTION 'preview mutation';END IF;
 IF scc.provider_owner_invite_action(b,sb,jsonb_build_object('action','ownerLinkPreview','token',token))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'provider cannot claim own';END IF;
 IF NOT EXISTS(SELECT FROM scc."ServiceProvider" WHERE id=pr AND "providerKind"::text IS NOT DISTINCT FROM (SELECT kind FROM holder_type)) THEN RAISE EXCEPTION 'fixture provider kind';END IF;
 IF NOT EXISTS(SELECT FROM scc."ProviderVehicleIntake" x JOIN scc."AppUser" u ON u.id=x."createdById"
 WHERE x.id=i AND x.state='DRAFT' AND u."authSubject"=b AND x."recipientId" IS NULL) THEN RAISE EXCEPTION 'original recorder'; END IF;
 INSERT INTO holder_review VALUES((scc.identity_account_request(b,sb,'export')->>'requestId')::uuid,(scc.identity_account_request(b,sb,'delete')->>'requestId')::uuid);
 IF NOT EXISTS(SELECT FROM holder_review WHERE ex IS NOT NULL AND del IS NOT NULL) THEN RAISE EXCEPTION 'pending requests';END IF;
 RAISE NOTICE 'Draft and invite preview keep original recorder; two pending requests PASS';
 -- Isolate cancellation before claim and roll it back so the same invitation can exercise the actual claim path.
 DECLARE d uuid; ch uuid; BEGIN
  SELECT del INTO d FROM holder_review;
  IF scc.account_stop_v1(a,sa,d,'preview',NULL)->>'status' IS DISTINCT FROM 'denied'
   OR scc.account_stop_v1(b,sb,d,'confirm',gen_random_uuid())->>'status' IS DISTINCT FROM 'conflict'
  THEN RAISE EXCEPTION 'draft gate'; END IF;
  ch:=(scc.account_stop_v1(b,sb,d,'preview',NULL)->>'challenge')::uuid;
  IF ch IS NULL OR scc.account_stop_v1(b,sb,d,'confirm',ch)->>'status' IS DISTINCT FROM 'stopped' THEN RAISE EXCEPTION 'cancel not applied';END IF;
  IF NOT EXISTS(SELECT FROM scc."ProviderVehicleIntake" WHERE id=i AND state='CANCELLED' AND "vehicleName"='M87 new car')
   OR NOT EXISTS(SELECT FROM scc."ProviderOwnerInviteLink" WHERE "intakeId"=i AND "revokedAt" IS NOT NULL)
   OR scc.provider_owner_invite_action(a,sa,jsonb_build_object('action','ownerLinkPreview','token',token))->>'state'='OPEN'
  THEN RAISE EXCEPTION 'creator-only cancellation or invite revocation failed'; END IF;
  RAISE EXCEPTION USING ERRCODE='P7721',MESSAGE='rollback draft proof';
 EXCEPTION WHEN SQLSTATE 'P7721' THEN RAISE NOTICE 'First recorder only, retained cancelled draft, invalid invite PASS'; END;
 PERFORM scc.account_stop_v1(b,sb,(SELECT del FROM holder_review),'preview',NULL);
 IF NOT EXISTS(SELECT FROM scc.account_stop_confirmation WHERE request_id=(SELECT del FROM holder_review)) THEN RAISE EXCEPTION 'missing pre-claim preview'; END IF;
 f:=jsonb_build_object('action','ownerLinkClaim','token',token,'newVehicle',true,'vehicleId',NULL,'importDates',true,'categories','["BASIC","COMPLIANCE"]'::jsonb,'ownerNameConsent',true);
 r:=scc.provider_owner_invite_action(a,sa,f);
 IF r->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'actual claim %',r->>'status';END IF;
 IF scc.provider_owner_invite_action(a,sa,f)->>'state' IS DISTINCT FROM 'CLAIMED' OR scc.provider_owner_invite_action(z,sz,f)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'one-user replay';END IF;
END $test$;
DO $check$
DECLARE a uuid:='00000000-0000-4000-8000-000000000871'; b uuid:='00000000-0000-4000-8000-000000000872'; z uuid:='00000000-0000-4000-8000-000000000873'; sa uuid:='10000000-0000-4000-8000-000000000871'; sb uuid:='10000000-0000-4000-8000-000000000872'; sz uuid:='10000000-0000-4000-8000-000000000873'; pr uuid:='20000000-0000-4000-8000-000000000871'; i uuid:='30000000-0000-4000-8000-000000000871'; cat uuid:=gen_random_uuid(); pid uuid; g uuid; l uuid; u uuid; r jsonb; x holder_review%ROWTYPE;
BEGIN
 SELECT * INTO STRICT x FROM holder_review;
 SELECT id INTO STRICT u FROM scc."AppUser" WHERE "authSubject"=a;
 SELECT "linkId" INTO STRICT l FROM scc."ProviderVehicleIntake" WHERE id=i AND state='CLAIMED' AND "recipientId"=u;
 SELECT id,"garageId" INTO STRICT pid,g FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=i AND "endedAt" IS NULL;
 IF (SELECT count(*) FROM scc."GarageMembership" m WHERE m."garageId"=g AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL)<>1 OR
 NOT EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=g AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL) THEN RAISE EXCEPTION 'single confirmed owner';END IF;
 IF NOT EXISTS(SELECT FROM scc."ProviderVehicleLink" WHERE id=l AND "readCategories"=ARRAY['BASIC','COMPLIANCE']::scc."ProviderReadCategory"[] AND cardinality("writeCategories")=0) THEN RAISE EXCEPTION 'category scope';END IF;
 INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","updatedAt") VALUES(gen_random_uuid(),i,pid,clock_timestamp(),732189,'MANUAL',u,clock_timestamp());
 INSERT INTO scc."ExpenseCategory"(id,code,name,"updatedAt") VALUES(cat,'scc-holder-check','Synthetic cost',clock_timestamp());
 INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","idempotencyKey","updatedAt") VALUES(gen_random_uuid(),i,pid,cat,clock_timestamp(),718.25,u,'scc-holder-expense',clock_timestamp());
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(scc.a15_personal_history(a,sa,pid,true)->'rows') AS t(item) WHERE item->>'kind'='expense' AND (item->>'amount')::numeric=718.25) THEN RAISE EXCEPTION 'owner expense control';END IF;
 IF scc.a15_personal_history(a,sa,pid,true)->>'status' IS DISTINCT FROM 'ready' OR position('732189' in scc.a15_personal_history(a,sa,pid,true)::text)=0 THEN RAISE EXCEPTION 'owner history control'; END IF;
 IF scc.a15_personal_history(b,sb,pid,true)->>'status' IS DISTINCT FROM 'denied' OR scc.gps_edge_owner_history_v1(b,sb,i,pid,g,'PERSONAL',false,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_owner_history_v1(a,sa,i,pid,g,'PERSONAL',false,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider history or GPS boundary';END IF;
 RAISE NOTICE 'Confirmed owner only; recorder limited to selected categories, no owner history/GPS PASS';
 r:=scc.a19_account_rights_prepare_review_v1(b,sb,'export',x.ex);
 IF r->>'status' IS DISTINCT FROM 'prepared' OR r->>'released' IS DISTINCT FROM 'false' OR r->>'completed' IS DISTINCT FROM 'false' OR r->>'completeness' IS DISTINCT FROM 'PARTIAL' OR r ? 'history' OR r::text LIKE '%718.25%' OR r::text LIKE '%732189%' OR r::text LIKE '%M87 new car%' THEN RAISE EXCEPTION 'pending export disclosure'; END IF;
 IF scc.a19_account_rights_prepare_review_v1(a,sa,'export',x.ex)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong requester'; END IF;
 r:=scc.a19_account_rights_prepare_review_v1(b,sb,'delete',x.del);
 IF r->>'executionAllowed' IS DISTINCT FROM 'false' OR r->>'reviewRequired' IS DISTINCT FROM 'true' OR r->>'completed' IS DISTINCT FROM 'false' OR r#>>'{dependencies,serviceRelationships}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'deletion review'; END IF;
 -- Connect one of each supported kind plus two separate partners of the original kind.
 DECLARE k text; partner uuid; sid uuid; provider uuid; intake uuid; invitation text;
         other_links uuid[]:='{}'; n integer:=0; payload jsonb;
 BEGIN
 FOR k IN SELECT unnest(enum_range(NULL::scc."ServiceProviderKind"))::text
     UNION ALL SELECT kind FROM holder_type UNION ALL SELECT kind FROM holder_type LOOP
  n:=n+1;partner:=gen_random_uuid();sid:=gen_random_uuid();provider:=gen_random_uuid();intake:=gen_random_uuid();
  INSERT INTO auth.users(id) VALUES(partner);
  INSERT INTO auth.sessions(id,user_id) VALUES(sid,partner);
  PERFORM scc.identity_admit(partner,sid);
  payload:=jsonb_strip_nulls(jsonb_build_object('action','register','providerId',provider,'name','Partner '||n,'providerKind',k));
  IF scc.a16_partner_workspace(partner,sid,payload)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'partner registration %',k;END IF;
  IF scc.a16_intake(partner,sid,jsonb_build_object('action','draft','providerId',provider,'intakeId',intake,'vehicleName','Existing car'))->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'partner draft';END IF;
  invitation:=scc.provider_owner_invite_action(partner,sid,jsonb_build_object('action','ownerLinkIssue','intakeId',intake))->>'token';
  IF (SELECT count(*) FROM scc."ProviderVehicleLink" WHERE "vehicleId"=i AND status='ACTIVE')<>n THEN RAISE EXCEPTION 'invitation changed links';END IF;
  payload:=jsonb_build_object('action','ownerLinkClaim','token',invitation,'newVehicle',false,'vehicleId',i,'importDates',false,'categories','["BASIC"]'::jsonb);
  IF scc.provider_owner_invite_action(a,sa,payload)->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'additional partner %',k;END IF;
  IF scc.provider_owner_invite_action(a,sa,payload)->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'claim replay';END IF;
  other_links:=array_append(other_links,(SELECT id FROM scc."ProviderVehicleLink" WHERE "vehicleId"=i AND "providerId"=provider AND status='ACTIVE' AND "readCategories"=ARRAY['BASIC']::scc."ProviderReadCategory"[]));
  IF scc.a15_personal_history(partner,sid,pid,true)->>'status' IS DISTINCT FROM 'denied' OR scc.gps_edge_owner_history_v1(partner,sid,i,pid,g,'PERSONAL',false,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'partner history boundary';END IF;
 END LOOP;
 r:=scc.a16_provider_link(a,sa,jsonb_build_object('action','list','vehicleId',i));
 IF jsonb_array_length(r->'links') IS DISTINCT FROM n+1 OR array_position(other_links,NULL) IS NOT NULL THEN RAISE EXCEPTION 'owner did not see every link, % / %',jsonb_array_length(r->'links'),n+1;END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','revoke','linkId',l))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'owner revoke'; END IF;
 IF (SELECT count(*) FROM scc."ProviderVehicleLink" WHERE "vehicleId"=i AND status='ACTIVE' AND id=ANY(other_links) AND "readCategories"=ARRAY['BASIC']::scc."ProviderReadCategory"[])<>n
 OR EXISTS(SELECT FROM scc."ProviderVehicleLink" WHERE id=l AND status='ACTIVE')
 OR (SELECT count(*) FROM scc."Vehicle" WHERE id=i)<>1 THEN RAISE EXCEPTION 'unrelated links changed'; END IF;
 RAISE NOTICE 'One car, % simultaneous partners incl same kind; % unaffected by one revoke PASS', n+1,n;
 END;
 IF scc.a15_personal_history(b,sb,pid,true)->>'status' IS DISTINCT FROM 'denied' OR position('732189' in scc.a15_personal_history(a,sa,pid,true)::text)=0 OR (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=i)<>2 THEN RAISE EXCEPTION 'owner data not preserved';END IF;
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(scc.a15_personal_history(a,sa,pid,true)->'rows') AS t(item) WHERE item->>'kind'='expense' AND (item->>'amount')::numeric=718.25) THEN RAISE EXCEPTION 'owner expense lost';END IF;
 r:=scc.a19_account_rights_prepare_review_v1(b,sb,'export',x.ex);
 IF r->>'released' IS DISTINCT FROM 'false' OR r::text LIKE '%718.25%' OR r::text LIKE '%732189%' THEN RAISE EXCEPTION 'post-revoke export';END IF;
 RAISE NOTICE 'Expense preserved, no expense or odometer in pending request before or after service revoke PASS';
 RAISE NOTICE 'Pending pre-claim requests remain bounded, deletion not executed; revoked service leaves owner history intact PASS';
 DECLARE d uuid; payload jsonb; ch uuid; BEGIN
  d:=(scc.identity_account_request(a,sa,'delete')->>'requestId')::uuid;
  SELECT challenge INTO STRICT ch FROM scc.account_stop_confirmation WHERE request_id=x.del;
  IF scc.account_stop_v1(b,sb,x.del,'confirm',ch)->>'status' NOT IN ('conflict','review_required')
   OR scc.account_stop_v1(b,sb,d,'preview',NULL)->>'status' IS DISTINCT FROM 'denied'
   OR scc.account_stop_v1(a,sa,d,'confirm',ch)->>'status' IS DISTINCT FROM 'conflict'
   OR NOT EXISTS(SELECT FROM scc."Vehicle" WHERE id=i AND status='ACTIVE')
  THEN RAISE EXCEPTION 'invalid authority before stop'; END IF;
  IF scc.account_vehicle_intent_v1(a,sa,d,pid,'stop_recording',0)->>'status' IS DISTINCT FROM 'review' THEN RAISE EXCEPTION 'intent'; END IF;
  INSERT INTO scc.b09_personal_drive_invitation(vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at,accepted_at,no_expiry)
   SELECT i,pid,g,u,id,now(),now(),now()+interval '1 day',now(),false FROM scc."AppUser" WHERE "authSubject"=z;
  INSERT INTO scc.driver_invitation_link(owner_id,vehicle_id,period_id,garage_id,created_at,expires_at,days,token_hash)
   VALUES(u,i,pid,g,now(),now()+interval '1 hour',1,sha256(convert_to(gen_random_uuid()::text,'UTF8')));
  INSERT INTO scc."OwnerProviderShareLink"("vehicleId","periodId","issuedById","tokenHash","issuedAt","expiresAt")
   VALUES(i,pid,u,encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex'),now(),now()+interval '48 hours');
  IF NOT EXISTS(SELECT FROM scc.b09_personal_drive_invitation WHERE vehicle_id=i AND period_id=pid AND revoked_at IS NULL AND accepted_at IS NOT NULL)
  THEN RAISE EXCEPTION 'driver positive control'; END IF;
  payload:=jsonb_build_object('action','record','period',to_char(now() AT TIME ZONE 'Asia/Bangkok','YYYY-MM'),'scope','vehicle','requestId',gen_random_uuid(),'occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','150.25','category','CAR_WASH');
  IF scc.personal_expenses(a,sa,i,payload)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'active vehicle expense positive control';END IF;
  payload:=payload||jsonb_build_object('requestId',gen_random_uuid());
  ch:=(scc.account_stop_v1(a,sa,d,'preview',NULL)->>'challenge')::uuid;
  IF ch IS NULL OR scc.account_stop_v1(a,sa,d,'confirm',ch)->>'status' IS DISTINCT FROM 'stopped' THEN RAISE EXCEPTION 'stop not applied';END IF;
  IF scc.account_stop_v1(a,sa,d,'confirm',ch)->>'status' IS DISTINCT FROM 'stopped'
   OR NOT EXISTS(SELECT FROM scc."Vehicle" WHERE id=i AND status='ARCHIVED')
   OR EXISTS(SELECT FROM scc."ProviderVehicleLink" WHERE "vehicleId"=i AND status IN ('PENDING','ACTIVE'))
   OR NOT EXISTS(SELECT FROM scc."Expense" WHERE "vehicleId"=i AND amount=718.25)
   OR NOT EXISTS(SELECT FROM scc."OdometerRecord" WHERE "vehicleId"=i AND "valueKm"=732189)
   OR (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=i)<>2
   OR NOT EXISTS(SELECT FROM scc."DeletionRequest" WHERE id=d AND state='PENDING')
  THEN RAISE EXCEPTION 'archival or retention failed'; END IF;
  IF NOT EXISTS(SELECT FROM scc.b09_personal_drive_invitation WHERE vehicle_id=i AND period_id=pid AND revoked_at IS NOT NULL)
   OR EXISTS(SELECT FROM scc.b09_personal_drive_invitation WHERE vehicle_id=i AND period_id=pid AND revoked_at IS NULL)
   OR NOT EXISTS(SELECT FROM scc.driver_invitation_link WHERE vehicle_id=i AND period_id=pid AND closed_at IS NOT NULL)
   OR NOT EXISTS(SELECT FROM scc."OwnerProviderShareLink" WHERE "vehicleId"=i AND "periodId"=pid AND "revokedAt" IS NOT NULL)
  THEN RAISE EXCEPTION 'driver and provider sharing not closed'; END IF;
  RAISE NOTICE 'Active driver and both invitation links revoked PASS';
  IF scc.personal_expenses(a,sa,i,payload)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'expense write not denied after archive';END IF;
  RAISE NOTICE 'Confirmed holder alone, retained records, revoked links, expense refusal PASS';
 END;
END $check$;
ROLLBACK;
