-- A11 proposed schema experiment: DISPOSABLE CI ONLY. All DDL/data rolled back.
BEGIN;
ALTER TABLE scc."SavedProduct"
 ADD COLUMN "matchMarketplace" text, ADD COLUMN "matchSellerId" text, ADD COLUMN "matchItemId" text,
 ADD COLUMN "matchVariantId" text, ADD COLUMN "matchPolicyVersion" text, ADD COLUMN "matchProofDigest" text,
 ADD COLUMN "matchExpiresAt" timestamptz(3),
 ADD CONSTRAINT "a11_proposed_saved_identity" CHECK (
 num_nonnulls("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchPolicyVersion","matchProofDigest","matchExpiresAt")=0
 OR (num_nonnulls("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchPolicyVersion","matchProofDigest","matchExpiresAt")=7
 AND "matchMarketplace"='SHOPEE_TH' AND "matchSellerId"~'^[1-9][0-9]{0,29}$' AND "matchItemId"~'^[1-9][0-9]{0,29}$'
 AND ("matchVariantId"='SINGLE_VERIFIED' OR "matchVariantId"~'^[1-9][0-9]{0,29}$')
 AND length("matchPolicyVersion") BETWEEN 1 AND 100 AND "matchProofDigest"~'^[a-f0-9]{64}$'));
CREATE INDEX "a11_proposed_saved_match_idx" ON scc."SavedProduct"("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchExpiresAt") WHERE "matchMarketplace" IS NOT NULL;
ALTER TABLE scc."AffiliateAccount"
 ADD COLUMN "channelRef" text, ADD COLUMN "authorizationPolicyVersion" text,
 ADD COLUMN "authorizationEvidenceId" uuid REFERENCES scc."EvidenceSource"(id) ON DELETE RESTRICT,
 ADD COLUMN "authorizationExpiresAt" timestamptz(3),
 ADD CONSTRAINT "a11_proposed_account_proof" CHECK(num_nonnulls("channelRef","authorizationPolicyVersion","authorizationEvidenceId","authorizationExpiresAt")=0 OR
 (num_nonnulls("channelRef","authorizationPolicyVersion","authorizationEvidenceId","authorizationExpiresAt")=4 AND length("channelRef") BETWEEN 1 AND 100 AND length("authorizationPolicyVersion") BETWEEN 1 AND 100));
ALTER TABLE scc."AffiliateLink"
 ADD COLUMN "channelRef" text, ADD COLUMN "linkPolicyVersion" text,
 ADD COLUMN "linkEvidenceId" uuid REFERENCES scc."EvidenceSource"(id) ON DELETE RESTRICT,
 ADD COLUMN "linkExpiresAt" timestamptz(3),
 ADD CONSTRAINT "a11_proposed_link_proof" CHECK(num_nonnulls("channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt")=0 OR
 (num_nonnulls("channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt")=4 AND length("channelRef") BETWEEN 1 AND 100 AND length("linkPolicyVersion") BETWEEN 1 AND 100));
CREATE UNIQUE INDEX "a11_proposed_current_link" ON scc."AffiliateLink"("accountId","offerId","channelRef") WHERE status<>'RETIRED' AND "channelRef" IS NOT NULL;
CREATE UNIQUE INDEX "a11_proposed_current_url" ON scc."AffiliateLink"("accountId","channelRef","shortUrl") WHERE status<>'RETIRED' AND "channelRef" IS NOT NULL;

INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000111'),('00000000-0000-4000-8000-000000000112');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000111','00000000-0000-4000-8000-000000000111'),('10000000-0000-4000-8000-000000000112','00000000-0000-4000-8000-000000000112');
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE u uuid:='00000000-0000-4000-8000-000000000111';s uuid:='10000000-0000-4000-8000-000000000111';
 v uuid:='00000000-0000-4000-8000-000000000112';t uuid:='10000000-0000-4000-8000-000000000112';r jsonb;
BEGIN
 IF scc.identity_admit(u,s)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(v,t)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture admission';END IF;
 r:=scc.personal_saved_products(u,s,'{"action":"save","requestId":"a1100000-0000-4000-8000-000000000111","url":"https://s.shopee.co.th/fixture_vehicle","scope":"VEHICLE"}');
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle save';END IF;
 r:=scc.personal_saved_products(v,t,'{"action":"save","requestId":"a1100000-0000-4000-8000-000000000112","url":"https://s.shopee.co.th/fixture_personal","scope":"PERSONAL"}');
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'personal save';END IF;
 r:=scc.personal_saved_products(v,t,'{"action":"save","requestId":"a1100000-0000-4000-8000-000000000113","url":"https://s.shopee.co.th/fixture_unknown","scope":"PERSONAL"}');
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'unresolved save';END IF;
 IF jsonb_array_length(scc.personal_saved_products(u,s,'{"action":"list"}')->'items')<>1 THEN RAISE EXCEPTION 'private list leak';END IF;
 BEGIN UPDATE scc."SavedProduct" SET "matchMarketplace"='SHOPEE_TH';RAISE EXCEPTION 'direct match write accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;

