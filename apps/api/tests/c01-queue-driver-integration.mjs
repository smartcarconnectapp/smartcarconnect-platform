import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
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
const browserEnabled = process.env.C01_BROWSER === '1';
const tokens = Object.fromEntries(Object.entries(actors).map(([key, actor]) => [
 key, [Buffer.from(JSON.stringify({alg:'HS256',typ:'JWT'})).toString('base64url'),
 Buffer.from(JSON.stringify({sub:actor.subject,session_id:actor.sessionId,role:'authenticated',exp:Math.floor(Date.now()/1000)+3600})).toString('base64url'),'fixture'].join('.')
]));
const identity = {
 config: () => browserEnabled ? {url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true} : null,
 verify: async bearer => {
  const token = bearer?.replace('Bearer ', '');
  const actor = actors[token] ?? actors[Object.keys(tokens).find(key => tokens[key] === token)];
  return actor ? {kind: 'verified', ...actor, providers: ['google']} : {kind: 'unauthorized'};
 },
};
const api = createApi(db, 'isolated-c01-queue', identity);
let browser, preview;
const browserPages = new Map();
const webOrigin = 'http://127.0.0.1:4173';

// The built application uses its real /api proxy, real API, restricted driver and
// disposable database. Only the identity provider and external marketplace
// destination are fixtures. No provider requests or real clicks leave this test.
async function startBrowserProof(destinations) {
 const {chromium, devices} = await import('../../web/node_modules/playwright/index.mjs');
 const webDir = fileURLToPath(new URL('../../web/', import.meta.url));
 preview = spawn(process.execPath, ['node_modules/vite/bin/vite.js','preview','--host','127.0.0.1','--port','4173','--strictPort'], {cwd:webDir,stdio:'inherit'});
 let ready=false;
 for (let i=0;i<80;i++) {
  if (preview.exitCode!==null) throw Error('Vite preview exited');
  if (await fetch(webOrigin).then(r=>r.ok).catch(()=>false)) {ready=true;break;}
  await new Promise(resolve=>setTimeout(resolve,250));
 }
 assert.ok(ready,'isolated web preview ready');
 browser=await chromium.launch();
 for (const [key,device] of [['member','Desktop Chrome'],['other','Pixel 7']]) {
  const context=await browser.newContext({...devices[device],serviceWorkers:'block'});
  await context.route('**/*', async route => {
   const url=route.request().url();
   if(new URL(url).origin===webOrigin) return route.continue();
   if(destinations.has(url)) return route.fulfill({contentType:'text/plain',body:'Isolated C01 marketplace destination'});
   return route.abort();
  });
  const actor=actors[key];
  await context.addInitScript(({token,actor})=>{
   if(location.origin!=='http://127.0.0.1:4173')return;
   const exp=Math.floor(Date.now()/1000)+3600;
   localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({
    access_token:token,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,
    user:{id:actor.subject,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}
   }));
  },{token:tokens[key],actor});
  const page=await context.newPage();
  await page.goto(webOrigin);
  await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click({timeout:20000});
  browserPages.set(key,{context,page});
 }
}
async function browserBuyAgain(actor,originalUrl,expectedSource,expectedUrl) {
 if(!browserEnabled)return;
 const {context,page}=browserPages.get(actor);
 const link=page.locator('a[href='+JSON.stringify(originalUrl)+']').and(page.getByRole('link',{name:/^ซื้อซ้ำ(?:ผ่าน Affiliate)? /}));
 await link.waitFor({state:'visible',timeout:15000});
 assert.equal(await link.count(),1);
 const response=page.waitForResponse(r=>r.url()===webOrigin+'/api/saved-products'&&r.request().method()==='POST'&&r.request().postDataJSON()?.action==='click');
 const popupEvent=context.waitForEvent('page');
 await link.click();
 const [r,popup]=await Promise.all([response,popupEvent]);
 assert.equal(r.status(),200);
 const body=await r.json();
 assert.deepEqual([body.reorder.source,body.reorder.originalUrl,body.reorder.effectiveUrl],[expectedSource,originalUrl,expectedUrl]);
 await popup.waitForURL(expectedUrl);
 await popup.close();
 console.log('C01 browser actual handoff: '+actor+' '+expectedSource+' '+expectedUrl);
}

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

 await new Promise(resolve => api.listen(browserEnabled ? 3001 : 0, '127.0.0.1', resolve));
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
  action: 'c01SavedListingDraft',
  requestId: randomUUID(),
  accountId,
  sourceUrl: listingUrl,
  affiliateUrl: routedUrl,
  confirmed: true,
 };
 await post('/api/admin/affiliate', 'owner', {action:'publicListing'}, 410);
 await post('/api/admin/affiliate', 'member', mapping, 403);
 await post('/api/admin/affiliate', 'owner', {...mapping,sourceUrl:'https://shopee.co.th/product/654321011/654321099'}, 409);
 const mapped = await post('/api/admin/affiliate', 'owner', mapping);
 await post('/api/admin/affiliate', 'owner', mapping);
 assert.equal(mapped.c01UnlinkedCount, 2);
 assert.equal(mapped.links.find(l=>l.shortUrl===routedUrl)?.savedBindingState,'LINKED_PENDING');
 assert.equal((await queue()).links.find(l=>l.shortUrl===routedUrl)?.savedBindingState,'LINKED_PENDING');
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
 const aliasPayload={action:'c01ConfirmSavedAlias',requestId:randomUUID(),sourceUrl:shortUrl,listingUrl,confirmed:true};
 await post('/api/admin/affiliate','member',aliasPayload,403);
 await post('/api/admin/affiliate','owner',{...aliasPayload,confirmed:false},400);
 await post('/api/admin/affiliate','owner',{...aliasPayload,listingUrl:'https://shopee.co.th/product/999/999'},409);
 const aliasMapped=await post('/api/admin/affiliate','owner',aliasPayload);
 assert.equal(aliasMapped.c01UnlinkedCount,1);
 await post('/api/admin/affiliate','owner',aliasPayload);
 const aliasNewId=randomUUID();
 await save('other',shortUrl,aliasNewId);
 assert.equal((await queue()).c01UnlinkedCount,1);
 assert.deepEqual([(await buyAgain('member',shortId)).source,(await buyAgain('other',aliasNewId)).source],['ORIGINAL','ORIGINAL']);
 const beforeHandoff = await buyAgain('member', existingBookmarkId);
 assert.deepEqual([beforeHandoff.source, beforeHandoff.effectiveUrl], ['ORIGINAL', listingUrl]);

 if(browserEnabled) {
  await startBrowserProof(new Set([shortUrl,listingUrl,listingUrl+'/',newListingUrl,routedUrl]));
  await browserBuyAgain('member',shortUrl,'ORIGINAL',shortUrl);
  await browserBuyAgain('other',listingUrl+'/','ORIGINAL',listingUrl+'/');
 }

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
 await admin.query(`INSERT INTO scc."FeatureRelease"
  (id,"featureKey",environment,version,state,"rolloutPercent","startsAt","endsAt","changedById","updatedAt")
  SELECT gen_random_uuid(),key,'DEV',1,'ACTIVE',100,now()-interval '1 minute',now()+interval '1 day',$1,now()
  FROM unnest(ARRAY['A11_PRIVATE_MATCHING','A11_AFFILIATE_HANDOFF']) AS fixture(key)`, [ownerOperatorId]);

 assert.equal((await queue()).links.find(l=>l.shortUrl===routedUrl)?.savedBindingState,'LINKED_READY');
 for (const [actor, id, url] of [
  ['member', existingBookmarkId, listingUrl],
  ['other', duplicateBookmarkId, listingUrl + '/'],
  ['member', newBookmarkId, newListingUrl],
 ]) {
  const {source, originalUrl, effectiveUrl, disclosure} = await buyAgain(actor, id);
  assert.deepEqual([source, originalUrl, effectiveUrl], ['AFFILIATE', url, routedUrl]);
  assert.ok(disclosure);
 }

 for(const [actor,id] of [['member',shortId],['other',aliasNewId]]){
  const r=await buyAgain(actor,id);
  assert.deepEqual([r.source,r.originalUrl,r.effectiveUrl],['AFFILIATE',shortUrl,routedUrl]);
 }
 await browserBuyAgain('member',listingUrl,'AFFILIATE',routedUrl);
 await browserBuyAgain('member',shortUrl,'AFFILIATE',routedUrl);
 await browserBuyAgain('other',listingUrl+'/','AFFILIATE',routedUrl);
 await browserBuyAgain('other',shortUrl,'AFFILIATE',routedUrl);
 await admin.query('UPDATE scc."C01PublicListingAlias" SET "reviewedAt"=now()-interval \'8 days\',"expiresAt"=now()-interval \'1 day\'');
 const expired=await buyAgain('member',shortId);
 assert.deepEqual([expired.source,expired.effectiveUrl],['ORIGINAL',shortUrl]);
 assert.equal((await queue()).c01UnlinkedCount,3);
 await browserBuyAgain('member',shortUrl,'ORIGINAL',shortUrl);
 await post('/api/admin/affiliate','owner',{...aliasPayload,requestId:randomUUID()});
 assert.equal((await buyAgain('other',aliasNewId)).source,'AFFILIATE');

 // A second catalog variant makes a URL without a variant ambiguous.
 await admin.query(`INSERT INTO scc."Offer"
  (id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
  SELECT gen_random_uuid(),o."marketplaceId",o."sellerId",o."productId",o."externalItemId",
   '654321013',o.currency,o.url,o.availability,now(),now()
  FROM scc."Offer" o JOIN scc."AffiliateLink" l ON l."offerId"=o.id WHERE l.id=$1`, [linkId]);
 assert.equal((await buyAgain('member',shortId)).source,'ORIGINAL','ambiguous alias must fall back');
 const ambiguous = await buyAgain('member', existingBookmarkId);
 assert.deepEqual([ambiguous.source, ambiguous.effectiveUrl], ['ORIGINAL', listingUrl]);
 if(browserEnabled)console.log('C01 actual browser + restricted HTTP + disposable PostgreSQL handoff PASS: desktop and mobile, shared mapping, original fallback; all external traffic blocked.');
 console.log('C01 mapping proof: existing and new saved items reuse a verified fixture; ambiguous and unmatched items keep their original URL.');
 console.log('C01 queue PASS: no phantom rows, canonical deduplication, original fallback, Owner-only projection.');
} finally {
 if (browser) await browser.close();
 if (preview && preview.exitCode===null) {const exited=new Promise(resolve=>preview.once('exit',resolve));preview.kill();await exited;}
 if (api.listening) await new Promise(resolve => api.close(resolve));
 await db.close();
 await admin.end();
}
