-- Unified customer table, local synthetic data only.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000781'),('00000000-0000-4000-8000-000000000782'),('00000000-0000-4000-8000-000000000783');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000781','00000000-0000-4000-8000-000000000781'),('10000000-0000-4000-8000-000000000782','00000000-0000-4000-8000-000000000782'),('10000000-0000-4000-8000-000000000783','00000000-0000-4000-8000-000000000783');
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000781'; b uuid:='00000000-0000-4000-8000-000000000782'; z uuid:='00000000-0000-4000-8000-000000000783'; sa uuid:='10000000-0000-4000-8000-000000000781'; sb uuid:='10000000-0000-4000-8000-000000000782'; sz uuid:='10000000-0000-4000-8000-000000000783'; pr uuid:='20000000-0000-4000-8000-000000000781'; i uuid:='30000000-0000-4000-8000-000000000781'; j uuid:='30000000-0000-4000-8000-000000000782'; au uuid; q jsonb; r jsonb; today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date; link uuid; cursor_data jsonb;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid;
 PERFORM scc.identity_admit(b,sb); PERFORM scc.identity_admit(z,sz);
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Provider fixture','providerKind','INSPECTION_STATION'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'register'; END IF;
 q:=jsonb_build_object('action','draft','providerId',pr,'intakeId',i,'vehicleName','Vehicle 123 Province','ownerName','Fixture Owner','taxExpiresOn',today+5,'insuranceExpiresOn',today+150);
 IF scc.a16_intake(b,sb,q)->>'state' IS DISTINCT FROM 'DRAFT' OR scc.a16_intake(b,sb,q)->>'state' IS DISTINCT FROM 'DRAFT' OR scc.a16_intake(z,sz,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'draft and replay'; END IF;
 IF scc.a16_intake(b,sb,q||'{"ownerName":"changed"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'changed replay';END IF;
 IF scc.a16_intake(b,sb,q||jsonb_build_object('intakeId',j,'vehicleName','Second Vehicle','taxExpiresOn',today-2))->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'second';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','ALL','query','');
 r:=scc.provider_customer_rows(b,sb,q);
 IF jsonb_array_length(r->'rows')<>2 OR r->'rows'->0->>'id' IS DISTINCT FROM j::text THEN RAISE EXCEPTION 'sort %',r;END IF;
 IF scc.provider_customer_rows(z,sz,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign rows';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"due":"DUE7","query":"province"}');
 IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'ownerName' IS DISTINCT FROM 'Fixture Owner' THEN RAISE EXCEPTION 'filter %',r;END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',i,'recipientCode',au))->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'invite';END IF;
 IF scc.a16_intake(a,sa,jsonb_build_object('action','claim','intakeId',i,'newVehicle',true,'importDates',true,'categories','["BASIC","COMPLIANCE"]'::jsonb))->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'claim';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"province"}');
 IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'kind' IS DISTINCT FROM 'LINK' OR r->'rows'->0->>'vehicleName' IS DISTINCT FROM 'Vehicle 123 Province' THEN RAISE EXCEPTION 'single canonical row after claim %',r;END IF;
 link:=(r->'rows'->0->>'id')::uuid;
 IF jsonb_array_length(scc.a16_partner_workspace(b,sb,jsonb_build_object('action','portfolio','providerId',pr,'linkId',link))->'links')<>1 THEN RAISE EXCEPTION 'detail'; END IF;
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id=i AND nickname='Vehicle 123 Province')<>1 THEN RAISE EXCEPTION 'canonical name'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','revoke','linkId',link))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'revoke'; END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>1 THEN RAISE EXCEPTION 'revoked'; END IF;
 INSERT INTO scc."ProviderVehicleIntake"(id,"providerId","createdById","vehicleName","ownerName","taxExpiresOn","updatedAt")
 SELECT md5('m78-row-'||n)::uuid,pr,(SELECT id FROM scc."AppUser" WHERE "authSubject"=b),'Scale '||n,'Fixture',today+10,now() FROM generate_series(1,205) n;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"Scale"}');
 IF jsonb_array_length(r->'rows')<>100 OR r->'next' IS NULL THEN RAISE EXCEPTION 'first page'; END IF;
 cursor_data:=r->'next';r:=scc.provider_customer_rows(b,sb,q||'{"query":"Scale"}'||jsonb_build_object('after',cursor_data));
 IF jsonb_array_length(r->'rows')<>100 THEN RAISE EXCEPTION 'second page'; END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"query":"Scale"}'||jsonb_build_object('after',r->'next'));
 IF jsonb_array_length(r->'rows')<>5 OR r->>'next' IS NOT NULL THEN RAISE EXCEPTION 'final page'; END IF;
 RAISE NOTICE 'PASS M78 206 rows, global sort/filter, recipient-bound claim, no duplicate, revocation, exact cursor';
END $test$;
ROLLBACK;
