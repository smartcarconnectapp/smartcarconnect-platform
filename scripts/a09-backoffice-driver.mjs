import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
import {resolve} from 'node:path';
const {createDatabase}=await import(pathToFileURL(resolve('apps/api/dist/database.js')).href);
const {createApi}=await import(pathToFileURL(resolve('apps/api/dist/server.js')).href);
const db=createDatabase({DATABASE_URL:'postgresql://scc_app_login:isolated-a09-driver@127.0.0.1:5432/scc'});
const subject=n=>'00000000-0000-4000-8000-000000000'+n;
const session=n=>'10000000-0000-4000-8000-000000000'+n;
const api=createApi(db,'isolated-a09-backoffice',{verify:async h=>{
 const n=h==='Bearer fixture-owner'?'071':h==='Bearer fixture-staff'?'093':null;
 return n?{kind:'verified',subject:subject(n),sessionId:session(n),providers:['google']}:{kind:'unauthorized'};
},config:()=>null});
try{
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 const call=async(path,who,payload)=>{const r=await fetch(base+path,{method:'POST',headers:{...(who?{Authorization:'Bearer fixture-'+who}:{}),...(payload?{'Content-Type':'application/json'}:{})},...(payload?{body:JSON.stringify(payload)}:{})});return {status:r.status,body:await r.json()};};
 const team=(who,p)=>call('/api/admin/team',who,p),catalog=(who,p)=>call('/api/catalog/curated',who,p);
 const identity=await call('/api/identity/session','staff');assert.equal(identity.status,200);const accountId=identity.body.accountId;
 const owner=await team('owner',{action:'access'});assert.equal(owner.status,200);assert.equal(owner.body.role,'OWNER');
 assert.equal((await team(null,{action:'access'})).status,401);
 assert.equal((await team('staff',{action:'access'})).status,403);
 assert.equal((await catalog('staff',{action:'list'})).status,403);
 const grant={action:'grant',requestId:'94000000-0000-4000-8000-000000000001',accountId,role:'STAFF'};
 assert.equal((await team('owner',{...grant,role:'OWNER'})).status,400);
 const responses=await Promise.all(Array.from({length:4},()=>team('owner',grant)));
 for(const r of responses){assert.equal(r.status,200);assert.equal(r.body.members.length,1);}
 const assignmentId=responses[0].body.members[0].assignmentId;assert(responses.every(r=>r.body.members[0].assignmentId===assignmentId));
 assert.equal((await team('owner',{...grant,role:'ADMIN'})).status,409);
 assert.equal((await team('staff',{action:'access'})).body.role,'STAFF');
 assert.equal((await team('staff',grant)).status,403);
 assert.equal((await catalog('staff',{action:'approve'})).status,403);
 const draft={action:'create',requestId:'94000000-0000-4000-8000-000000000010',title:'Synthetic driver draft',category:'WIPER',listingUrl:'https://example.test/item',listingVariant:'Synthetic',imageUrl:'',fitmentNote:'Unverified',sourceReference:'https://example.test/evidence',rightsNote:'Synthetic only'};
 const made=await catalog('staff',draft);assert.equal(made.status,200);assert.equal(made.body.items[0].status,'DRAFT');
 const revoke={action:'revoke',requestId:'94000000-0000-4000-8000-000000000002',accountId,assignmentId};
 assert.equal((await team('owner',revoke)).status,200);
 assert.equal((await catalog('staff',{action:'list'})).status,403);
 assert.equal((await team('staff',{action:'access'})).status,403);
 assert.equal((await team('owner',{...grant,requestId:'94000000-0000-4000-8000-000000000003',role:'ADMIN'})).status,200);
 assert.equal((await team('staff',{action:'access'})).body.role,'ADMIN');
 assert.equal((await team('staff',grant)).status,403);
 assert.equal((await team('owner',{...revoke,requestId:'94000000-0000-4000-8000-000000000004'})).status,409);
 const review=await catalog('staff',{action:'reject',requestId:'94000000-0000-4000-8000-000000000011',productId:draft.requestId,expectedRevision:1,reviewReason:'Synthetic rejection'});
 assert.equal(review.status,200);assert.equal(review.body.items[0].evidenceStatus,'REJECTED');
 console.log('PASS actual HTTP/driver role boundary, concurrent exact grant replay, STAFF draft, ADMIN review, revoke and stale assignment fence (isolated provider identities)');
}finally{await new Promise(r=>api.close(r));await db.close();}
