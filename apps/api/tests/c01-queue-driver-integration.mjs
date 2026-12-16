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
 await admin.query(`INSERT INTO scc."PlatformOperator"
  (id,"userId","authorityKind",status,"activatedAt","updatedAt")
  SELECT $1,id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"=$2`,
  [randomUUID(), actors.owner.subject]);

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
 await save('member', listingUrl);
 await save('other', listingUrl + '/');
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
 console.log('C01 queue PASS: no phantom rows, canonical deduplication, original fallback, Owner-only projection.');
} finally {
 if (api.listening) await new Promise(resolve => api.close(resolve));
 await db.close();
 await admin.end();
}
