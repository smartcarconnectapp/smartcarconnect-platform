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
test('HTTP does not expose subject, token, metadata or cached identity; no authorization implied',async()=>{
 const api=createApi({health:async()=>({status:'ready'})},'fixture',createIdentity(env,async()=>result(user)));
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 try{
  assert.equal((await fetch(base+'/api/identity/verify')).status,401);
  const verified=await fetch(base+'/api/identity/verify',{headers:{Authorization:'Bearer '+token()}});
  assert.equal(verified.status,200);assert.equal(verified.headers.get('cache-control'),'no-store');
  assert.deepEqual(await verified.json(),{status:'provider_verified',providers:['google']});
  assert.equal((await fetch(base+'/api/vehicles',{headers:{Authorization:'Bearer '+token()}})).status,404);
 }finally{await new Promise(r=>api.close(r));}
});