-- Synthetic trusted proof, not actual provider lookup or client trust.
UPDATE scc."SavedProduct" SET "matchMarketplace"='SHOPEE_TH',"matchSellerId"='987654321',"matchItemId"='987654322',"matchVariantId"='987654323',
 "matchPolicyVersion"='fixture-v1',"matchProofDigest"=repeat('a',64),"matchExpiresAt"=now()+interval '1 day'
 WHERE id IN ('a1100000-0000-4000-8000-000000000111','a1100000-0000-4000-8000-000000000112');
DO $t$ BEGIN
 BEGIN UPDATE scc."SavedProduct" SET "matchMarketplace"='SHOPEE_TH' WHERE id='a1100000-0000-4000-8000-000000000113';RAISE EXCEPTION 'partial proof accepted';EXCEPTION WHEN check_violation THEN NULL;END;
END $t$;

-- Test-only relational projections; no public/role grants or runtime function.
CREATE VIEW scc.a11_proposal_demand AS
 SELECT DISTINCT "matchMarketplace" marketplace,"matchSellerId" seller,"matchItemId" item,"matchVariantId" variant,
 'https://shopee.co.th/product/'||"matchSellerId"||'/'||"matchItemId" AS listing
 FROM scc."SavedProduct" WHERE "matchMarketplace"='SHOPEE_TH' AND "matchPolicyVersion"='fixture-v1' AND "matchExpiresAt">now();
REVOKE ALL ON scc.a11_proposal_demand FROM PUBLIC,scc_app_login;
CREATE VIEW scc.a11_proposal_eligible AS
 SELECT m.code marketplace,s."externalSellerId" seller,o."externalItemId" item,o."externalVariantKey" variant,l."shortUrl" url
 FROM scc."AffiliateLink" l JOIN scc."AffiliateAccount" a ON a.id=l."accountId" AND a."marketplaceId"=l."marketplaceId"
 JOIN scc."Offer" o ON o.id=l."offerId" AND o."marketplaceId"=l."marketplaceId"
 JOIN scc."Seller" s ON s.id=o."sellerId" AND s."marketplaceId"=o."marketplaceId"
 JOIN scc."Marketplace" m ON m.id=o."marketplaceId"
 JOIN scc."EvidenceSource" ae ON ae.id=a."authorizationEvidenceId" AND ae."reviewStatus"='VERIFIED'
 JOIN scc."EvidenceSource" le ON le.id=l."linkEvidenceId" AND le."reviewStatus"='VERIFIED'
 WHERE a."externalAccountRef"='a11-proposal-fixture' AND a.status='ACTIVE' AND a."channelAuthorizationStatus"='VERIFIED'
 AND a."channelRef"='fixture-channel' AND l."channelRef"=a."channelRef" AND a."authorizationPolicyVersion"='fixture-v1'
 AND l."linkPolicyVersion"='fixture-v1' AND a."authorizationExpiresAt">now() AND l."linkExpiresAt">now()
 AND l.status='ACTIVE' AND m.status='ACTIVE' AND s.status='ACTIVE' AND o.availability='AVAILABLE'
 AND l."shortUrl"~'^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$';
REVOKE ALL ON scc.a11_proposal_eligible FROM PUBLIC,scc_app_login;
CREATE VIEW scc.a11_proposal_missing AS
 SELECT d.* FROM scc.a11_proposal_demand d WHERE NOT EXISTS(
 SELECT 1 FROM scc.a11_proposal_eligible e WHERE (e.marketplace,e.seller,e.item,e.variant)=(d.marketplace,d.seller,d.item,d.variant));
REVOKE ALL ON scc.a11_proposal_missing FROM PUBLIC,scc_app_login;
CREATE VIEW scc.a11_proposal_reorder AS
 SELECT p.id,p."originalUrl",coalesce((SELECT CASE WHEN count(*)=1 THEN min(e.url) END FROM scc.a11_proposal_eligible e
 WHERE (e.marketplace,e.seller,e.item,e.variant)=(p."matchMarketplace",p."matchSellerId",p."matchItemId",p."matchVariantId")
 AND p."matchPolicyVersion"='fixture-v1' AND p."matchExpiresAt">now()),p."originalUrl") effective
 FROM scc."SavedProduct" p;
REVOKE ALL ON scc.a11_proposal_reorder FROM PUBLIC,scc_app_login;
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc.a11_proposal_missing WHERE seller='987654321')<>1 THEN RAISE EXCEPTION 'shared demand not deduplicated';END IF;
 IF (SELECT count(*) FROM scc.a11_proposal_reorder WHERE id IN ('a1100000-0000-4000-8000-000000000111','a1100000-0000-4000-8000-000000000112') AND effective="originalUrl")<>2 THEN RAISE EXCEPTION 'missing fallback';END IF;
END $t$;

