import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createEvidenceService,createSupabaseEvidenceStore} from '../dist/temporary-evidence.js';
import {createApi} from '../dist/server.js';
const user='00000000-0000-4000-8000-000000000241',session='10000000-0000-4000-8000-000000000241',vehicle='20000000-0000-4000-8000-000000000241',recordId='30000000-0000-4000-8000-000000000241',attachmentId='40000000-0000-4000-8000-000000000241',key='a14/'+user+'/'+attachmentId+'.jpg';
// Structural JPEG header fixture, not a real image decoder/provider qualification.
const jpeg=Buffer.from([255,216,255,192,0,11,8,0,16,0,16,1,1,17,0,255,218,0,8,1,1,0,0,63,0,0,255,217]);
test('private evidence lifecycle preserves pending cleanup until provider and native proof',async()=>{
 let row=null,object=null,failDelete=true,metadataLag=false,confirmed=0,removed=0,uploads=0;
 const service=createEvidenceService(async(s,ss,v,d)=>{
  if(s!==user||ss!==session||v!==vehicle||d.recordId!==recordId)return {status:'denied'};
  if(d.action==='reserve'){if(!row)row={id:attachmentId,recordId,state:'RESERVED',recordKm:1234,reviewedKm:null,reviewedAt:null,clearedAt:null,sizeBytes:Number(d.sizeBytes),checksum:d.checksum,objectKey:key,superseded:false};}
  if(d.action==='markReady')row.state='READY';
  if(d.action==='confirm'){confirmed++;row.state='CONFIRMED_PENDING_DELETE';row.reviewedKm=1234;}
  if(d.action==='markCleared'){if(object||metadataLag)return {status:'conflict'};row.state='CONFIRMED_CLEARED';row.clearedAt='2026-12-13T00:00:00Z';}
  return {status:'ready',evidence:row?{...row}:null};
 },{put:async(k,b)=>{assert.equal(k,key);uploads++;object=b;return true;},read:async()=>object,remove:async()=>{removed++;if(failDelete)return false;object=null;return true;}});
 const run=(action,extra={},s=user)=>service(s,session,vehicle,{action,recordId,...extra},'Bearer fixture');
 assert.equal((await run('upload',{attachmentId,image:jpeg.toString('base64')},'foreign')).status,'denied');assert.equal(uploads,0);
 assert.equal((await run('markCleared',{attachmentId})).status,'invalid');
 assert.equal((await run('upload',{attachmentId,image:'bad'})).status,'invalid');
 let r=await run('upload',{attachmentId,image:jpeg.toString('base64')});assert.equal(r.evidence.state,'READY');assert.equal(r.evidence.objectKey,undefined);assert.equal(r.evidence.checksum,undefined);
 r=await run('view',{attachmentId});assert.equal(r.image,jpeg.toString('base64'));
 assert.equal((await run('confirm',{attachmentId,reviewedKm:'1235'})).status,'invalid');assert.equal(confirmed,0);
 r=await run('confirm',{attachmentId,reviewedKm:'1234'});assert.equal(r.evidence.state,'CONFIRMED_PENDING_DELETE');assert.equal(r.pending,true);assert.equal(confirmed,1);assert.ok(object);
 assert.equal((await run('view',{attachmentId})).status,'conflict');
 failDelete=false;metadataLag=true;r=await run('retryCleanup',{attachmentId});assert.equal(r.evidence.state,'CONFIRMED_PENDING_DELETE');assert.equal(r.pending,true);assert.equal(object,null);
 metadataLag=false;r=await run('list');assert.equal(r.evidence.state,'CONFIRMED_CLEARED');assert.equal(r.evidence.reviewedKm,1234);assert.equal(confirmed,1);assert.equal(removed,3);
});
test('Storage adapter sends only fixed bucket and authenticated exact-key requests',async()=>{
 const seen=[];const store=createSupabaseEvidenceStore({SCC_A14_EVIDENCE_ENABLED:'true',SCC_ENV:'dev',SCC_AUTH_URL:'https://dlgqnjsyseshrsetdvte.supabase.co',SCC_AUTH_PUBLISHABLE_KEY:'sb_publishable_fixture'},async(url,options)=>{seen.push({url,options});return options.method==='DELETE'?new Response(JSON.stringify([{name:key}])):options.method==='POST'?new Response('{}'):new Response(jpeg,{headers:{'Content-Type':'image/jpeg'}});});
 assert.equal(createSupabaseEvidenceStore({}),undefined);assert.equal(await store.put(key,jpeg,'Bearer fixture'),true);
 assert.deepEqual(await store.read(key,'Bearer fixture'),jpeg);assert.equal(await store.remove(key,'Bearer fixture'),true);assert.equal(await store.remove('../foreign','Bearer fixture'),false);
 assert.equal(seen.length,3);assert.equal(seen[0].options.headers['x-upsert'],'false');assert.equal(seen[2].options.body,JSON.stringify({prefixes:[key]}));assert.ok(seen.every(x=>x.options.headers.Authorization==='Bearer fixture'&&x.options.redirect==='error'));
});
test('evidence HTTP requires verified identity and stays no-store; disabled feature fails closed',async()=>{
 let calls=0;const api=createApi({health:async()=>({status:'ready'})},'fixture',{verify:async(h)=>h==='Bearer fixture'?{kind:'verified',subject:user,sessionId:session,providers:['google']}:{kind:'unauthorized'},config:()=>null},async()=>{calls++;return {status:'ready',evidence:null};});
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+api.address().port+'/api/evidence/odometer',body=JSON.stringify({vehicleId:vehicle,details:{action:'list',recordId}});
 try{assert.equal((await fetch(url,{method:'POST'})).status,401);assert.equal(calls,0);assert.equal((await fetch(url)).status,405);
 const r=await fetch(url,{method:'POST',headers:{Authorization:'Bearer fixture','Content-Type':'application/json'},body});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal(calls,1);
 }finally{await new Promise(r=>api.close(r));}
});
