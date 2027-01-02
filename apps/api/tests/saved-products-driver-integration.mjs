import assert from 'node:assert/strict';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
const subject='00000000-0000-4000-8000-000000000004',sessionId='10000000-0000-4000-8000-000000000004';
const other='00000000-0000-4000-8000-000000000003',otherSession='10000000-0000-4000-8000-000000000003';
const db=createDatabase({DATABASE_URL:url}),api=createApi(db,'isolated-a10',{verify:async h=>h==='Bearer own'?{kind:'verified',subject,sessionId,providers:['google']}:h==='Bearer other'?{kind:'verified',subject:other,sessionId:otherSession,providers:['google']}:{kind:'unauthorized'},config:()=>null});
try{
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 const post=(path,p,token='own')=>fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(p)});
 const saved='/api/saved-products',offers='/api/catalog/offers';
 const id='a1000000-0000-4000-8000-000000000051',p={action:'save',requestId:id,url:'https://shopee.co.th/product/321/654'};
 assert.equal((await post(saved,p,'invalid')).status,401);
 const responses=await Promise.all(Array.from({length:4},()=>post(saved,p)));for(const r of responses){assert.equal(r.status,200);assert.equal((await r.json()).items.filter(i=>i.id===id).length,1);}
 const hidden=await post(saved,{action:'export'},'other');assert.equal(hidden.status,200);assert.equal((await hidden.json()).items.some(i=>i.id===id),false);
 assert.equal((await post(saved,{action:'edit',id,expectedRevision:1,title:'foreign',category:'',scope:'VEHICLE'},'other')).status,403);
 const click={action:'click',id,requestId:'a1000000-0000-4000-8000-000000000052'};
 for(const r of await Promise.all([post(saved,click),post(saved,click)])){assert.equal(r.status,200);const row=(await r.json()).items.find(i=>i.id===id);assert.equal(row.clickCount,1);assert.equal(row.purchaseCount,0);}
 const exported=await post(saved,{action:'export'});assert.equal(exported.status,200);assert.equal((await exported.json()).items.find(i=>i.id===id).events.length,1);
 assert.equal((await post(offers,{action:'list'})).status,403);
 assert.equal((await post('/api/admin/affiliate',{action:'list'},'invalid')).status,401);
 assert.equal((await post('/api/admin/affiliate',{action:'list'})).status,403);
 const deferred=await post('/api/admin/affiliate',{action:'recordObservation',requestId:'a1100000-0000-4000-8000-000000000011',accountId:'00000000-0000-4000-8000-000000000099',reportRef:'fixture-report',orderKey:'fixture-order',lineKey:'fixture-line',eventKey:'fixture-event',orderStatus:'pending',commissionStatus:'PENDING',amount:'12.34',occurredAt:'2026-01-01T00:00:00Z',confirmed:true});
 assert.equal(deferred.status,400);assert.deepEqual(await deferred.json(),{error:'invalid_affiliate'});
 assert.equal((await post('/api/admin/affiliate',{action:'draftAccount',requestId:'a1100000-0000-4000-8000-000000000010',externalAccountRef:'denied-fixture'},'other')).status,403);
 // Keep independent fixture groups within admission capacity; no retry or changed assertions.
 await new Promise(resolve=>setTimeout(resolve,2750));
 const pull=await post(offers,{action:'pull',vehicleId:'20000000-0000-4000-8000-000000000004',category:'ENGINE_OIL'});assert.equal(pull.status,200);const result=await pull.json();assert.equal(result.releaseReady,false);assert.deepEqual(result.items,[]);
 assert.equal((await post(offers,{action:'pull',vehicleId:'20000000-0000-4000-8000-000000000099',category:'ENGINE_OIL'})).status,403);
 const categoryId='c5500000-0000-4000-8000-000000000071';
 const category={action:'categoryCreate',requestId:categoryId,name:'HTTP fixture category',iconKey:'smartphone'};
 assert.equal((await post(saved,category,'invalid')).status,401);
 for(const response of await Promise.all([post(saved,category),post(saved,category)])){assert.equal(response.status,200);const body=await response.json();assert.equal(body.categories.filter(c=>c.id===categoryId).length,1);assert.equal(body.categories.find(c=>c.id===categoryId).iconKey,'smartphone');}
 assert.equal((await post(saved,{action:'categoryEdit',id:categoryId,expectedRevision:1,name:'Foreign',iconKey:'car'},'other')).status,403);
 const neutralId='c5500000-0000-4000-8000-000000000072';
 let response=await post(saved,{action:'save',requestId:neutralId,url:'https://shopee.co.th/product/321/655',scope:'UNCLASSIFIED'});assert.equal(response.status,200);assert.equal((await response.json()).items.find(i=>i.id===neutralId).scope,'UNCLASSIFIED');
 const attach={action:'edit',id:neutralId,expectedRevision:1,title:'Neutral fixture',category:'HTTP fixture category',scope:'UNCLASSIFIED'};
 response=await post(saved,attach);assert.equal(response.status,200);assert.equal((await response.json()).items.find(i=>i.id===neutralId).categoryId,categoryId);
 response=await post(saved,{action:'categoryEdit',id:categoryId,expectedRevision:1,name:'HTTP renamed',iconKey:'headphones'});assert.equal(response.status,200);const renamedCategory=await response.json();assert.equal(renamedCategory.items.find(i=>i.id===neutralId).category,'HTTP renamed');assert.equal(renamedCategory.categories.find(c=>c.id===categoryId).iconKey,'headphones');
 response=await post(saved,{action:'categoryRemove',id:categoryId,expectedRevision:2});assert.equal(response.status,200);const detached=(await response.json()).items.find(i=>i.id===neutralId);assert.equal(detached.categoryId,null);assert.equal(detached.url,'https://shopee.co.th/product/321/655');
 response=await post(saved,{action:'save',requestId:'c5500000-0000-4000-8000-000000000073',url:p.url,scope:'UNCLASSIFIED'});assert.equal(response.status,200);assert.equal((await response.json()).items.filter(i=>i.url===p.url).length,1);
 const owned=(await (await post(saved,{action:'list'})).json()).ownedVehicles;assert.ok(owned.length>0);
 const foreign=(await (await post(saved,{action:'list'},'other')).json()).ownedVehicles;assert.ok(!foreign.some(v=>v.periodId===owned[0].periodId));
 const association={action:'vehicleAssociation',id:neutralId,expectedRevision:detached.revision,periodId:owned[0].periodId};
 assert.equal((await post(saved,association,'other')).status,403);
 assert.equal((await post(saved,{...association,periodId:'00000000-0000-4000-8000-000000000099'})).status,403);
 response=await post(saved,association);assert.equal(response.status,200);let linked=(await response.json()).items.find(i=>i.id===neutralId);assert.equal(linked.vehiclePeriodId,owned[0].periodId);
 response=await post(saved,association);assert.equal(response.status,200);assert.equal((await response.json()).items.find(i=>i.id===neutralId).revision,linked.revision);
 response=await post(saved,{...association,expectedRevision:linked.revision,periodId:null});assert.equal(response.status,200);const unlinked=(await response.json()).items.find(i=>i.id===neutralId);assert.equal(unlinked.vehiclePeriodId,null);
 response=await post(saved,{action:'remove',id:neutralId,expectedRevision:unlinked.revision});assert.equal(response.status,200);
 console.log('Commerce actual HTTP/PostgreSQL category lifecycle, neutral scope, legacy deduplication and isolation PASS');
 const removed=await post(saved,{action:'remove',id,expectedRevision:1});assert.equal(removed.status,200);assert.equal((await removed.json()).items.some(i=>i.id===id),false);
 console.log('A10 real HTTP/PostgreSQL saved product, retry, isolation, export, remove and pull boundary PASS');
}finally{await new Promise(r=>api.close(r));await db.close();}
