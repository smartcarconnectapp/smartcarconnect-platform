-- A09 isolated owner role and draft lifecycle; rollback all fixture data.
BEGIN;
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'A09 ordinary owner admitted';END IF;
END $t$;
RESET ROLE;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT '90000000-0000-4000-8000-000000000001',id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE r jsonb;p jsonb:='{"action":"create","requestId":"90000000-0000-4000-8000-000000000002","title":"Synthetic curated filter","category":"OIL_FILTER","listingUrl":"https://example.test/item","listingVariant":"Synthetic variant","imageUrl":"","fitmentNote":"Unverified synthetic candidate","sourceReference":"https://example.test/evidence","rightsNote":"Synthetic test only"}';e jsonb;
BEGIN
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'status'<>'DRAFT' OR r->'items'->0->>'evidenceStatus'<>'UNVERIFIED' THEN RAISE EXCEPTION 'A09 create %',r;END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);
 IF r->'items'->0->>'revision'<>'1' THEN RAISE EXCEPTION 'A09 replay';END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p||'{"title":"Changed replay"}')->>'status'<>'conflict' THEN RAISE EXCEPTION 'A09 altered replay';END IF;
 e:=p||'{"action":"edit","requestId":"90000000-0000-4000-8000-000000000003","productId":"90000000-0000-4000-8000-000000000002","expectedRevision":1,"title":"Updated draft"}';
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',e);
 IF r->'items'->0->>'revision'<>'2' OR r->'items'->0->>'title'<>'Updated draft' THEN RAISE EXCEPTION 'A09 edit %',r;END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',e||'{"requestId":"90000000-0000-4000-8000-000000000004"}')->>'status'<>'conflict' THEN RAISE EXCEPTION 'A09 stale edit';END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p||'{"requestId":"90000000-0000-4000-8000-000000000005","listingUrl":"javascript:alert(1)"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'A09 unsafe URL';END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"disable","requestId":"90000000-0000-4000-8000-000000000006","productId":"90000000-0000-4000-8000-000000000002","expectedRevision":2}');
 IF r->'items'->0->>'status'<>'RETIRED' THEN RAISE EXCEPTION 'A09 disable %',r;END IF;
 IF has_table_privilege(current_user,'scc."Product"','INSERT') THEN RAISE EXCEPTION 'A09 broad grant';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc."CatalogReview" WHERE "productId"='90000000-0000-4000-8000-000000000002' AND state='WITHDRAWN')<>2 OR (SELECT count(*) FROM scc."AuditEvent" WHERE "entityRef"='90000000-0000-4000-8000-000000000002' AND "platformOperatorId"='90000000-0000-4000-8000-000000000001')<>3 THEN RAISE EXCEPTION 'A09 audit or review lifecycle';END IF;
END $t$;
UPDATE scc."PlatformOperator" SET status='REVOKED',"revokedAt"=now() WHERE id='90000000-0000-4000-8000-000000000001';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'A09 revoked admitted';END IF;END $t$;
RESET ROLE;
ROLLBACK;
