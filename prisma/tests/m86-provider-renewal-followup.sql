-- Synthetic fixture only; all transaction changes rolled back.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000861'),('00000000-0000-4000-8000-000000000862'),('00000000-0000-4000-8000-000000000863');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000861','00000000-0000-4000-8000-000000000861'),('10000000-0000-4000-8000-000000000862','00000000-0000-4000-8000-000000000862'),('10000000-0000-4000-8000-000000000863','00000000-0000-4000-8000-000000000863');
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000861'; b uuid:='00000000-0000-4000-8000-000000000862'; z uuid:='00000000-0000-4000-8000-000000000863'; sa uuid:='10000000-0000-4000-8000-000000000861'; sb uuid:='10000000-0000-4000-8000-000000000862'; sz uuid:='10000000-0000-4000-8000-000000000863'; pr uuid:='20000000-0000-4000-8000-000000000861'; pr2 uuid:='20000000-0000-4000-8000-000000000862'; i uuid:='30000000-0000-4000-8000-000000000861'; j uuid:='30000000-0000-4000-8000-000000000862'; au uuid; bu uuid; q jsonb; f jsonb; r jsonb; oldmark jsonb; today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date; l uuid; pag jsonb; n int:=0; keys text[]:='{}'; expected_count integer;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid;bu:=(scc.identity_admit(b,sb)->>'accountId')::uuid;PERFORM scc.identity_admit(z,sz);
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','M86 Provider'))->>'status'<>'ready' OR scc.a16_partner_workspace(z,sz,jsonb_build_object('action','register','providerId',pr2,'name','M86 Foreign'))->>'status'<>'ready' THEN RAISE EXCEPTION 'register';END IF;
 f:=jsonb_build_object('action','draft','providerId',pr,'intakeId',i,'vehicleName','M86 vehicle','ownerName','M86 owner','taxExpiresOn',today+31,'compulsoryExpiresOn',today+31,'insuranceExpiresOn',today+62);
 IF scc.a16_intake(b,sb,f)->>'state'<>'DRAFT' THEN RAISE EXCEPTION 'draft';END IF;
 IF scc.a16_intake(b,sb,f||jsonb_build_object('intakeId',j,'vehicleName','M86 second','taxExpiresOn',today-1,'compulsoryExpiresOn',today+1))->>'state'<>'DRAFT' THEN RAISE EXCEPTION 'second';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','DUE90','pageSize',50);
 r:=scc.provider_customer_rows(b,sb,q);
 IF jsonb_array_length(r->'rows')<>2 OR r->'rows'->0->>'id' IS DISTINCT FROM j::text OR r->'rows'->1->'followups'->>'tax' IS NOT NULL THEN RAISE EXCEPTION '90 day rows and initial state %',r;END IF;
 f:=jsonb_build_object('action','customerFollowup','providerId',pr,'key','I:'||i,'documentType','TAX_AND_COMPULSORY','expiresOn',today+31,'contacted',true);
 IF scc.provider_customer_rows(z,sz,f)->>'status' IS DISTINCT FROM 'denied' OR scc.provider_customer_rows(z,sz,f||jsonb_build_object('providerId',pr2))->>'status' IS DISTINCT FROM 'denied' OR scc.provider_customer_rows(b,sb,f||jsonb_build_object('expiresOn',today+32))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'foreign or stale marking';END IF;
 IF scc.provider_customer_rows(b,sb,f||jsonb_build_object('key','I:'||j,'expiresOn',today-1))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'mismatch must not mark both';END IF;
 r:=scc.provider_customer_rows(b,sb,f);oldmark:=r->'followups';
 IF r->>'status' IS DISTINCT FROM 'ready' OR oldmark->>'tax' IS NULL OR oldmark->>'compulsory' IS NULL OR scc.provider_customer_rows(b,sb,f)->'followups' IS DISTINCT FROM oldmark THEN RAISE EXCEPTION 'group mark and replay %',r;END IF;
 IF (SELECT count(*) FROM scc."ProviderRenewalFollowup" WHERE "providerId"=pr)<>2 THEN RAISE EXCEPTION 'idempotency';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"M86 vehicle"}');IF r->'rows'->0->'followups'->>'insurance' IS NOT NULL OR r->'rows'->0->'followups'->>'tax' IS NULL THEN RAISE EXCEPTION 'independent insurance';END IF;
 IF scc.provider_customer_rows(b,sb,f||jsonb_build_object('documentType','VOLUNTARY_INSURANCE','expiresOn',today+62))->'followups'->>'insurance' IS NULL THEN RAISE EXCEPTION 'insurance mark';END IF;
 IF scc.provider_customer_rows(b,sb,f||jsonb_build_object('documentType','VOLUNTARY_INSURANCE','expiresOn',today+62,'contacted',false))->'followups'->>'insurance' IS NOT NULL THEN RAISE EXCEPTION 'undo';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',i,'recipientCode',au))->>'state' IS DISTINCT FROM 'INVITED' OR scc.a16_intake(a,sa,jsonb_build_object('action','claim','intakeId',i,'newVehicle',true,'importDates',true,'categories','["BASIC","COMPLIANCE"]'::jsonb))->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'claim';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"M86 vehicle"}');l:=(r->'rows'->0->>'id')::uuid;
 IF r->'rows'->0->>'kind' IS DISTINCT FROM 'LINK' OR r->'rows'->0->'followups'->>'tax' IS NULL OR r->'rows'->0->'followups'->>'compulsory' IS NULL THEN RAISE EXCEPTION 'claim preservation %',r;END IF;
 r:=scc.provider_customer_rows(b,sb,f||jsonb_build_object('key','L:'||l,'contacted',false)); IF r->>'status' IS DISTINCT FROM 'ready' OR r->'followups'->>'tax' IS NOT NULL OR (SELECT count(*) FROM scc."ProviderRenewalFollowup" WHERE "providerId"=pr AND "scopeId"=i)<>0 THEN RAISE EXCEPTION 'canonical undo % count %',r,(SELECT count(*) FROM scc."ProviderRenewalFollowup" WHERE "providerId"=pr AND "scopeId"=i);END IF;
 IF scc.provider_customer_rows(b,sb,f||jsonb_build_object('key','L:'||l))->'followups'->>'tax' IS NULL THEN RAISE EXCEPTION 'canonical re-mark';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["BASIC"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'restrict';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"M86 vehicle","due":"ALL"}');
 IF r->'rows'->0->'followups'->>'tax' IS NOT NULL OR scc.provider_customer_rows(b,sb,f||jsonb_build_object('key','L:'||l))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'permission removal';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','revoke','linkId',l))->>'state' IS DISTINCT FROM 'REVOKED' OR scc.provider_customer_rows(b,sb,f||jsonb_build_object('key','L:'||l))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revocation';END IF;
 f:=jsonb_build_object('action','customerFollowup','providerId',pr,'key','I:'||j,'documentType','ROAD_TAX','expiresOn',today-1,'contacted',true);
 IF scc.provider_customer_rows(b,sb,f)->'followups'->>'tax' IS NULL THEN RAISE EXCEPTION 'single date mark';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','updateDates','intakeId',j,'taxExpiresOn',today+365))->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'renewal';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"M86 second","due":"ALL"}');
 IF r->'rows'->0->'followups'->>'tax' IS NOT NULL OR scc.provider_customer_rows(b,sb,f)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'new expiry clears mark/stale denied';END IF;
 INSERT INTO scc."ProviderVehicleIntake"(id,"providerId","createdById","vehicleName","ownerName","taxExpiresOn","updatedAt") SELECT md5('m86-row-'||v)::uuid,pr,bu,'M86 Scale '||v,'Fixture',today+60,now() FROM generate_series(1,205) v;
 q:=q||'{"query":"M86 Scale"}';pag:=NULL;
 LOOP
  r:=scc.provider_customer_rows(b,sb,q||jsonb_build_object('after',pag));
  expected_count:=least(50,205-n);
  IF jsonb_array_length(r->'rows')<>expected_count THEN RAISE EXCEPTION 'page count expected % actual %',expected_count,jsonb_array_length(r->'rows');END IF;
  keys:=keys||ARRAY(SELECT x->>'key' FROM jsonb_array_elements(r->'rows') x);n:=n+expected_count;pag:=r->'next';EXIT WHEN pag='null'::jsonb;
 END LOOP;
 IF n<>205 OR (SELECT count(DISTINCT key) FROM unnest(keys) key)<>205 OR jsonb_array_length(scc.provider_customer_rows(b,sb,q-'pageSize')->'rows')<>100 THEN RAISE EXCEPTION 'paging / legacy';END IF;
 IF scc.provider_customer_rows(b,sb,q||'{"pageSize":500}')->>'status' IS DISTINCT FROM 'invalid' OR has_table_privilege('scc_app_login','scc."ProviderRenewalFollowup"','SELECT') OR has_function_privilege('anon','scc.provider_customer_rows(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.provider_renewal_contacted(uuid,text,uuid,text,date)','EXECUTE') THEN RAISE EXCEPTION 'limits ACL';END IF;
 RAISE NOTICE 'PASS M86 90 days, 205 rows 50/page, legacy 100, group mark, distinct insurance, replay, undo, claim, new expiry, scope and ACL';