-- Simulate owner-reviewed neutral public listing and authorized fixture-only link.
DO $t$
DECLARE mid uuid;sid uuid:=gen_random_uuid();pid uuid:=gen_random_uuid();oid uuid:=gen_random_uuid();aid uuid:=gen_random_uuid();eid uuid:=gen_random_uuid();lid uuid:=gen_random_uuid();replacement uuid:=gen_random_uuid();
BEGIN
 INSERT INTO scc."Marketplace"(id,code,name,"updatedAt") VALUES(gen_random_uuid(),'SHOPEE_TH','Shopee Thailand',now()) ON CONFLICT(code) DO NOTHING;
 SELECT id INTO mid FROM scc."Marketplace" WHERE code='SHOPEE_TH';
 INSERT INTO scc."Seller"(id,"marketplaceId","externalSellerId","displayName",status,"updatedAt") VALUES(sid,mid,'987654321','Synthetic shop','ACTIVE',now());
 INSERT INTO scc."Product"(id,title,"updatedAt") VALUES(pid,'Synthetic recurring supply',now());
 IF EXISTS(SELECT 1 FROM scc."Product" WHERE id=pid AND ("curationRevision"<>0 OR "partId" IS NOT NULL OR status<>'DRAFT')) THEN RAISE EXCEPTION 'neutral listing contaminated curation';END IF;
 INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
 VALUES(oid,mid,sid,pid,'987654322','987654323','THB','https://shopee.co.th/product/987654321/987654322','AVAILABLE',now(),now());
 INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES(eid,'Synthetic only','https://example.test/fixture',now(),'VERIFIED',now());
 INSERT INTO scc."AffiliateAccount"(id,"marketplaceId","externalAccountRef",status,"channelAuthorizationStatus","channelRef","authorizationPolicyVersion","authorizationEvidenceId","authorizationExpiresAt","updatedAt")
 VALUES(aid,mid,'a11-proposal-fixture','ACTIVE','VERIFIED','fixture-channel','fixture-v1',eid,now()+interval '1 day',now());
 INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt")
 VALUES(lid,aid,mid,oid,'https://s.shopee.co.th/fixture_central',gen_random_uuid()::text,'DRAFT','fixture-channel','fixture-v1',eid,now()+interval '1 day',now());
 IF (SELECT count(*) FROM scc.a11_proposal_missing WHERE seller='987654321')<>1 THEN RAISE EXCEPTION 'draft counted ready';END IF;
 UPDATE scc."AffiliateLink" SET status='ACTIVE' WHERE id=lid;
 IF (SELECT count(*) FROM scc.a11_proposal_missing WHERE seller='987654321')<>0 THEN RAISE EXCEPTION 'eligible task remained';END IF;
 IF (SELECT count(*) FROM scc.a11_proposal_reorder WHERE id IN ('a1100000-0000-4000-8000-000000000111','a1100000-0000-4000-8000-000000000112') AND effective='https://s.shopee.co.th/fixture_central')<>2 THEN RAISE EXCEPTION 'shared route';END IF;
 IF (SELECT effective FROM scc.a11_proposal_reorder WHERE id='a1100000-0000-4000-8000-000000000113') IS DISTINCT FROM 'https://s.shopee.co.th/fixture_unknown' THEN RAISE EXCEPTION 'unresolved matched';END IF;
 BEGIN
 INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt")
 VALUES(replacement,aid,mid,oid,'https://s.shopee.co.th/fixture_duplicate',gen_random_uuid()::text,'DRAFT','fixture-channel','fixture-v1',eid,now()+interval '1 day',now());
 RAISE EXCEPTION 'duplicate live identity accepted';EXCEPTION WHEN unique_violation THEN NULL;END;
 UPDATE scc."AffiliateLink" SET status='RETIRED' WHERE id=lid;
 INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt")
 VALUES(replacement,aid,mid,oid,'https://s.shopee.co.th/fixture_replaced',gen_random_uuid()::text,'ACTIVE','fixture-channel','fixture-v1',eid,now()+interval '1 day',now());
 IF (SELECT count(*) FROM scc.a11_proposal_reorder WHERE id IN ('a1100000-0000-4000-8000-000000000111','a1100000-0000-4000-8000-000000000112') AND effective='https://s.shopee.co.th/fixture_replaced')<>2 THEN RAISE EXCEPTION 'replacement stale';END IF;
 UPDATE scc."AffiliateAccount" SET "channelAuthorizationStatus"='UNVERIFIED' WHERE id=aid;
 IF (SELECT count(*) FROM scc.a11_proposal_reorder WHERE id IN ('a1100000-0000-4000-8000-000000000111','a1100000-0000-4000-8000-000000000112') AND effective="originalUrl")<>2 THEN RAISE EXCEPTION 'revocation fallback';END IF;
 IF (SELECT "originalUrl" FROM scc."SavedProduct" WHERE id='a1100000-0000-4000-8000-000000000111') IS DISTINCT FROM 'https://s.shopee.co.th/fixture_vehicle' OR
 (SELECT "originalUrl" FROM scc."SavedProduct" WHERE id='a1100000-0000-4000-8000-000000000112') IS DISTINCT FROM 'https://s.shopee.co.th/fixture_personal' THEN RAISE EXCEPTION 'original changed';END IF;
END $t$;
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN
 BEGIN PERFORM 1 FROM scc.a11_proposal_demand;RAISE EXCEPTION 'private projection direct read accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
ROLLBACK;
SELECT 'A11 isolated proposed persistence/two-event relational proof complete' AS result;
