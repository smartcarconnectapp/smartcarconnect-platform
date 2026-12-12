-- Synthetic fixture only; no real fitment or provider trust asserted.
BEGIN;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT 'a1000000-0000-4000-8000-000000000061',id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE u uuid:='00000000-0000-4000-8000-000000000004';s uuid:='10000000-0000-4000-8000-000000000004';v uuid:='20000000-0000-4000-8000-000000000004';
 p jsonb:='{"action":"create","requestId":"a1000000-0000-4000-8000-000000000062","title":"Synthetic A10 wiper","category":"WIPER","listingUrl":"https://shopee.co.th/product/123/456","listingVariant":"Synthetic size","imageUrl":"","fitmentNote":"Synthetic","sourceReference":"https://example.test/product","rightsNote":"CI fixture only"}';
 a jsonb:='{"action":"approve","requestId":"a1000000-0000-4000-8000-000000000063","productId":"a1000000-0000-4000-8000-000000000062","expectedRevision":1,"manufacturer":"A10 fixture maker","partIdentity":"WIPER-A10","make":"A10 fixture car","model":"A10 fixture model","engine":"A10ENG","variant":"A10VAR","yearFrom":2005,"yearTo":2014,"transmission":"AT","drivetrain":"2WD","variantReference":"https://example.test/vehicle","fitmentReference":"https://example.test/fitment","reviewReason":"Synthetic reviewed test only","confirmed":true}';
 o jsonb:='{"action":"review","requestId":"a1000000-0000-4000-8000-000000000064","productId":"a1000000-0000-4000-8000-000000000062","expectedRevision":2,"sellerName":"Synthetic shop","sellerReference":"https://shopee.co.th/shop/123","offerReference":"https://shopee.co.th/product/123/456","variantKey":"Synthetic size","reason":"Synthetic CI observation only","confirmed":true}';r jsonb;
BEGIN
 IF scc.a10_catalog_offers('00000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'nonowner admitted';END IF;
 IF scc.curated_products(u,s,p)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture draft';END IF;
 IF scc.curated_products(u,s,a)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture review';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"confirmed":false}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'unconfirmed';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"offerReference":"https://shopee.co.th/product/123/789"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'changed listing';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"expectedRevision":1}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'stale product';END IF;
 r:=scc.a10_catalog_offers(u,s,o);IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'items'->0->'offers')<>1 THEN RAISE EXCEPTION 'review %',r;END IF;
 IF scc.a10_catalog_offers(u,s,o)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'retry';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"reason":"Changed request"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'altered retry';END IF;
END $t$;

DO $t$
DECLARE u uuid:='00000000-0000-4000-8000-000000000004';s uuid:='10000000-0000-4000-8000-000000000004';r jsonb; aid text; oid text; lid text;
 a jsonb:='{"action":"draftAccount","requestId":"a1100000-0000-4000-8000-000000000001","externalAccountRef":"isolated-fixture"}'; l jsonb; obs jsonb;
BEGIN
 IF scc.a11_affiliate_admin('00000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'A11 nonowner admitted';END IF;
 IF scc.a11_affiliate_admin(u,'10000000-0000-4000-8000-000000000003','{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'A11 foreign session';END IF;
 IF scc.a11_affiliate_admin(u,s,a||'{"status":"ACTIVE"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'A11 activation';END IF;
 r:=scc.a11_affiliate_admin(u,s,a);IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'activationEnabled' IS DISTINCT FROM 'false' OR r->'accounts'->0->>'status' IS DISTINCT FROM 'DRAFT' OR r->'accounts'->0->>'channelAuthorizationStatus' IS DISTINCT FROM 'UNVERIFIED' THEN RAISE EXCEPTION 'A11 account %',r;END IF;
 aid:=r->'accounts'->0->>'id';oid:=r->'offers'->0->>'id';
 IF scc.a11_affiliate_admin(u,s,a)->>'status' IS DISTINCT FROM 'ready' OR scc.a11_affiliate_admin(u,s,a||'{"externalAccountRef":"changed"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'A11 account replay';END IF;
 l:=jsonb_build_object('action','draftLink','requestId','a1100000-0000-4000-8000-000000000002','accountId',aid,'offerId',oid,'providerUrl','https://s.shopee.co.th/fixtureOnly','confirmed',true);
 IF scc.a11_affiliate_admin(u,s,l||'{"providerUrl":"https://evil.example/fixture"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'A11 host';END IF;
 IF scc.a11_affiliate_admin(u,s,l||'{"confirmed":false}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'A11 no evidence';END IF;
 r:=scc.a11_affiliate_admin(u,s,l);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'links')<>1 OR r->'links'->0->>'status' IS DISTINCT FROM 'DRAFT' OR r->'links'->0->>'originalUrl' IS DISTINCT FROM 'https://shopee.co.th/product/123/456' THEN RAISE EXCEPTION 'A11 draft link %',r;END IF;
 lid:=r->'links'->0->>'id';
 r:=scc.a11_affiliate_admin(u,s,l||'{"requestId":"a1100000-0000-4000-8000-000000000003"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'links')<>1 THEN RAISE EXCEPTION 'A11 central dedup %',r;END IF;
 obs:=jsonb_build_object('action','recordObservation','requestId','a1100000-0000-4000-8000-000000000004','accountId',aid,'reportRef','fixture-report','orderKey','fixture-order','lineKey','fixture-line','eventKey','fixture-event','orderStatus','pending','commissionStatus','PENDING','amount','12.34','occurredAt','2026-01-01T00:00:00Z','confirmed',true);
 IF scc.a11_affiliate_admin(u,s,obs||'{"commissionStatus":"PAID"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'A11 premature paid';END IF;
 IF scc.a11_affiliate_admin(u,s,obs||'{"amount":"12.345"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'A11 precision';END IF;
 r:=scc.a11_affiliate_admin(u,s,obs);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'observations')<>1 OR r->'observations'->0->>'amount' IS DISTINCT FROM '12.34' THEN RAISE EXCEPTION 'A11 normalized observation %',r;END IF;
 r:=scc.a11_affiliate_admin(u,s,obs||'{"requestId":"a1100000-0000-4000-8000-000000000005"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'observations')<>1 THEN RAISE EXCEPTION 'A11 event dedup %',r;END IF;
 IF scc.a11_affiliate_admin(u,s,obs||'{"requestId":"a1100000-0000-4000-8000-000000000006","amount":"99.00"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'A11 mutated source event';END IF;
 r:=scc.a11_affiliate_admin(u,s,jsonb_build_object('action','retireLink','requestId','a1100000-0000-4000-8000-000000000007','linkId',lid));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'links'->0->>'status' IS DISTINCT FROM 'RETIRED' THEN RAISE EXCEPTION 'A11 retire %',r;END IF;
 IF scc.a11_affiliate_admin(u,s,'{"action":"activate"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'A11 unknown activation';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc."CommissionEvent" WHERE "providerEventKey"='fixture-event')<>1 OR EXISTS(SELECT 1 FROM scc."AffiliatePayout") OR EXISTS(SELECT 1 FROM scc."AffiliateLink" WHERE status='ACTIVE') THEN RAISE EXCEPTION 'A11 ledger boundary';END IF;
 IF has_table_privilege('scc_app_login','scc."AffiliateLink"','SELECT') OR has_table_privilege('scc_app_login','scc."CommissionEvent"','INSERT') OR has_function_privilege('authenticated','scc.a11_affiliate_admin(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'A11 privilege';END IF;
END $t$;
ROLLBACK;
