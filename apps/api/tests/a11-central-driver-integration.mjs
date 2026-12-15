import assert from 'node:assert/strict';
import pg from 'pg';
import {createHash,randomUUID} from 'node:crypto';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
// Actual native M18, restricted driver, real HTTP. Run only in the existing disposable CI PostgreSQL.
const url=process.env.SCC_ISOLATED_EXPENSE_URL;
assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
assert.equal(process.env.MIGRATION_DATABASE_URL,'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=public');
const admin=new pg.Pool({connectionString:'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc'});
const db=createDatabase({DATABASE_URL:url});
const actors=Object.fromEntries(['vehicle','personal','owner'].map((n,i)=>[n,{subject:'00000000-0000-4000-8000-000000000'+(111+i),sessionId:'10000000-0000-4000-8000-000000000'+(111+i)}]));
const pushCalls=[];let pushOutcome='accepted';const pushKey='B'+'A'.repeat(86);const pushTransport={publicKey:pushKey,send:async endpoint=>{pushCalls.push(endpoint);return pushOutcome;}};
const api=createApi(db,'isolated-m18',{verify:async h=>{const a=actors[h?.replace('Bearer ','')];return a?{kind:'verified',...a,providers:['google']}:{kind:'unauthorized'};},config:()=>null},undefined,undefined,pushTransport);
const q=async(sql,args=[])=>admin.query(sql,args);
const one=async(sql,args=[])=> (await q(sql,args)).rows[0];
const hash=s=>createHash('sha256').update(s).digest('hex');
const urls={vehicle:'https://s.shopee.co.th/fixture_vehicle',personal:'https://s.shopee.co.th/fixture_personal',unknown:'https://s.shopee.co.th/fixture_unknown',other:'https://s.shopee.co.th/fixture_other'};
const ids=Object.fromEntries(Object.keys(urls).map(k=>[k,randomUUID()]));
const seller='987654321',item='987654322',variant='987654323',otherVariant='987654324';
const central='https://s.shopee.co.th/fixture_central',replacement='https://s.shopee.co.th/fixture_replaced';
try{
 for(const a of Object.values(actors)){
  await q('INSERT INTO auth.users(id) VALUES($1)',[a.subject]);
  await q('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[a.sessionId,a.subject]);
  assert.equal((await db.establishIdentity(a.subject,a.sessionId)).status,'active');
 }
 const op=randomUUID();
 await q(`INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") SELECT $1,id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"=$2`,[op,actors.owner.subject]);
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 async function post(path,p,who='owner',code=200){
  const response=await fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+who},body:JSON.stringify(p)});
  const body=await response.json();assert.equal(response.status,code,JSON.stringify({path,action:p.action,status:response.status,body}));return body;
 }
 const saved='/api/saved-products',aff='/api/admin/affiliate';
 const save=async(who,k,scope)=>post(saved,{action:'save',requestId:ids[k],url:urls[k],scope},who);
 const list=async()=>post(aff,{action:'list'});
 const click=async(who,k,preferOriginal=false,requestId=randomUUID())=>post(saved,{action:'click',id:ids[k],requestId,preferOriginal},who);
 await save('vehicle','vehicle','VEHICLE');await save('personal','personal','PERSONAL');await save('personal','unknown','PERSONAL');await save('personal','other','PERSONAL');
 let result=await list();assert.equal(result.queueEnabled,false);assert.equal(result.missingCount,0);assert.deepEqual(result.tasks,[]);
 assert.equal(result.c01MissingCount,0,'short links with no exact public identity do not create empty queue rows');
 assert.deepEqual(result.c01MissingTasks,[]);
 await post(aff,{action:'list'},'personal',403);
 await post(saved,{action:'click',id:ids.vehicle,requestId:randomUUID()},'personal',403);
 await post(saved,{action:'bindIdentity',id:ids.vehicle,verified:true},'vehicle',400);
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,urls.vehicle);
 // Actual application role may not forge proof, read private helpers, or modify tables.
 const grants=await one(`SELECT has_function_privilege('scc_app_login','scc.a11_bind_saved_identity(uuid,uuid,uuid,integer,text,text,text,text,text,text,timestamptz)','EXECUTE') bind,
 has_function_privilege('scc_app_login','scc.a11_tasks()','EXECUTE') task,
 has_table_privilege('scc_app_login','scc."SavedProduct"','SELECT') read_saved,
 has_table_privilege('scc_app_login','scc."SavedProduct"','UPDATE') write_saved`);
 assert.deepEqual(grants,{bind:false,task:false,read_saved:false,write_saved:false});
 const aid=randomUUID(),eid=randomUUID();
 await q(`INSERT INTO scc."Marketplace"(id,code,name,"updatedAt") VALUES(gen_random_uuid(),'SHOPEE_TH','Shopee Thailand',now()) ON CONFLICT(code) DO NOTHING`);
 const mid=(await one(`SELECT id FROM scc."Marketplace" WHERE code='SHOPEE_TH'`)).id;
 await q(`INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES($1,'Synthetic account permission','https://example.test/fixture',now(),'VERIFIED',now())`,[eid]);
 await q(`INSERT INTO scc."AffiliateAccount"(id,"marketplaceId","externalAccountRef",status,"channelAuthorizationStatus","channelRef","authorizationPolicyVersion","authorizationEvidenceId","authorizationExpiresAt","updatedAt")
 VALUES($1,$2,'a11-ci-fixture','ACTIVE','VERIFIED','fixture-channel','fixture-v1',$3,now()+interval '2 days',now())`,[aid,mid,eid]);
 async function bind(who,k,selectedVariant=variant,revision=1,original=urls[k]){
  const a=actors[who];return (await one(`SELECT scc.a11_bind_saved_identity($1,$2,$3,$4,$5,$6,$7,$8,'fixture-v1',$9,now()+interval '1 day') ok`,[a.subject,a.sessionId,ids[k],revision,hash(original),seller,item,selectedVariant,hash('synthetic proof '+k)])).ok;
 }
 assert.equal(await bind('vehicle','vehicle'),false,'no privacy release');
 async function release(key){await q(`INSERT INTO scc."FeatureRelease"(id,"featureKey",environment,version,state,"rolloutPercent","startsAt","endsAt","changedById","updatedAt") VALUES(gen_random_uuid(),$1,'DEV',1,'ACTIVE',100,now()-interval '1 minute',now()+interval '1 day',$2,now())`,[key,op]);}
 await release('A11_PRIVATE_MATCHING');
 assert.equal(await bind('personal','vehicle'),false);
 assert.equal(await bind('vehicle','vehicle',variant,2),false);
 assert.equal(await bind('vehicle','vehicle',variant,1,urls.personal),false);
 assert.equal(await bind('vehicle','vehicle'),true);
 assert.equal(await bind('vehicle','vehicle',otherVariant),false);
 assert.equal(await bind('vehicle','vehicle'),true);
 assert.equal(await bind('personal','personal'),true);
 assert.equal(await bind('personal','other',otherVariant),true);
 await assert.rejects(q(`UPDATE scc."SavedProduct" SET "matchMarketplace"='SHOPEE_TH' WHERE id=$1`,[ids.unknown]),e=>e.code==='23514');
 result=await list();assert.equal(result.queueEnabled,true);assert.equal(result.missingCount,0);assert.deepEqual(result.tasks,[]);
 const temporaryBookmarks=[];
 for(let i=0;i<4;i++){
  const subject=randomUUID(),sessionId=randomUUID(),name='threshold'+i;
  actors[name]={subject,sessionId};await q('INSERT INTO auth.users(id) VALUES($1)',[subject]);await q('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sessionId,subject]);
  assert.equal((await db.establishIdentity(subject,sessionId)).status,'active');
  for(const v of [otherVariant,...(i<3?[variant]:[])]){
   const bookmark=randomUUID(),original='https://s.shopee.co.th/'+bookmark;
   temporaryBookmarks.push(bookmark);await post(saved,{action:'save',requestId:bookmark,url:original,scope:'UNCLASSIFIED'},name);
   assert.equal((await one(`SELECT scc.a11_bind_saved_identity($1,$2,$3,1,$4,$5,$6,$7,'fixture-v1',$8,now()+interval '1 day') ok`,[subject,sessionId,bookmark,hash(original),seller,item,v,hash('threshold '+bookmark)])).ok,true);
  }
  const snapshot=await list();assert.equal(snapshot.missingCount,i===3?2:i===2?1:0);
 }
 result=await list();
 assert.equal(result.queueEnabled,true);assert.equal(result.missingCount,2);assert.equal(result.tasks.length,2);
 assert.ok(result.tasks.every(t=>Object.keys(t).sort().join(',')==='accountId,channelRef,itemId,listingUrl,sellerId,status,taskKey,variantId'));
 assert.ok(!JSON.stringify(result.tasks).includes('fixture_vehicle')&&!JSON.stringify(result.tasks).includes('fixture_personal'));
 const task=result.tasks.find(t=>t.variantId===variant),otherTask=result.tasks.find(t=>t.variantId===otherVariant);
 assert.equal(task.listingUrl,'https://shopee.co.th/product/'+seller+'/'+item);
 const payload={action:'taskDraft',requestId:randomUUID(),taskKey:task.taskKey,providerUrl:central,publicTitle:'Synthetic recurring supply',sellerName:'Synthetic shop',reason:'Synthetic CI public listing review only',confirmed:true};
 await post(aff,payload,'personal',403);
 await post(aff,{...payload,confirmed:false},'owner',400);
 await post(aff,{...payload,taskKey:'f'.repeat(64)},'owner',409);
 await post(aff,{...payload,providerUrl:'https://evil.example/fixture'},'owner',400);
 // Concurrent retry of identical owner action is exactly once.
 const retries=await Promise.all([post(aff,payload),post(aff,payload),post(aff,payload)]);
 for(const r of retries){assert.equal(r.missingCount,1);assert.equal(r.tasks.find(t=>t.taskKey===task.taskKey).status,'UNDER_REVIEW');assert.equal(r.links.filter(l=>l.shortUrl===central).length,1);}
 await post(aff,{...payload,providerUrl:replacement},'owner',409);
 await post(aff,{...payload,requestId:randomUUID()},'owner',409);
 // A duplicate URL for a different variant must roll back newly-created neutral catalog rows.
 await post(aff,{...payload,requestId:randomUUID(),taskKey:otherTask.taskKey},'owner',409);
 assert.equal(Number((await one(`SELECT count(*) n FROM scc."Offer" WHERE "externalItemId"=$1 AND "externalVariantKey"=$2`,[item,otherVariant])).n),0);
 // Revoke low-cohort demand before replay: old request must not authorize response.
 await q('DELETE FROM scc."SavedProduct" WHERE id=ANY($1::uuid[])',[temporaryBookmarks]);
 assert.deepEqual((await list()).tasks,[]);await post(aff,payload,'owner',409);
 const row=await one(`SELECT l.id,l."linkEvidenceId",l.status,l."offerId",p."curationRevision",p."partId",p.status product_status,e."reviewStatus" FROM scc."AffiliateLink" l JOIN scc."Offer" o ON o.id=l."offerId" JOIN scc."Product" p ON p.id=o."productId" JOIN scc."EvidenceSource" e ON e.id=l."linkEvidenceId" WHERE l."shortUrl"=$1`,[central]);
 assert.equal(row.status,'DRAFT');assert.equal(row.reviewStatus,'UNVERIFIED');assert.equal(row.curationRevision,0);assert.equal(row.partId,null);assert.equal(row.product_status,'DRAFT');
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,urls.vehicle);
 // Synthetic independent link qualification in disposable CI ONLY; no runtime activation endpoint.
 await q(`UPDATE scc."EvidenceSource" SET "reviewStatus"='VERIFIED' WHERE id=$1`,[row.linkEvidenceId]);
 await q(`UPDATE scc."AffiliateLink" SET status='ACTIVE' WHERE id=$1`,[row.id]);
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,urls.vehicle,'handoff gate closed');
 await release('A11_AFFILIATE_HANDOFF');
 for(const k of ['vehicle','personal']){
  const r=await click(k,k);assert.equal(r.reorder.originalUrl,urls[k]);assert.equal(r.reorder.effectiveUrl,central);assert.equal(r.reorder.source,'AFFILIATE');assert.ok(r.reorder.disclosure);
  assert.equal(r.items.find(i=>i.id===ids[k]).purchaseCount,0);
  assert.equal((await click(k,k,true)).reorder.effectiveUrl,urls[k]);
 }
 // Member issue reports are voluntary, consented, owner-resolved and scoped to a centrally eligible link.
 const vehicleReport={action:'reportLink',id:ids.vehicle,requestId:randomUUID(),consent:true};
 const personalReport={action:'reportLink',id:ids.personal,requestId:randomUUID(),consent:true};
 await post(saved,{...vehicleReport,consent:false},'vehicle',400);
 await post(saved,{...vehicleReport,originalUrl:urls.vehicle},'vehicle',400);
 await post(saved,vehicleReport,'personal',403);
 const concurrentReports=await Promise.all([
  post(saved,vehicleReport,'vehicle'),
  post(saved,personalReport,'personal')
 ]);
 assert.ok(concurrentReports.every(x=>x.reportRecorded===true));
 assert.deepEqual(concurrentReports.map(x=>x.reportAlreadyOpen).sort(),[false,true]);
 const replayedReport=await post(saved,vehicleReport,'vehicle');
 assert.equal(replayedReport.reportAlreadyOpen,true);
 assert.equal(replayedReport.items.find(i=>i.id===ids.vehicle).affiliateAvailable,true);
 const ownerReportView=await post(aff,{action:'list'},'owner');
 const ownerReport=ownerReportView.linkReports.find(x=>x.linkId===row.id);
 assert.ok(ownerReport);
 const ownerReportJson=JSON.stringify(ownerReportView.linkReports);
 assert.ok(ownerReportJson.includes(row.id));
 assert.ok(ownerReportJson.includes(central));
 assert.ok(!ownerReportJson.includes(ids.vehicle));
 assert.ok(!ownerReportJson.includes(ids.personal));
 assert.ok(!ownerReportJson.includes(urls.vehicle));
 assert.ok(!ownerReportJson.includes(urls.personal));
 assert.ok(!ownerReportJson.includes(actors.vehicle.subject));
 assert.equal(Number((await one(`SELECT count(*) n FROM scc."AuditEvent" WHERE "entityType"='AffiliateLink' AND "entityRef"=$1 AND action='A11_LINK_REPORT'`,[row.id])).n),1);
 const acknowledge={action:'retireLink',requestId:randomUUID(),linkId:row.id,expectedReportedAt:ownerReport.reportedAt,decision:'ACKNOWLEDGE',confirmed:true};
 await post(aff,{...acknowledge,confirmed:false},'owner',400);
 await post(aff,{...acknowledge,expectedReportedAt:'2026-01-01T00:00:00.000Z'},'owner',409);
 await post(aff,acknowledge,'personal',403);
 let reviewed=await post(aff,acknowledge,'owner');
 assert.ok(!reviewed.linkReports.some(x=>x.linkId===row.id));
 assert.equal((await one(`SELECT status FROM scc."AffiliateLink" WHERE id=$1`,[row.id])).status,'ACTIVE');
 await post(aff,acknowledge,'owner'); // Exact idempotent replay.
 assert.equal(Number((await one(`SELECT count(*) n FROM scc."AuditEvent" WHERE "entityType"='AffiliateLink' AND "entityRef"=$1 AND action='A11_LINK_REPORT_REVIEWED'`,[row.id])).n),1);
 // A later report is a new issue; explicit retirement disables this link only inside the app.
 const secondReport=await post(saved,{action:'reportLink',id:ids.personal,requestId:randomUUID(),consent:true},'personal');
 assert.equal(secondReport.reportAlreadyOpen,false);
 const secondOwnerView=await post(aff,{action:'list'},'owner');
 const secondOwnerReport=secondOwnerView.linkReports.find(x=>x.linkId===row.id);
 assert.ok(secondOwnerReport);
 const retireDecision={action:'retireLink',requestId:randomUUID(),linkId:row.id,expectedReportedAt:secondOwnerReport.reportedAt,decision:'RETIRE',confirmed:true};
 const retired=await post(aff,retireDecision,'owner');
 assert.ok(!retired.linkReports.some(x=>x.linkId===row.id));
 assert.equal((await one(`SELECT status FROM scc."AffiliateLink" WHERE id=$1`,[row.id])).status,'RETIRED');
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,urls.vehicle,'retired app link must fall back to original');
 await post(saved,{action:'reportLink',id:ids.vehicle,requestId:randomUUID(),consent:true},'vehicle',409);
 // Restore only the disposable integration fixture for later independent comparisons; never a live operation.
 await q(`UPDATE scc."AffiliateLink" SET status='ACTIVE' WHERE id=$1`,[row.id]);
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,central);
 assert.equal(Number((await one(`SELECT count(*) n FROM scc."AuditEvent" WHERE "entityType"='AffiliateLink' AND "entityRef"=$1 AND action='A11_LINK_REPORT_REVIEWED'`,[row.id])).n),2);
 assert.equal((await click('personal','unknown')).reorder.effectiveUrl,urls.unknown);
 assert.equal((await click('personal','other')).reorder.effectiveUrl,urls.other);
 assert.ok(!(await list()).tasks.some(t=>t.taskKey===task.taskKey));
 await assert.rejects(q(`INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt") SELECT gen_random_uuid(),"accountId","marketplaceId","offerId",$2,gen_random_uuid()::text,'DRAFT',"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt",now() FROM scc."AffiliateLink" WHERE id=$1`,[row.id,replacement]),e=>e.code==='23505');
 // Synthetic reviewed comparison group, separate exact listing and product; no real provider effect.
 const group=randomUUID(),altOffer=randomUUID(),altProduct=randomUUID(),altEvidence=randomUUID(),altLinkEvidence=randomUUID(),altLink=randomUUID();
 const altItem='987654399',altUrl='https://shopee.co.th/product/'+seller+'/'+altItem,altShort='https://s.shopee.co.th/fixture_comparison';
 await q(`INSERT INTO scc."Product"(id,title,"updatedAt") VALUES($1,'Synthetic alternative supply',now())`,[altProduct]);
 await q(`INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
 SELECT $1,"marketplaceId","sellerId",$2,$3,$4,'THB',$5,'AVAILABLE',now(),now() FROM scc."Offer" WHERE id=$6`,[altOffer,altProduct,altItem,variant,altUrl,row.offerId]);
 await q(`INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES($1,'Synthetic alternative reviewed listing',$2,now(),'VERIFIED',now()),($3,'Synthetic alternate link',$4,now(),'VERIFIED',now())`,[altEvidence,altUrl,altLinkEvidence,altShort]);
 await q(`INSERT INTO scc."CatalogReview"(id,"offerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
 SELECT gen_random_uuid(),o.id,$2,$3,'APPROVED',scc.a10_offer_digest(o."productId",0,o."sellerId",o."externalItemId",o."externalVariantKey",o.url,o."observedAt"),'Synthetic exact offer review',now(),now() FROM scc."Offer" o WHERE o.id=$1`,[altOffer,altEvidence,op]);
 await q(`INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt") VALUES($1,$2,$3,$4,$5,gen_random_uuid()::text,'ACTIVE','fixture-channel','fixture-v1',$6,now()+interval '1 day',now())`,[altLink,aid,mid,altOffer,altShort,altLinkEvidence]);
 // Owner operations through the existing HTTP boundary, not a direct group/member write.
 const createGroup={action:'comparisonGroupCreate',requestId:group,name:'Synthetic household supplies',basis:'Same fixture size and material',variantId:null};
 await post(aff,createGroup,'personal',403);
 let workbench=await post(aff,createGroup);
 assert.equal(workbench.comparisonGroups.find(g=>g.id===group).active,true);
 assert.equal((await post(aff,createGroup)).comparisonGroups.filter(g=>g.id===group).length,1);
 await post(aff,{...createGroup,basis:'Changed replay'},'owner',409);
 assert.deepEqual(workbench.demandOpportunities,[],'below cohort threshold');
 const originalEvidence=workbench.comparisonEvidence.find(e=>e.offerId===row.offerId).evidenceId;
 for(const [offer,brand,evidence] of [[row.offerId,'Fixture A',originalEvidence],[altOffer,'Fixture B',altEvidence]]){
  const member=randomUUID();
  const draft={action:'comparisonMemberDraft',requestId:member,groupId:group,offerId:offer,evidenceId:evidence,brand,specification:'Synthetic size and material'};
  await post(aff,{...draft,evidenceId:eid},'owner',409);
  workbench=await post(aff,draft);
  const m=workbench.comparisonMembers.find(m=>m.id===member);assert.equal(m.active,false);
  const review={action:'comparisonMemberReview',requestId:randomUUID(),memberId:member,expectedDigest:m.digest,confirmed:true};
  await post(aff,review,'personal',403);
  await post(aff,{...review,expectedDigest:'0'.repeat(64)},'owner',409);
  workbench=await post(aff,review);
  assert.equal(workbench.comparisonMembers.find(m=>m.id===member).active,true);
 }
 // Aggregate demand: only a cohort of five distinct synthetic member accounts is disclosed.
 for(let i=0;i<3;i++){
  const name='cohort'+i,subject=randomUUID(),sessionId=randomUUID(),bookmark=randomUUID(),original='https://s.shopee.co.th/fixture_cohort_'+i;
  actors[name]={subject,sessionId};
  await q('INSERT INTO auth.users(id) VALUES($1)',[subject]);
  await q('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sessionId,subject]);
  assert.equal((await db.establishIdentity(subject,sessionId)).status,'active');
  await post(saved,{action:'save',requestId:bookmark,url:original,scope:'UNCLASSIFIED'},name);
  assert.equal((await one(`SELECT scc.a11_bind_saved_identity($1,$2,$3,1,$4,$5,$6,$7,'fixture-v1',$8,now()+interval '1 day') ok`,[subject,sessionId,bookmark,hash(original),seller,item,variant,hash('synthetic cohort '+i)])).ok,true);
  const current=await list();
  if(i<2)assert.deepEqual(current.demandOpportunities,[]);
  else{
   assert.equal(current.demandOpportunities.length,1);
   const d=current.demandOpportunities[0];assert.equal(d.savedBand,'5–9');assert.equal(d.reorderBand,null);assert.equal(d.comparisonStatus,'CENTRAL_AVAILABLE');
   assert.ok(!JSON.stringify(current.demandOpportunities).includes('fixture_cohort_'));
   assert.ok(!JSON.stringify(current.demandOpportunities).includes(subject));
  }
 }
 const altMember=workbench.comparisonMembers.find(m=>m.offerId===altOffer);
 const edit={action:'comparisonMemberEdit',requestId:randomUUID(),memberId:altMember.id,expectedDigest:altMember.digest,groupId:group,offerId:altOffer,evidenceId:altEvidence,brand:'Fixture B',specification:'Synthetic size and material'};
 workbench=await post(aff,edit);const edited=workbench.comparisonMembers.find(m=>m.id===altMember.id);assert.equal(edited.active,false);
 workbench=await post(aff,{action:'comparisonMemberReview',requestId:randomUUID(),memberId:edited.id,expectedDigest:edited.digest,confirmed:true});
 assert.equal(workbench.comparisonMembers.find(m=>m.id===edited.id).active,true);
 console.log('Commerce owner comparison draft/review/edit, replay, foreign denial and low-cohort suppression PASS');
 const comparison=await post(saved,{action:'compare',id:ids.vehicle},'vehicle');
 assert.equal(comparison.items.find(i=>i.id===ids.vehicle).compareAvailable,true);
 assert.equal(comparison.comparison.alternatives.length,1);assert.equal(comparison.comparison.alternatives[0].offerId,altOffer);
 assert.ok(!JSON.stringify(comparison.comparison).includes(altShort));
 assert.equal((await post(saved,{action:'compare',id:ids.unknown},'personal')).comparison,null);
 await post(saved,{action:'compare',id:ids.vehicle},'personal',403);
 const select={action:'compareOpen',id:ids.vehicle,offerId:altOffer};
 assert.equal((await post(saved,select,'vehicle')).comparison.destination,altShort);
 await post(saved,{...select,offerId:row.offerId},'vehicle',409);
 await q(`UPDATE scc."CommerceComparableOffer" SET specification='Changed without review' WHERE "offerId"=$1`,[altOffer]);
 await post(saved,select,'vehicle',409);
 await q(`UPDATE scc."CommerceComparableOffer" SET specification='Synthetic size and material' WHERE "offerId"=$1`,[altOffer]);
 assert.equal((await post(saved,select,'vehicle')).comparison.destination,altShort);
 // Missing or stale evidence, inactive review and same-brand rows must never become an alternative.
 await q(`UPDATE scc."CommerceComparableOffer" SET active=false WHERE "offerId"=$1`,[altOffer]);
 await post(saved,select,'vehicle',409);
 await q(`UPDATE scc."CommerceComparableOffer" SET active=true WHERE "offerId"=$1`,[altOffer]);
 await q(`UPDATE scc."CommerceComparableOffer" SET brand='Fixture A' WHERE "offerId"=$1`,[altOffer]);
 await q(`UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(id) WHERE "offerId"=$1`,[altOffer]);
 await post(saved,select,'vehicle',409);
 await q(`UPDATE scc."CommerceComparableOffer" SET brand='Fixture B' WHERE "offerId"=$1`,[altOffer]);
 await q(`UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(id) WHERE "offerId"=$1`,[altOffer]);
 await q(`UPDATE scc."EvidenceSource" SET "reviewStatus"='UNVERIFIED' WHERE id=$1`,[altEvidence]);
 await post(saved,select,'vehicle',409);
 await q(`UPDATE scc."EvidenceSource" SET "reviewStatus"='VERIFIED' WHERE id=$1`,[altEvidence]);
 assert.equal((await post(saved,select,'vehicle')).comparison.destination,altShort);
 await q(`UPDATE scc."AffiliateLink" SET status='RETIRED' WHERE id=$1`,[altLink]);
 await post(saved,select,'vehicle',409);
 assert.equal((await post(saved,{action:'compare',id:ids.vehicle},'vehicle')).comparison,null);
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,central);
 console.log('Commerce actual HTTP/PostgreSQL reviewed comparison, explicit selection, changed evidence/retirement and privacy PASS (synthetic only)');
 // Fixture atomic rotation, same saved items, fresh click destination.
 const client=await admin.connect();
 try{await client.query('BEGIN');
 const newEvidence=randomUUID();
 await client.query(`INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES($1,'Synthetic link rotation',$2,now(),'VERIFIED',now())`,[newEvidence,replacement]);
 await client.query(`UPDATE scc."AffiliateLink" SET status='RETIRED' WHERE id=$1`,[row.id]);
 await client.query(`INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt") VALUES(gen_random_uuid(),$1,$2,$3,$4,gen_random_uuid()::text,'ACTIVE','fixture-channel','fixture-v1',$5,now()+interval '1 day',now())`,[aid,mid,row.offerId,replacement,newEvidence]);
 await client.query('COMMIT');}catch(e){await client.query('ROLLBACK');throw e;}finally{client.release();}
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,replacement);
 assert.equal((await click('personal','personal')).reorder.effectiveUrl,replacement);
 await q(`UPDATE scc."AffiliateAccount" SET "channelAuthorizationStatus"='UNVERIFIED' WHERE id=$1`,[aid]);
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,urls.vehicle);
 assert.equal((await click('personal','personal')).reorder.effectiveUrl,urls.personal);
 assert.deepEqual((await list()).tasks,[]);
 const exportResult=await post(saved,{action:'export'},'vehicle');
 assert.equal(exportResult.items.find(i=>i.id===ids.vehicle).originalUrl,urls.vehicle);
 assert.ok(!JSON.stringify(exportResult).includes('matchProofDigest'));
 assert.equal(Number((await one('SELECT count(*) n FROM scc."CommissionEvent"')).n),0);
 // Optional private purchase history, no shared price or expense.
 // Member-entered purchase amounts remain private to the member's own saved item, never the Owner queue.
 const privatePurchase={action:'confirmPurchase',id:ids.vehicle,requestId:randomUUID(),privatePurchasePriceThb:'250.50'};
 await post(saved,{...privatePurchase,privatePurchasePriceThb:'-1'},'vehicle',400);
 await post(saved,privatePurchase,'personal',403);
 let priced=await post(saved,privatePurchase,'vehicle');
 assert.equal(priced.items.find(i=>i.id===ids.vehicle).privatePurchaseHistory[0].amountThb,'250.50');
 await post(saved,privatePurchase,'vehicle');
 await post(saved,{...privatePurchase,privatePurchasePriceThb:'251.00'},'vehicle',409);
 const exportedPurchase=await post(saved,{action:'export'},'vehicle');
 assert.equal(exportedPurchase.items.find(i=>i.id===ids.vehicle).privatePurchaseHistory.length,1);
 assert.ok(!(await post(saved,{action:'list'},'personal')).items.some(i=>i.privatePurchaseHistory?.length));
 assert.ok(!JSON.stringify(await list()).includes('privatePurchaseHistory'));
 const catRoot={action:'centralCategoryCreate',requestId:randomUUID(),name:'General fixture category',parentId:null};
 await post(aff,catRoot,'personal',403);
 let categories=await post(aff,catRoot);assert.equal(categories.centralCategories.find(c=>c.id===catRoot.requestId).parentId,null);
 await post(aff,catRoot);
 await post(aff,{...catRoot,requestId:randomUUID()},'owner',409);
 const catChild={...catRoot,requestId:randomUUID(),name:'Fixture child',parentId:catRoot.requestId};
 await post(aff,catChild);
 await post(aff,{...catChild,requestId:randomUUID(),parentId:catChild.requestId},'owner',409);
 const categoryGroup={action:'comparisonGroupCreate',requestId:randomUUID(),name:'Private-price independent fixture group',basis:'Same verified public specification',variantId:null};
 await post(aff,categoryGroup);
 const grouping={action:'centralGroupCategory',requestId:randomUUID(),groupId:categoryGroup.requestId,categoryId:catChild.requestId,expectedCategoryId:null};
 categories=await post(aff,grouping);assert.equal(categories.comparisonGroups.find(g=>g.id===categoryGroup.requestId).centralCategoryId,catChild.requestId);
 await post(aff,grouping);
 await post(aff,{...grouping,requestId:randomUUID()},'owner',409);
 assert.ok(!(await post(saved,{action:'list'},'vehicle')).centralCategories);
 // First-item explicit public submission, no private matching or handoff. Distinct listing, not member count.
 const endpoint='https://fcm.googleapis.com/fcm/send/fixture-pa02';
 await post(aff,{action:'pushRegister',endpoint},'personal',403);
 await post(aff,{action:'pushRegister',endpoint:'https://example.invalid/x'},'owner',400);
 const registered=await post(aff,{action:'pushRegister',endpoint});assert.equal(registered.registered,true);assert.ok(!JSON.stringify(registered).includes(endpoint));
 await post(saved,{action:'pushClaim',submissionId:randomUUID()},'vehicle',400);
 const suggestion={action:'submitPublicListing',requestId:randomUUID(),sellerId:'654321001',itemId:'654321002',consentVersion:'PA02_PUBLIC_LISTING_V1',confirmed:true};
 await post(saved,{...suggestion,confirmed:false},'vehicle',400);
 await post(saved,{...suggestion,url:urls.vehicle},'vehicle',400);
 assert.equal((await list()).submittedMissingCount,0);
 const submit=await post(saved,suggestion,'vehicle');
 assert.equal(submit.publicSubmissions.length,1);
 assert.ok(!JSON.stringify(submit).includes('pushTasks')&&!JSON.stringify(submit).includes(endpoint));
 for(let i=0;i<40&&pushCalls.length===0;i++)await new Promise(r=>setTimeout(r,25));
 assert.deepEqual(pushCalls,[endpoint]);
 assert.equal((await post(saved,suggestion,'vehicle')).publicSubmissions.length,1);
 await post(saved,{...suggestion,requestId:randomUUID()},'vehicle',409);
 await post(saved,suggestion,'personal',409);
 await post(saved,{action:'withdrawPublicListing',id:suggestion.requestId},'personal',403);
 assert.deepEqual((await post(saved,{action:'list'},'personal')).publicSubmissions,[]);
 let firstItem=await list();assert.equal(firstItem.queueEnabled,false);assert.equal(firstItem.missingCount,0);assert.equal(firstItem.submittedMissingCount,1);
 assert.deepEqual(firstItem.submittedTasks,[{sellerId:'654321001',itemId:'654321002',listingUrl:'https://shopee.co.th/product/654321001/654321002',status:'MISSING'}]);
 const otherSuggestion={...suggestion,requestId:randomUUID()};
 await post(saved,otherSuggestion,'personal');assert.equal((await list()).submittedMissingCount,1);
 assert.deepEqual(pushCalls,[endpoint]);
 // Committed public consent with no post-commit claim (simulated interrupted HTTP process).
 const recovery={...suggestion,requestId:randomUUID(),itemId:'654321004'};
 assert.equal((await db.savedProducts(actors.vehicle.subject,actors.vehicle.sessionId,recovery)).status,'ready');
 const beforeRecovery=await one('SELECT count(*) n FROM scc."CommerceOwnerPushNotice" WHERE "itemId"=$1',[recovery.itemId]);
 assert.equal(Number(beforeRecovery.n),0);
 await post(aff,{action:'pushRetry'},'personal',403);
 const retryReceipt=await post(aff,{action:'pushRetry'});assert.ok(!JSON.stringify(retryReceipt).includes(endpoint));
 assert.deepEqual(pushCalls,[endpoint,endpoint]);
 await post(aff,{action:'pushRetry'});assert.deepEqual(pushCalls,[endpoint,endpoint]);
 await post(saved,{action:'withdrawPublicListing',id:recovery.requestId},'vehicle');
 const pushAcl=await one("SELECT has_table_privilege('scc_app_login','scc.\"CommerceOwnerPushSubscription\"','SELECT,INSERT,UPDATE,DELETE') direct, has_function_privilege('scc_app_login','scc.a11_pa02_owner_push(uuid,uuid,jsonb)','EXECUTE') helper");
 assert.equal(pushAcl.direct,false);assert.equal(pushAcl.helper,false);
 await post(aff,{action:'pushRevoke',endpoint},'personal',403);
 assert.equal((await post(aff,{action:'pushRevoke',endpoint})).registered,false);
 assert.equal(Number((await one('SELECT count(*) n FROM scc."CommerceOwnerPushSubscription"')).n),0);
 await post(saved,{action:'withdrawPublicListing',id:suggestion.requestId},'vehicle');assert.equal((await list()).submittedMissingCount,1);
 await post(saved,suggestion,'vehicle',409);
 const expired={...suggestion,requestId:randomUUID(),itemId:'654321003'};
 await post(saved,expired,'vehicle');
 await q('UPDATE scc."CommerceListingSubmission" SET "createdAt"=now()-interval \'2 days\',"expiresAt"=now()-interval \'1 day\' WHERE id=$1',[expired.requestId]);
 assert.equal((await list()).submittedMissingCount,1);
 assert.equal(Number((await one('SELECT count(*) n FROM scc."CommerceListingSubmission" WHERE id=$1',[expired.requestId])).n),0);
 const acl=await one('SELECT has_table_privilege(\'scc_app_login\',\'scc."CommerceListingSubmission"\',\'SELECT,INSERT,UPDATE,DELETE\') direct');assert.equal(acl.direct,false);
 // Independent public manual queue with gates still closed to member-derived matching.
 const draftRef='pa02-ci-public';let manual=await post(aff,{action:'draftAccount',requestId:randomUUID(),externalAccountRef:draftRef});
 const draftId=manual.accounts.find(a=>a.externalAccountRef===draftRef).id;
 const intake={action:'publicListing',requestId:randomUUID(),accountId:draftId,sellerId:'654321001',itemId:'654321002',variantId:'SINGLE_VERIFIED',publicTitle:'Synthetic public general item',sellerName:'Synthetic public shop',providerUrl:'',confirmed:true};
 await post(aff,intake,'personal',403);await post(aff,{...intake,confirmed:false},'owner',400);
 manual=await post(aff,intake);assert.equal(manual.publicMissingCount,1);assert.equal(manual.publicTasks[0].status,'MISSING');const manualOffer=manual.publicTasks[0].offerId;
 manual=await post(aff,intake);assert.equal(manual.publicMissingCount,1);assert.equal(manual.publicTasks[0].offerId,manualOffer);
 const manualLink={...intake,requestId:randomUUID(),providerUrl:'https://s.shopee.co.th/fixture_pa02_public'};
 manual=await post(aff,manualLink);assert.equal(manual.publicMissingCount,0);assert.equal(manual.publicTasks[0].status,'UNDER_REVIEW');assert.equal(manual.submittedMissingCount,0);assert.equal(manual.submittedTasks[0].status,'UNDER_REVIEW');assert.equal(manual.links.find(l=>l.offerId===manualOffer).status,'DRAFT');assert.equal(manual.activationEnabled,false);
 await post(aff,{...manualLink,requestId:randomUUID(),providerUrl:'https://s.shopee.co.th/fixture_pa02_conflict'},'owner',409);
 await post(saved,{action:'withdrawPublicListing',id:otherSuggestion.requestId},'personal');assert.deepEqual((await list()).submittedTasks,[]);assert.equal((await list()).publicTasks[0].status,'UNDER_REVIEW');
 // C01: plain public listings are deduplicated without a PA02 grant or member metadata.
 const c01Url='https://shopee.co.th/product/654321011/654321012';
 const c01Bookmark={action:'save',requestId:randomUUID(),url:c01Url,scope:'UNCLASSIFIED'};
 await post(saved,c01Bookmark,'vehicle');
 await post(saved,{...c01Bookmark,requestId:randomUUID()},'personal');
 const queued=(await list()).c01MissingTasks.filter(task=>task.listingUrl===c01Url);
 assert.deepEqual(queued,[{sellerId:'654321011',itemId:'654321012',listingUrl:c01Url,status:'MISSING'}]);
 assert.equal((await list()).submittedMissingCount,0,'C01 must not add PA02 consent records');
 const c01Link={...manualLink,requestId:randomUUID(),sellerId:'654321011',itemId:'654321012',providerUrl:'https://s.shopee.co.th/fixture_c01_public'};
 const mapped=await post(aff,c01Link);
 const c01PersistedId=mapped.links.find(link=>link.shortUrl===c01Link.providerUrl).id;
 const storedC01=await q(`SELECT "affiliateLinkId" FROM scc."SavedProduct" WHERE "originalUrl"=$1`,[c01Url]);
 assert.deepEqual(storedC01.rows.map(x=>x.affiliateLinkId),[c01PersistedId,c01PersistedId]);

 assert.ok(mapped.c01MissingTasks.every(task=>task.listingUrl!==c01Url));
 assert.equal(mapped.activationEnabled,false);
 // Automatic public intake after save, with one account-level permission and no per-item submission.
 const autoGrant={action:'autoIntakeGrant',requestId:randomUUID(),policyVersion:'PA02_AUTO_INTAKE_V1',confirmed:true,includeExisting:false};
 const oldBookmark={action:'save',requestId:randomUUID(),url:'https://shopee.co.th/product/765432101/765432102?private=fixture',scope:'UNCLASSIFIED'};
 const newBookmark={...oldBookmark,requestId:randomUUID(),url:'https://shopee.co.th/product/765432101/765432103?private=fixture'};
 assert.equal((await post(saved,oldBookmark,'vehicle')).autoIntakeEnabled,false);
 assert.equal((await list()).submittedMissingCount,0);
 await post(saved,{...autoGrant,confirmed:false},'vehicle',400);
 assert.equal((await post(saved,autoGrant,'vehicle')).autoIntakeEnabled,true);
 assert.equal((await list()).submittedMissingCount,0,'old private bookmarks cannot be silently backfilled');
 await new Promise(r=>setTimeout(r,10));
 const autoSaved=await post(saved,newBookmark,'vehicle');
 assert.equal(autoSaved.autoIntakeEnabled,true);assert.equal(autoSaved.autoIntakeDeferred,false);assert.equal(autoSaved.autoPublicSubmissions.length,1);assert.deepEqual(autoSaved.publicSubmissions,[]);
 let autoQueue=await list();assert.equal(autoQueue.submittedMissingCount,1);
 assert.deepEqual(autoQueue.submittedTasks,[{sellerId:'765432101',itemId:'765432103',listingUrl:'https://shopee.co.th/product/765432101/765432103',status:'MISSING'}]);
 assert.ok(autoQueue.c01UnlinkedRows.some(row=>row.originalUrl===oldBookmark.url),'Owner queue must expose the saved URL for product review');
 assert.ok(autoQueue.c01UnlinkedRows.some(row=>row.originalUrl===newBookmark.url),'Owner queue must expose newly saved URLs without per-item consent');
 assert.ok(autoQueue.c01UnlinkedRows.every(row=>!('userId' in row)&&!('memberId' in row)),'Owner queue must not expose member identity');
 await post(saved,newBookmark,'vehicle');assert.equal((await list()).submittedMissingCount,1);
 await post(saved,{...newBookmark,requestId:randomUUID()},'personal');assert.equal((await list()).submittedMissingCount,1,'unconsenting member not admitted');
 await post(saved,{...autoGrant,requestId:randomUUID(),includeExisting:true},'personal');assert.equal((await list()).submittedMissingCount,1,'same listing deduped across accounts');
 const historyGrant={...autoGrant,requestId:randomUUID(),includeExisting:true};
 await post(saved,historyGrant,'vehicle');assert.equal((await list()).submittedMissingCount,2);
 await post(saved,historyGrant,'vehicle');assert.equal((await list()).submittedMissingCount,2);
 const autoRevoke={action:'autoIntakeRevoke',policyVersion:'PA02_AUTO_INTAKE_V1'};
 const afterRevoke=await post(saved,autoRevoke,'vehicle');assert.equal(afterRevoke.autoIntakeEnabled,false);assert.ok(afterRevoke.items.some(i=>i.url===newBookmark.url));assert.equal((await list()).submittedMissingCount,1);
 await post(saved,autoGrant,'vehicle',409);await post(saved,historyGrant,'vehicle',409);
 await post(saved,autoRevoke,'personal');assert.equal((await list()).submittedMissingCount,0);
 // Real HTTP/native automatic notice qualification with synthetic transport ONLY.
 // Owner registration is necessary; neither a save nor the transport establishes actual device receipt.
 const autoEndpoint='https://fcm.googleapis.com/fcm/send/fixture-pa02-auto';
 const autoSeller='765432199';
 const makeAutoSave=item=>({action:'save',requestId:randomUUID(),url:'https://shopee.co.th/product/'+autoSeller+'/'+item+'?private=fixture',scope:'UNCLASSIFIED'});
 const newGrant=()=>({...autoGrant,requestId:randomUUID(),includeExisting:false});
 const autoNotice=async item=>one('SELECT status,attempts,"claimId","acceptedAt" FROM scc."CommerceOwnerPushNotice" WHERE "sellerId"=$1 AND "itemId"=$2',[autoSeller,item]);
 const waitNotice=async(item,status)=>{for(let i=0;i<100;i++){const n=await autoNotice(item);if(n?.status===status&&n.claimId===null)return n;await new Promise(r=>setTimeout(r,20));}assert.fail('notice did not settle: '+item+' '+status);};
 await post(aff,{action:'pushRegister',endpoint:autoEndpoint},'vehicle',403);
 assert.equal((await post(aff,{action:'pushRegister',endpoint:autoEndpoint})).registered,true);
 await post(saved,newGrant(),'vehicle');
 await post(saved,newGrant(),'personal');
 const autoSentBase=pushCalls.length;
 const firstAuto=makeAutoSave('765432201');
 const firstAutoResponse=await post(saved,firstAuto,'vehicle');
 assert.equal(firstAutoResponse.status,'ready');
 assert.ok(!JSON.stringify(firstAutoResponse).includes(autoEndpoint)&&!JSON.stringify(firstAutoResponse).includes('pushTasks'));
 assert.equal((await waitNotice('765432201','ACCEPTED')).attempts,1);
 assert.deepEqual(pushCalls.slice(autoSentBase),[autoEndpoint]);
 await post(saved,firstAuto,'vehicle');
 await post(saved,{...firstAuto,requestId:randomUUID()},'personal');
 await post(aff,{action:'pushRetry'});
 assert.equal((await list()).submittedMissingCount,1);
 assert.deepEqual(pushCalls.slice(autoSentBase),[autoEndpoint],'same listing must not alert twice across account or replay');
 // Interrupted post-save claim: member's original persists and Owner retry reconstructs notice.
 const interrupted=makeAutoSave('765432202');
 assert.equal((await db.savedProducts(actors.vehicle.subject,actors.vehicle.sessionId,interrupted)).status,'ready');
 assert.equal(await autoNotice('765432202'),undefined);
 await post(aff,{action:'pushRetry'},'personal',403);
 await post(aff,{action:'pushRetry'});
 assert.equal((await waitNotice('765432202','ACCEPTED')).attempts,1);
 assert.deepEqual(pushCalls.slice(autoSentBase),[autoEndpoint,autoEndpoint]);
 // Transport retry is durable; no new member operation required.
 pushOutcome='retry';
 const retryAuto=makeAutoSave('765432203');
 assert.equal((await post(saved,retryAuto,'vehicle')).status,'ready');
 assert.equal((await waitNotice('765432203','PENDING')).attempts,1);
 pushOutcome='accepted';
 await q('UPDATE scc."CommerceOwnerPushNotice" SET "nextAttemptAt"=now()-interval \'1 second\' WHERE "sellerId"=$1 AND "itemId"=$2',[autoSeller,'765432203']);
 await post(aff,{action:'pushRetry'});
 assert.equal((await waitNotice('765432203','ACCEPTED')).attempts,2);
 assert.deepEqual(pushCalls.slice(autoSentBase),[autoEndpoint,autoEndpoint,autoEndpoint,autoEndpoint]);
 // A committed but not yet claimed listing with revoked permission cannot be sent.
 const revoked=makeAutoSave('765432204');
 assert.equal((await db.savedProducts(actors.vehicle.subject,actors.vehicle.sessionId,revoked)).status,'ready');
 assert.equal(await autoNotice('765432204'),undefined);
 const retainedAfterRevoke=await post(saved,autoRevoke,'vehicle');
 assert.ok(retainedAfterRevoke.items.some(i=>i.url===revoked.url));
 await post(aff,{action:'pushRetry'});
 assert.equal(await autoNotice('765432204'),undefined);
 assert.equal(pushCalls.length,autoSentBase+4);
 const finalAutoQueue=await list();
 assert.equal(finalAutoQueue.submittedMissingCount,1,'only the other active authorization remains');
 assert.equal(finalAutoQueue.activationEnabled,false);
 assert.ok(finalAutoQueue.c01UnlinkedRows.some(row=>row.originalUrl===revoked.url),'Owner retains access to saved URLs for conversion review');
 assert.ok(finalAutoQueue.c01UnlinkedRows.every(row=>!('userId' in row)&&!('memberId' in row)),'Owner queue keeps member identity private');
 await post(saved,autoRevoke,'personal');
 assert.equal((await list()).submittedMissingCount,0);
 assert.equal((await post(aff,{action:'pushRevoke',endpoint:autoEndpoint})).registered,false);
 console.log('PA02 automatic save-to-owner notice: registered owner, generic synthetic transport, dedup, interrupted claim, retry and revoked intake PASS (disposable HTTP/PostgreSQL; not actual device receipt)');
 console.log('PA02 account-consented automatic save intake, historical scope, dedup, privacy and revoke replay PASS (synthetic only)');
 console.log('PA02 explicit first-item public submission, no private transfer, revocation, dedup, expiry and draft-only owner workflow PASS (synthetic only)');
 console.log('A11 M18 actual HTTP + PostgreSQL two-event flow, role isolation, rollback, retry, draft gating, fresh resolution and revocation PASS (synthetic only)');
 // UX04: owner changes the private bookmark, never the shared affiliate offer.
 await q(`UPDATE scc."AffiliateAccount" SET "channelAuthorizationStatus"='VERIFIED' WHERE id=$1`,[aid]);
 assert.equal((await click('vehicle','vehicle')).reorder.effectiveUrl,replacement);
 assert.equal((await click('personal','personal')).reorder.effectiveUrl,replacement);
 const beforeLink=(await post(saved,{action:'list'},'vehicle')).items.find(i=>i.id===ids.vehicle);
 const nextOriginal='https://s.lazada.co.th/fixture_new_shop';
 const correction={action:'edit',id:beforeLink.id,expectedRevision:beforeLink.revision,title:beforeLink.title??'',category:beforeLink.category??'',scope:beforeLink.scope,url:nextOriginal};
 await post(saved,correction,'personal',403);
 const corrected=await post(saved,correction,'vehicle');
 const currentLink=corrected.items.find(i=>i.id===beforeLink.id);
 assert.equal(currentLink.url,nextOriginal);assert.equal(currentLink.revision,beforeLink.revision+1);
 assert.equal(currentLink.purchaseCount,beforeLink.purchaseCount);assert.equal(currentLink.clickCount,beforeLink.clickCount);
 assert.equal(currentLink.affiliateAvailable,false);assert.equal(currentLink.compareAvailable,false);
 const repeated=await post(saved,correction,'vehicle');
 assert.equal(repeated.items.find(i=>i.id===beforeLink.id).revision,currentLink.revision);
 await post(saved,{...correction,url:'https://s.lazada.co.th/fixture_stale'},'vehicle',409);
 assert.equal(await bind('vehicle','vehicle',variant,beforeLink.revision,urls.vehicle),false,'old proof revision rejected');
 assert.equal(await bind('vehicle','vehicle',variant,currentLink.revision,urls.vehicle),false,'old URL digest rejected');
 const resolved=await click('vehicle','vehicle');
 assert.equal(resolved.reorder.originalUrl,nextOriginal);assert.equal(resolved.reorder.effectiveUrl,nextOriginal);assert.equal(resolved.reorder.source,'ORIGINAL');
 assert.equal((await click('personal','personal')).reorder.effectiveUrl,replacement,'shared affiliate unaffected for other account');
 assert.equal(Number((await one(`SELECT count(*) n FROM scc."AffiliateLink" WHERE "shortUrl"=$1 AND status='ACTIVE'`,[replacement])).n),1);
 console.log('UX04 actual HTTP + PostgreSQL replacement, original fallback, stale-proof and shared-affiliate preservation PASS (synthetic only)');
 // C01: qualify the manually saved mapping in disposable CI, never through the app.
 const c01Fixture=await one(`SELECT l.id FROM scc."AffiliateLink" l
   WHERE l."accountId"=$1 AND l."shortUrl"=$2 AND l.status='DRAFT'`,[draftId,c01Link.providerUrl]);
 const originalC01=await post(saved,{action:'click',id:c01Bookmark.requestId,requestId:randomUUID()},'vehicle');
 assert.equal(originalC01.reorder.effectiveUrl,c01Url,'a draft cannot become an affiliate destination');
 const c01Evidence=randomUUID();
 await q(`INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt")
   VALUES($1,'Synthetic C01 link verification',$2,now(),'VERIFIED',now())`,[c01Evidence,c01Link.providerUrl]);
 await q(`UPDATE scc."AffiliateLink"
   SET "accountId"=$2,status='ACTIVE',"channelRef"='fixture-channel',"linkPolicyVersion"='fixture-v1',
       "linkEvidenceId"=$3,"linkExpiresAt"=now()+interval '1 day'
   WHERE id=$1`,[c01Fixture.id,aid,c01Evidence]);
 const assertC01Reorder=async(who,id)=>{
  const r=await post(saved,{action:'click',id,requestId:randomUUID()},who);
  assert.deepEqual([r.reorder.originalUrl,r.reorder.effectiveUrl,r.reorder.source],
   [c01Url,c01Link.providerUrl,'AFFILIATE']);
 };
 await assertC01Reorder('vehicle',c01Bookmark.requestId);
 const c01Later={...c01Bookmark,requestId:randomUUID(),url:c01Url+'/'};
 await post(saved,c01Later,'owner');
 assert.equal((await one(`SELECT "affiliateLinkId" FROM scc."SavedProduct" WHERE id=$1`,[c01Later.requestId])).affiliateLinkId,c01Fixture.id);
 const later=await post(saved,{action:'click',id:c01Later.requestId,requestId:randomUUID()},'owner');
 assert.deepEqual([later.reorder.originalUrl,later.reorder.effectiveUrl,later.reorder.source],
  [c01Later.url,c01Link.providerUrl,'AFFILIATE']);
 assert.ok((await list()).c01MissingTasks.every(task=>task.listingUrl!==c01Url));
 await q(`UPDATE scc."AffiliateLink" SET status='RETIRED' WHERE id=$1`,[c01Fixture.id]);
 const c01Retired=await post(saved,{action:'click',id:c01Later.requestId,requestId:randomUUID()},'owner');
 assert.equal(c01Retired.reorder.effectiveUrl,c01Later.url);
 assert.equal(c01Retired.reorder.source,'ORIGINAL');
}finally{if(api.listening)await new Promise(r=>api.close(r));await db.close();await admin.end();}