END $test$;
ROLLBACK;

BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000791'),('00000000-0000-4000-8000-000000000792'),('00000000-0000-4000-8000-000000000793');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000791','00000000-0000-4000-8000-000000000791'),('10000000-0000-4000-8000-000000000792','00000000-0000-4000-8000-000000000792'),('10000000-0000-4000-8000-000000000793','00000000-0000-4000-8000-000000000793');
DO $org$
DECLARE a uuid:='00000000-0000-4000-8000-000000000791'; b uuid:='00000000-0000-4000-8000-000000000792'; z uuid:='00000000-0000-4000-8000-000000000793'; sa uuid:='10000000-0000-4000-8000-000000000791'; sb uuid:='10000000-0000-4000-8000-000000000792'; sz uuid:='10000000-0000-4000-8000-000000000793'; org uuid:='20000000-0000-4000-8000-000000000791'; pr uuid:='30000000-0000-4000-8000-000000000791'; gid uuid:='40000000-0000-4000-8000-000000000791'; v uuid:='50000000-0000-4000-8000-000000000791'; v2 uuid:='50000000-0000-4000-8000-000000000792'; personal uuid:='50000000-0000-4000-8000-000000000793'; link uuid:='60000000-0000-4000-8000-000000000791'; q jsonb; r jsonb; q2 jsonb;
BEGIN
 PERFORM scc.identity_admit(a,sa);PERFORM scc.identity_admit(b,sb);PERFORM scc.identity_admit(z,sz);
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','register','organizationId',org,'name','Fleet Demo'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fleet register';END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',v,'make','Fixture','nickname','Company 1'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'first vehicle';END IF;
 IF scc.personal_garage(a,sa,'create',personal,'{"nickname":"Private vehicle"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'private';END IF;
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Provider Demo','providerKind','INSPECTION_STATION'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider register'; END IF;
 q:=jsonb_build_object('action','inviteOrg','organizationId',org,'providerId',pr,'grantId',gid,'readCategories','["BASIC","COMPLIANCE","SERVICE"]'::jsonb,'writeCategories','["COMPLIANCE","SERVICE"]'::jsonb);
 IF scc.provider_org_action(z,sz,q)->>'status' IS DISTINCT FROM 'denied' OR scc.provider_org_action(a,sa,q||'{"readCategories":["BASIC","FUEL"]}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'scope deny';END IF;
 IF scc.provider_org_action(a,sa,q)->>'state' IS DISTINCT FROM 'PENDING' OR scc.provider_org_action(a,sa,q)->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'invite replay';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','ALL');
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>0 THEN RAISE EXCEPTION 'pending leak';END IF;
 IF scc.provider_org_action(a,sa,jsonb_build_object('action','acceptOrg','grantId',gid))->>'status' IS DISTINCT FROM 'denied' OR scc.provider_org_action(z,sz,jsonb_build_object('action','acceptOrg','grantId',gid))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'recipient bind';END IF;
 IF scc.provider_org_action(b,sb,jsonb_build_object('action','acceptOrg','grantId',gid))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'accept';END IF;
 r:=scc.provider_customer_rows(b,sb,q);IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'ownerName' IS DISTINCT FROM 'Fleet Demo' OR r->'rows'->0->>'grantId' IS DISTINCT FROM gid::text THEN RAISE EXCEPTION 'org row %',r; END IF;

 -- Organization write uses existing canonical record, no duplicate and no private data.
 IF scc.provider_org_vehicle(z,sz,jsonb_build_object('action','orgDetail','grantId',gid,'vehicleId',v))->>'status' IS DISTINCT FROM 'denied' OR scc.provider_org_vehicle(b,sb,jsonb_build_object('action','orgDetail','grantId',gid,'vehicleId',personal))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'detail tenant fence';END IF;
 IF scc.provider_org_vehicle(b,sb,jsonb_build_object('action','orgDetail','grantId',gid,'vehicleId',v))->'detail'->'basic'->>'ownerName' IS DISTINCT FROM 'Fleet Demo' THEN RAISE EXCEPTION 'detail';END IF;
 INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","updatedAt") SELECT '70000000-0000-4000-8000-000000000791',v,p.id,'ROAD_TAX',(now() AT TIME ZONE 'Asia/Bangkok')::date+2,now() FROM scc."VehicleOwnershipPeriod" p WHERE p."vehicleId"=v AND p."endedAt" IS NULL;
 q2:=jsonb_build_object('action','customerFollowup','providerId',pr,'key','O:'||v,'documentType','ROAD_TAX','expiresOn',(now() AT TIME ZONE 'Asia/Bangkok')::date+2,'contacted',true);
 r:=scc.provider_customer_rows(b,sb,q2);IF r->>'status' IS DISTINCT FROM 'ready' OR r->'followups'->>'tax' IS NULL THEN RAISE EXCEPTION 'org mark %',r;END IF;
 IF scc.provider_customer_rows(z,sz,q2)->>'status' IS DISTINCT FROM 'denied' OR scc.provider_customer_rows(b,sb,q2||jsonb_build_object('key','O:'||personal))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'org mark boundary';END IF;
 q2:=jsonb_build_object('action','orgCompliance','grantId',gid,'vehicleId',v,'details',jsonb_build_object('action','record','requestId','71000000-0000-4000-8000-000000000791','type','ROAD_TAX','expiresOn',(now() AT TIME ZONE 'Asia/Bangkok')::date+365,'supersedesId','70000000-0000-4000-8000-000000000791'));
 r:=scc.provider_org_vehicle(b,sb,q2);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'renewal %',r;END IF;
 IF scc.provider_org_vehicle(b,sb,q2)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'renewal replay';END IF;
 IF (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE id='71000000-0000-4000-8000-000000000791' AND "providerOrganizationGrantId"=gid AND "providerLinkId" IS NULL)<>1 THEN RAISE EXCEPTION 'provenance';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q||'{"due":"DUE90"}')->'rows')<>0 THEN RAISE EXCEPTION 'renewed still due';END IF;
 r:=scc.provider_customer_rows(b,sb,q);IF r->'rows'->0->'followups'->>'tax' IS NOT NULL THEN RAISE EXCEPTION 'org renewed stale mark';END IF;
 q2:=jsonb_build_object('action','customerFollowup','providerId',pr,'key','O:'||v,'documentType','ROAD_TAX','expiresOn',(now() AT TIME ZONE 'Asia/Bangkok')::date+365,'contacted',true);
 r:=scc.provider_customer_rows(b,sb,q2);IF r->>'status' IS DISTINCT FROM 'ready' OR r->'followups'->>'tax' IS NULL THEN RAISE EXCEPTION 'org new cycle mark';END IF;

 q2:=jsonb_build_object('action','orgService','grantId',gid,'vehicleId',v,'details',jsonb_build_object('action','record','requestId','72000000-0000-4000-8000-000000000791','performedAt',to_char(now() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','Fixture inspection','lines','[]'::jsonb,'tasks','[]'::jsonb));
 r:=scc.provider_org_vehicle(b,sb,q2); IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'service write %',r; END IF; r:=scc.provider_org_vehicle(b,sb,q2); IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'service replay %',r; END IF;
 IF (SELECT count(*) FROM scc."ServiceRecord" WHERE id='72000000-0000-4000-8000-000000000791' AND "vehicleId"=v)<>1 THEN RAISE EXCEPTION 'canonical service';END IF;
 IF NOT EXISTS(SELECT 1 FROM scc."AuditEvent" WHERE "entityRef"='72000000-0000-4000-8000-000000000791' AND "safeMetadata"->>'organizationGrantId'=gid::text) THEN RAISE EXCEPTION 'service organization provenance';END IF;
 IF EXISTS(SELECT 1 FROM scc."Expense" WHERE "vehicleId"=v) THEN RAISE EXCEPTION 'unexpected expense';END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',v2,'make','Fixture','nickname','Company 2'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'future vehicle';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>2 THEN RAISE EXCEPTION 'future row';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','invite','providerId',pr,'vehicleId',v,'linkId',link))->>'state' IS DISTINCT FROM 'PENDING' OR scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',link))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'independent per-car';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>2 THEN RAISE EXCEPTION 'duplicate';END IF;
 IF scc.provider_org_action(a,sa,jsonb_build_object('action','revokeOrg','grantId',gid))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'revoke';END IF;
 IF scc.provider_org_vehicle(b,sb,q2)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked writes';END IF;
 r:=scc.provider_customer_rows(b,sb,q);IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'kind' IS DISTINCT FROM 'LINK' OR r->'rows'->0->>'id' IS DISTINCT FROM link::text THEN RAISE EXCEPTION 'independent link preserved %',r;END IF;
 IF r->'rows'->0->'followups'->>'tax' IS NULL THEN RAISE EXCEPTION 'same canonical period retains mark after org revoke';END IF;
 IF scc.provider_customer_rows(b,sb,jsonb_build_object('action','customerFollowup','providerId',pr,'key','O:'||v,'documentType','ROAD_TAX','expiresOn',(now() AT TIME ZONE 'Asia/Bangkok')::date+365,'contacted',true))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked org action';END IF;
 IF has_table_privilege('scc_app_login','scc."ProviderOrganizationGrant"','SELECT') OR has_function_privilege('anon','scc.provider_org_action(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
 RAISE NOTICE 'PASS M86 organization scope, current cycle reset, canonical mark preserved across independent direct link, revoked org denied';
END $org$;
ROLLBACK;