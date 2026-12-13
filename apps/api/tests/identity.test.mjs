import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createIdentity} from '../dist/identity.js';
import {createApi} from '../dist/server.js';
const subject='ad0ec537-f5c2-4198-82dd-12ce3b476185',session='cd57380a-f2d3-4d73-a236-75acc1d8d539';
const url='https://dlgqnjsyseshrsetdvte.supabase.co';
const env={SCC_AUTH_URL:url,SCC_AUTH_PUBLISHABLE_KEY:'sb_publishable_test_only',SCC_AUTH_PROVIDERS:'google,custom:line,facebook'};
const token=(changes={})=>'eyJhbGciOiJIUzI1NiJ9.'+Buffer.from(JSON.stringify({sub:subject,session_id:session,iss:url+'/auth/v1',role:'authenticated',exp:Math.floor(Date.now()/1000)+60,...changes})).toString('base64url')+'.fixture';
const result=(body,status=200)=>new Response(JSON.stringify(body),{status});
const user={id:subject,role:'authenticated',is_anonymous:false,identities:[{provider:'google'}],user_metadata:{role:'admin',email:'do-not-return@example.test'}};
test('config requires exact project and public key; fail closed with no configuration',async()=>{
 assert.equal(createIdentity({}).config(),null);
 assert.throws(()=>createIdentity({...env,SCC_AUTH_URL:'https://example.test'}));
 assert.throws(()=>createIdentity({...env,SCC_AUTH_PUBLISHABLE_KEY:'sb_secret_fixture'}));
 assert.throws(()=>createIdentity({...env,SCC_AUTH_PROVIDERS:'email'}));
 assert.equal((await createIdentity({}).verify('Bearer '+token())).kind,'unavailable');
});
test('provider must verify the actual bearer; malformed, expired, wrong issuer and role denied',async()=>{
 let calls=0;const id=createIdentity(env,async()=>{calls++;return result(user);});
 for(const h of [undefined,'Bearer malformed','Bearer '+token({exp:1}),'Bearer '+token({iss:'https://other.test/auth/v1'}),'Bearer '+token({role:'anon'}),'Bearer '+token({session_id:null})])assert.equal((await id.verify(h)).kind,'unauthorized');
 assert.equal(calls,0);
 const denied=createIdentity(env,async()=>result({},401));
 assert.equal((await denied.verify('Bearer '+token())).kind,'unauthorized');
});
test('verified provider identity has subject and session, not mutable metadata or privileges',async()=>{
 const t=token();const id=createIdentity(env,async(u,init)=>{
  assert.equal(u,url+'/auth/v1/user');assert.equal(init.headers.Authorization,'Bearer '+t);assert.equal(init.redirect,'error');return result(user);
 });
 assert.deepEqual(await id.verify('Bearer '+t),{kind:'verified',subject,sessionId:session,providers:['google']});
 for(const altered of [{...user,id:session},{...user,is_anonymous:true},{...user,identities:[{provider:'email'}]}])assert.equal((await createIdentity(env,async()=>result(altered)).verify('Bearer '+t)).kind,'unauthorized');
 assert.equal((await createIdentity(env,async()=>{throw new Error('fixture outage')}).verify('Bearer '+t)).kind,'unavailable');
});
test('HTTP requires provider verification AND current database admission',async()=>{
 let admitted='active';let called=0;
 const db={health:async()=>({status:'ready'}),establishIdentity:async(s,ss)=>{
  assert.equal(s,subject);assert.equal(ss,session);called++;
  return admitted==='active'?{status:'active',accountId:'account-fixture',locale:'th-TH',timezone:'Asia/Bangkok'}:{status:admitted};
 },requestAccountControl:async(s,ss,k)=>{assert.equal(s,subject);assert.equal(ss,session);assert.equal(k,'delete');return {status:'queued',requestId:'request-fixture'};}};
 const api=createApi(db,'fixture',createIdentity(env,async()=>result(user)));
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 const send=(path='/api/identity/session',t=token())=>fetch(base+path,{method:'POST',headers:{Authorization:'Bearer '+t}});
 try{
  assert.equal((await fetch(base+'/api/identity/session')).status,405);
  assert.equal((await fetch(base+'/api/identity/session',{method:'POST'})).status,401);
  assert.equal(called,0);
  const verified=await send();assert.equal(verified.status,200);assert.equal(verified.headers.get('cache-control'),'no-store');
  assert.deepEqual(await verified.json(),{status:'active',accountId:'account-fixture',locale:'th-TH',timezone:'Asia/Bangkok',providers:['google']});
  admitted='denied';assert.equal((await send()).status,401);
  admitted='unavailable';assert.equal((await send()).status,503);
  assert.equal((await fetch(base+'/api/identity/session',{method:'POST',headers:{Authorization:'Bearer '+token()},body:'{}'})).status,400);
  const q=await send('/api/identity/requests/delete');assert.equal(q.status,202);assert.deepEqual(await q.json(),{status:'queued',requestId:'request-fixture'});
  assert.equal((await fetch(base+'/api/vehicles',{headers:{Authorization:'Bearer '+token()}})).status,404);
 }finally{await new Promise(r=>api.close(r));}
});

test('member overview HTTP rejects unverified requests and uses only current verified database owner boundary',async()=>{
 let called=0,allowed=false;
 const db={health:async()=>({status:'ready'}),memberOverview:async(s,ss)=>{called++;assert.equal(s,subject);assert.equal(ss,session);return allowed?{status:'ready',counts:{registered:8},asOf:'2026-12-13T00:00:00Z',minimumCohort:5}:{status:'denied'};}};
 const api=createApi(db,'fixture',createIdentity(env,async()=>result(user)));
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const path='http://127.0.0.1:'+api.address().port+'/api/admin/member-overview',headers={Authorization:'Bearer '+token()};
 try{assert.equal((await fetch(path)).status,401);assert.equal(called,0);assert.equal((await fetch(path+'?userId=fixture',{headers})).status,400);assert.equal((await fetch(path,{method:'POST',headers})).status,405);assert.equal(called,0);assert.equal((await fetch(path,{headers})).status,403);allowed=true;const r=await fetch(path,{headers});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).counts.registered,8);}finally{await new Promise(r=>api.close(r));}
});
