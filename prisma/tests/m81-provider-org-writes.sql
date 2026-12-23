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
 q2:=jsonb_build_object('action','orgCompliance','grantId',gid,'vehicleId',v,'details',jsonb_build_object('action','record','requestId','71000000-0000-4000-8000-000000000791','type','ROAD_TAX','expiresOn',(now() AT TIME ZONE 'Asia/Bangkok')::date+365,'supersedesId','70000000-0000-4000-8000-000000000791'));
 r:=scc.provider_org_vehicle(b,sb,q2);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'renewal %',r;END IF;
 IF scc.provider_org_vehicle(b,sb,q2)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'renewal replay';END IF;
 IF (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE id='71000000-0000-4000-8000-000000000791' AND "providerOrganizationGrantId"=gid AND "providerLinkId" IS NULL)<>1 THEN RAISE EXCEPTION 'provenance';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q||'{"due":"DUE90"}')->'rows')<>0 THEN RAISE EXCEPTION 'renewed still due';END IF;
 IF scc.provider_org_vehicle(b,sb,q2||jsonb_build_object('details',(q2->'details')||'{"amount":"1"}'))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'expense escalation';END IF;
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
 IF has_table_privilege('scc_app_login','scc."ProviderOrganizationGrant"','SELECT') OR has_function_privilege('anon','scc.provider_org_action(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
 RAISE NOTICE 'PASS M81 canonical writes, renewals, no duplicate or expense; M79/M80 pending recipient, least scope, future owned vehicles, duplicate avoidance, independent per-car grant after revoke';
END $org$;
ROLLBACK;