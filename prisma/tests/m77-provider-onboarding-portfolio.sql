-- Local synthetic PostgreSQL only. Existing A16 evidence remains separate.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000771'),('00000000-0000-4000-8000-000000000772'),('00000000-0000-4000-8000-000000000773');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000771','00000000-0000-4000-8000-000000000771'),('10000000-0000-4000-8000-000000000772','00000000-0000-4000-8000-000000000772'),('10000000-0000-4000-8000-000000000773','00000000-0000-4000-8000-000000000773');
DO $fixture$
DECLARE a uuid:='00000000-0000-4000-8000-000000000771'; b uuid:='00000000-0000-4000-8000-000000000772'; z uuid:='00000000-0000-4000-8000-000000000773'; sa uuid:='10000000-0000-4000-8000-000000000771'; sb uuid:='10000000-0000-4000-8000-000000000772'; sz uuid:='10000000-0000-4000-8000-000000000773'; v uuid:='20000000-0000-4000-8000-000000000771'; pr uuid:='30000000-0000-4000-8000-000000000771'; l uuid:='40000000-0000-4000-8000-000000000771'; au uuid; pu uuid; p uuid; q jsonb; r jsonb;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid;
 pu:=(scc.identity_admit(b,sb)->>'accountId')::uuid;
 PERFORM scc.identity_admit(z,sz);
 UPDATE scc."AppUser" SET "displayName"='Owner Fixture' WHERE id=au;
 IF scc.personal_garage(a,sa,'create',v,'{"nickname":"Fixture long pickup registration 1234 provincename","make":"Fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle'; END IF;
 q:=jsonb_build_object('action','register','providerId',pr,'name','Fixture station','providerKind','INSPECTION_STATION');
 IF scc.a16_partner_workspace(b,sb,q)->>'status' IS DISTINCT FROM 'ready' OR scc.a16_partner_workspace(b,sb,q)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'register/replay';END IF;
 IF scc.a16_partner_workspace(b,sb,q||'{"providerKind":"OTHER"}')->>'status' IS DISTINCT FROM 'conflict' OR scc.a16_partner_workspace(b,sb,q||'{"providerKind":"INVALID"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'type validation';END IF;
 IF scc.a16_partner_workspace(b,sb,'{"action":"workspaces"}')->'workspaces'->0->>'providerKind' IS DISTINCT FROM 'INSPECTION_STATION' THEN RAISE EXCEPTION 'kind readback';END IF;
 IF (SELECT "verificationStatus"::text FROM scc."ServiceProvider" WHERE id=pr) IS DISTINCT FROM 'UNVERIFIED' THEN RAISE EXCEPTION 'verification escalated'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','invite','providerId',pr,'vehicleId',v,'linkId',l,'ownerNameConsent',true))->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'invite'; END IF;
 q:=jsonb_build_object('action','portfolio','providerId',pr);
 IF scc.a16_partner_workspace(b,sb,q||'{"query":"1234"}')->'links' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'pending nickname leak';END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'accept';END IF;
 SELECT id INTO p FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=v AND "endedAt" IS NULL;
 INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","updatedAt") VALUES(gen_random_uuid(),v,p,'ROAD_TAX',(now() AT TIME ZONE 'Asia/Bangkok')::date+12,now());
 r:=scc.a16_partner_workspace(b,sb,q||'{"query":"provincename","due":"DUE15"}');
 IF jsonb_array_length(r->'links')<>1 OR r->'links'->0->'basic'->>'nickname' IS DISTINCT FROM 'Fixture long pickup registration 1234 provincename' OR r->'links'->0->'basic'->>'ownerName' IS DISTINCT FROM 'Owner Fixture' THEN RAISE EXCEPTION 'read matched %',r;END IF;
 IF scc.a16_partner_workspace(b,sb,q||'{"due":"DUE7"}')->'links' IS DISTINCT FROM '[]'::jsonb OR jsonb_array_length(scc.a16_partner_workspace(b,sb,q||'{"due":"DUE90","query":"Owner Fixture"}')->'links')<>1 THEN RAISE EXCEPTION 'due or owner search';END IF;
 IF scc.a16_partner_workspace(z,sz,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign tenant';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["COMPLIANCE"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'policy';END IF;
 IF scc.a16_partner_workspace(b,sb,q||'{"query":"Owner Fixture"}')->'links' IS DISTINCT FROM '[]'::jsonb OR scc.a16_partner_workspace(b,sb,q)->'links'->0->>'basic' IS NOT NULL THEN RAISE EXCEPTION 'restricted scope';END IF;
 IF has_function_privilege('anon','scc.a16_partner_workspace(uuid,uuid,jsonb)','EXECUTE') OR has_table_privilege('scc_app_login','scc."ServiceProvider"','SELECT') THEN RAISE EXCEPTION 'ACL';END IF;
 RAISE NOTICE 'PASS M77 type/replay/verification, active BASIC name projection, due bands, denied foreign/pending/restricted reads';
END $fixture$;
ROLLBACK;
