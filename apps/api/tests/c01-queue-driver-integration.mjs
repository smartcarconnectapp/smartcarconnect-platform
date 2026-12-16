import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';

const adminUrl = 'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc';
const runtimeUrl = 'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc';
assert.equal(process.env.MIGRATION_DATABASE_URL, adminUrl + '?schema=public');
assert.equal(process.env.SCC_ISOLATED_EXPENSE_URL, runtimeUrl);

const admin = new pg.Pool({connectionString: adminUrl});
const db = createDatabase({DATABASE_URL: runtimeUrl});
const actors = Object.fromEntries(['owner', 'member', 'other'].map(key => [
 key, {subject: randomUUID(), sessionId: randomUUID()},
]));
const identity = {
 config: () => null,
 verify: async bearer => {
  const actor = actors[bearer?.replace('Bearer ', '')];
  return actor ? {kind: 'verified', ...actor, providers: ['google']} : {kind: 'unauthorized'};
 },
};
const api = createApi(db, 'isolated-c01-queue', identity);

try {
 for (const actor of Object.values(actors)) {
  await admin.query('INSERT INTO auth.users(id) VALUES($1)', [actor.subject]);
  await admin.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)', [actor.sessionId, actor.subject]);
  assert.equal((await db.establishIdentity(actor.subject, actor.sessionId)).status, 'active');
 }
 const ownerOperatorId = randomUUID();
 await admin.query(`INSERT INTO scc."PlatformOperator"
  (id,"userId","authorityKind",status,"activatedAt","updatedAt")
  SELECT $1,id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"=$2`,
  [ownerOperatorId, actors.owner.subject]);

 await new Promise(resolve => api.listen(0, '127.0.0.1', resolve));
 const base = 'http://127.0.0.1:' + api.address().port;
 async function post(path, actor, body, expected = 200) {
  const response = await fetch(base + path, {
   method: 'POST',
   headers: {Authorization: 'Bearer ' + actor, 'Content-Type': 'application/json'},
   body: JSON.stringify(body),
  });
  const data = await response.json();
  assert.equal(response.status, expected, JSON.stringify({path, action: body.action, data}));
  return data;
 }
 const queue = () => post('/api/admin/affiliate', 'owner', {action: 'list'});
 const save = (actor, url, requestId = randomUUID()) => post('/api/saved-products', actor, {
  action: 'save', requestId, url, scope: 'UNCLASSIFIED',
 });

 assert.equal((await queue()).c01MissingCount, 0);
 const shortUrl = 'https://s.shopee.co.th/fixture_unrecognized';
 const shortId = randomUUID();
 await save('member', shortUrl, shortId);
 await save('other', 'https://th.shp.ee/fixture_other');
 const noMatches = await queue();
 assert.equal(noMatches.c01MissingCount, 0);
 assert.deepEqual(noMatches.c01MissingTasks, []);
 assert.equal(noMatches.c01UnlinkedCount, 2);
 assert.equal(noMatches.c01UnlinkedRows.length, 2);
 assert.deepEqual(noMatches.c01UnlinkedRows.map(row => row.status), ['NEEDS_REVIEW', 'NEEDS_REVIEW']);
 assert.deepEqual(new Set(noMatches.c01UnlinkedRows.map(row => row.originalUrl)), new Set([shortUrl, 'https://th.shp.ee/fixture_other']));
 assert.ok(noMatches.c01UnlinkedRows.every(row => Object.keys(row).sort().join(',') === 'draftAffiliateUrl,originalUrl,status'));
 assert.ok(noMatches.c01UnlinkedRows.every(row => row.draftAffiliateUrl === null));
 const affiliateUrl='https://s.shopee.co.th/fixture_affiliate?utm_source=portal';
 const draftPayload={action:'c01SavedUrlDraft',requestId:randomUUID(),sourceUrl:shortUrl,affiliateUrl};
 const savedDraft=await post('/api/admin/affiliate','owner',draftPayload);
 assert.equal(savedDraft.c01UnlinkedCount,2);
 assert.equal(savedDraft.activationEnabled,false);
 assert.equal(savedDraft.payoutEnabled,false);
 assert.equal(savedDraft.c01UnlinkedRows.find(row=>row.originalUrl===shortUrl).draftAffiliateUrl,affiliateUrl);
 await post('/api/admin/affiliate','owner',draftPayload);
 await post('/api/admin/affiliate','owner',{...draftPayload,requestId:randomUUID(),affiliateUrl:'https://evil.example/not-affiliate'},400);
 await post('/api/admin/affiliate','member',draftPayload,403);
 const draftOnlyReorder=await post('/api/saved-products','member',{action:'click',id:shortId,requestId:randomUUID()});
 assert.deepEqual([draftOnlyReorder.reorder.source,draftOnlyReorder.reorder.effectiveUrl],['ORIGINAL',shortUrl]);

 const reorder = await post('/api/saved-products', 'member', {
  action: 'click', id: shortId, requestId: randomUUID(),
 });
 assert.deepEqual([reorder.reorder.source, reorder.reorder.effectiveUrl], ['ORIGINAL', shortUrl]);

 const listingUrl = 'https://shopee.co.th/product/654321011/654321012';
 const existingBookmarkId = randomUUID();
 const duplicateBookmarkId = randomUUID();
 await save('member', listingUrl, existingBookmarkId);
 await save('other', listingUrl + '/', duplicateBookmarkId);
 const matched = await queue();
 assert.equal(matched.c01MissingCount, 1);
 assert.equal(matched.c01UnlinkedCount, 4);
 assert.equal(matched.c01UnlinkedRows.length, 4);
 assert.deepEqual(new Set(matched.c01UnlinkedRows.map(row => row.originalUrl)), new Set([listingUrl, listingUrl + '/', shortUrl, 'https://th.shp.ee/fixture_other']));
 assert.ok(matched.c01UnlinkedRows.every(row => typeof row.originalUrl === 'string'));
 assert.ok(matched.c01UnlinkedRows.every(row => Object.keys(row).sort().join(',') === 'draftAffiliateUrl,originalUrl,status' || Object.keys(row).sort().join(',') === 'draftAffiliateUrl,itemId,listingUrl,originalUrl,sellerId,status'));
 assert.equal(matched.c01UnlinkedRows.some(row => 'userId' in row || 'memberId' in row), false);
 const page = await post('/api/admin/affiliate', 'owner', {action: 'list', c01Offset: 2});
 assert.equal(page.c01UnlinkedCount, 4);
 assert.equal(page.c01Offset, 2);
 assert.equal(page.c01UnlinkedRows.length, 2);
 assert.deepEqual(new Set(page.c01UnlinkedRows.map(row => row.originalUrl)), new Set([shortUrl, 'https://th.shp.ee/fixture_other']));
 await post('/api/admin/affiliate', 'owner', {action: 'list', c01Offset: -1}, 400);
 assert.deepEqual(matched.c01MissingTasks, [
  {sellerId: '654321011', itemId: '654321012', listingUrl, status: 'MISSING'},
 ]);
 await post('/api/admin/affiliate', 'member', {action: 'list'}, 403);

 // Exercise the Owner's canonical association writer and the insert-time binding.
 await admin.query("INSERT INTO scc.\"Marketplace\" (id,code,name,\"updatedAt\") VALUES (gen_random_uuid(),'SHOPEE_TH','Shopee Thailand',now()) ON CONFLICT (code) DO NOTHING");
 const accountId = randomUUID();
 await admin.query(`INSERT INTO scc."AffiliateAccount"
  (id,"marketplaceId","externalAccountRef","updatedAt")
  SELECT $1,id,'c01-association-ci',now() FROM scc."Marketplace" WHERE code='SHOPEE_TH'`, [accountId]);

 const routedUrl = 'https://s.shopee.co.th/fixture_c01_routing';
 const mapping = {
  action: 'publicListing',
  requestId: randomUUID(),
  accountId,
  sellerId: '654321011',
  itemId: '654321012',
  variantId: 'SINGLE_VERIFIED',
  publicTitle: 'Synthetic C01 product',
  sellerName: 'Synthetic C01 shop',
  providerUrl: routedUrl,
  confirmed: true,
 };
 await post('/api/admin/affiliate', 'member', mapping, 403);
 const mapped = await post('/api/admin/affiliate', 'owner', mapping);
 await post('/api/admin/affiliate', 'owner', mapping);
 assert.equal(mapped.c01UnlinkedCount, 2);
 assert.equal(mapped.c01UnlinkedRows.some(row => row.originalUrl === listingUrl ||
  row.originalUrl === listingUrl + '/'), false, 'mapped items leave the saved URL queue');

 const storedLink = await admin.query('SELECT id,status FROM scc."AffiliateLink" WHERE "shortUrl"=$1', [routedUrl]);
 assert.equal(storedLink.rowCount, 1, 'mapping retry keeps one link');
 const {id: linkId, status: linkStatus} = storedLink.rows[0];
 assert.equal(linkStatus, 'DRAFT');

 const newBookmarkId = randomUUID();
 const newListingUrl = 'https://www.shopee.co.th/product/654321011/654321012';
 await save('member', newListingUrl, newBookmarkId);
 const bookmarkedIds = [existingBookmarkId, duplicateBookmarkId, newBookmarkId];
 const bound = await admin.query('SELECT id,"affiliateLinkId" FROM scc."SavedProduct" WHERE id=ANY($1::uuid[])', [bookmarkedIds]);
 assert.equal(bound.rowCount, bookmarkedIds.length);
 for (const row of bound.rows) assert.equal(row.affiliateLinkId, linkId);
 assert.equal((await queue()).c01UnlinkedCount, 2, 'new matching bookmark reuses the same mapping');

 const buyAgain = async (actor, id) => (await post('/api/saved-products', actor, {
  action: 'click', id, requestId: randomUUID(),
 })).reorder;
 const beforeHandoff = await buyAgain('member', existingBookmarkId);
 assert.deepEqual([beforeHandoff.source, beforeHandoff.effectiveUrl], ['ORIGINAL', listingUrl]);

 // Qualification records and release flags here belong only to the disposable PostgreSQL fixture.
 const accountEvidence = randomUUID();
 const linkEvidence = randomUUID();
 await admin.query(`INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt")
  VALUES ($1,'Synthetic account authorization','https://example.test/c01',now(),'VERIFIED',now()),
         ($2,'Synthetic link validation',$3,now(),'VERIFIED',now())`, [accountEvidence, linkEvidence, routedUrl]);
 await admin.query(`UPDATE scc."AffiliateAccount" SET status='ACTIVE',"channelAuthorizationStatus"='VERIFIED',
  "channelRef"='c01-ci-channel',"authorizationPolicyVersion"='c01-ci-v1',"authorizationEvidenceId"=$2,
  "authorizationExpiresAt"=now()+interval '1 day' WHERE id=$1`, [accountId, accountEvidence]);
 await admin.query(`UPDATE scc."AffiliateLink" SET status='ACTIVE',"channelRef"='c01-ci-channel',
  "linkPolicyVersion"='c01-ci-v1',"linkEvidenceId"=$2,"linkExpiresAt"=now()+interval '1 day' WHERE id=$1`, [linkId, linkEvidence]);
 // Only the Owner's selected bookmark and exact eligible link can be released.
 const ownerBookmarkId=randomUUID();
 const otherOwnerBookmarkId=randomUUID();
 await save('owner',listingUrl,ownerBookmarkId);
 await save('owner',newListingUrl,otherOwnerBookmarkId);
 const releaseKey='C01_DEV_OWNER_HANDOFF:'+ownerBookmarkId+':'+linkId;
 const releaseId=randomUUID();
 const insertScoped=async()=>admin.query(`INSERT INTO scc."FeatureRelease"
  (id,"featureKey",environment,version,state,"rolloutPercent","startsAt","endsAt","changedById","updatedAt")
  VALUES($1,$2,'DEV',1,'ACTIVE',100,now()-interval '1 minute',now()+interval '1 hour',$3,now())`,[releaseId,releaseKey,ownerOperatorId]);
 assert.equal((await buyAgain('owner',ownerBookmarkId)).source,'ORIGINAL','no scope means no handoff');
 await insertScoped();
 const scoped=await buyAgain('owner',ownerBookmarkId);
 assert.deepEqual([scoped.source,scoped.originalUrl,scoped.effectiveUrl],['AFFILIATE',listingUrl,routedUrl]);
 assert.ok(scoped.disclosure);
 assert.equal((await buyAgain('owner',otherOwnerBookmarkId)).source,'ORIGINAL','not the selected bookmark');
 assert.equal((await buyAgain('member',existingBookmarkId)).source,'ORIGINAL','not the Owner');
 assert.equal((await buyAgain('other',duplicateBookmarkId)).source,'ORIGINAL','not the Owner');
 const original=await post('/api/saved-products','owner',{action:'click',id:ownerBookmarkId,requestId:randomUUID(),preferOriginal:true});
 assert.deepEqual([original.reorder.source,original.reorder.effectiveUrl],['ORIGINAL',listingUrl]);
 await post('/api/saved-products','member',{action:'click',id:ownerBookmarkId,requestId:randomUUID()},403);
 const acl=await admin.query(`SELECT count(*)::int AS leaks FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='scc' AND p.proname IN ('c01_scoped_dev_link','a11_qualified_accounts','a11_qualified_links')
    AND (has_function_privilege('scc_app_login',p.oid,'EXECUTE') OR has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE'))`);
 assert.equal(acl.rows[0].leaks,0);
 const scopedReport=await post('/api/saved-products','owner',{action:'reportLink',id:ownerBookmarkId,requestId:randomUUID(),consent:true});
 assert.equal(scopedReport.reportRecorded,true);
 // Revocation, expiry, invalid evidence and draft link all fail closed without global flags.
 await admin.query(`UPDATE scc."AffiliateLink" SET status='DRAFT' WHERE id=$1`,[linkId]);
 assert.equal((await buyAgain('owner',ownerBookmarkId)).source,'ORIGINAL');
 await admin.query(`UPDATE scc."AffiliateLink" SET status='ACTIVE' WHERE id=$1`,[linkId]);
 await admin.query(`UPDATE scc."EvidenceSource" SET "reviewStatus"='UNVERIFIED' WHERE id=$1`,[linkEvidence]);
 assert.equal((await buyAgain('owner',ownerBookmarkId)).source,'ORIGINAL');
 await admin.query(`UPDATE scc."EvidenceSource" SET "reviewStatus"='VERIFIED' WHERE id=$1`,[linkEvidence]);
 await admin.query(`UPDATE scc."FeatureRelease" SET "startsAt"=now()-interval '2 hours',"endsAt"=now()-interval '1 hour' WHERE id=$1`,[releaseId]);
 assert.equal((await buyAgain('owner',ownerBookmarkId)).source,'ORIGINAL');
 await admin.query(`UPDATE scc."FeatureRelease" SET "startsAt"=now()-interval '1 minute',"endsAt"=now()+interval '1 hour' WHERE id=$1`,[releaseId]);
 await admin.query(`UPDATE scc."FeatureRelease" SET state='DRAFT' WHERE id=$1`,[releaseId]);
 assert.equal((await buyAgain('owner',ownerBookmarkId)).source,'ORIGINAL');
 console.log('C01 scoped DEV handoff: exact Owner bookmark only, provider gates, fallback, report and ACL verified on disposable fixtures.');

 await admin.query(`INSERT INTO scc."FeatureRelease"
  (id,"featureKey",environment,version,state,"rolloutPercent","startsAt","endsAt","changedById","updatedAt")
  SELECT gen_random_uuid(),key,'DEV',1,'ACTIVE',100,now()-interval '1 minute',now()+interval '1 day',$1,now()
  FROM unnest(ARRAY['A11_PRIVATE_MATCHING','A11_AFFILIATE_HANDOFF']) AS fixture(key)`, [ownerOperatorId]);

 for (const [actor, id, url] of [
  ['member', existingBookmarkId, listingUrl],
  ['other', duplicateBookmarkId, listingUrl + '/'],
  ['member', newBookmarkId, newListingUrl],
 ]) {
  const {source, originalUrl, effectiveUrl, disclosure} = await buyAgain(actor, id);
  assert.deepEqual([source, originalUrl, effectiveUrl], ['AFFILIATE', url, routedUrl]);
  assert.ok(disclosure);
 }

 const unmatched = await buyAgain('member', shortId);
 assert.deepEqual([unmatched.source, unmatched.effectiveUrl], ['ORIGINAL', shortUrl]);

 // A second catalog variant makes a URL without a variant ambiguous.
 await admin.query(`INSERT INTO scc."Offer"
  (id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
  SELECT gen_random_uuid(),o."marketplaceId",o."sellerId",o."productId",o."externalItemId",
   '654321013',o.currency,o.url,o.availability,now(),now()
  FROM scc."Offer" o JOIN scc."AffiliateLink" l ON l."offerId"=o.id WHERE l.id=$1`, [linkId]);
 const ambiguous = await buyAgain('member', existingBookmarkId);
 assert.deepEqual([ambiguous.source, ambiguous.effectiveUrl], ['ORIGINAL', listingUrl]);
 console.log('C01 mapping proof: existing and new saved items reuse a verified fixture; ambiguous and unmatched items keep their original URL.');
 console.log('C01 queue PASS: no phantom rows, canonical deduplication, original fallback, Owner-only projection.');
} finally {
 if (api.listening) await new Promise(resolve => api.close(resolve));
 await db.close();
 await admin.end();
}
