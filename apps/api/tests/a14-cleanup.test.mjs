import test from 'node:test';
import assert from 'node:assert/strict';
import {cleanupOnce,createTransport,runDev} from '../scripts/a14-cleanup.mjs';
const subject='00000000-0000-4000-8000-000000000001';
const item={id:'00000000-0000-4000-8000-000000000002',key:'a14/'+subject+'/00000000-0000-4000-8000-000000000002.jpg'};
test('worker only acknowledges deletion after provider acknowledgement and native absence',async()=>{
 let complete=0,attempt=0;
 const db={batch:async()=>({subject,items:[item]}),complete:async()=>{complete++;return attempt===3}};
 const signIn=async()=>({subject,token:'test-only'});
 const remove=async()=>++attempt!==1;
 assert.deepEqual(await cleanupOnce({db,signIn,remove}),{attempted:1,cleared:0,pending:1});assert.equal(complete,0);
 assert.deepEqual(await cleanupOnce({db,signIn,remove}),{attempted:1,cleared:0,pending:1});assert.equal(complete,1);
 assert.deepEqual(await cleanupOnce({db,signIn,remove}),{attempted:1,cleared:1,pending:0});assert.equal(complete,2);
});
test('worker rejects wrong identity or malformed key before deletion',async()=>{
 let deletes=0;
 const db={batch:async()=>({subject,items:[item]}),complete:async()=>true};
 const remove=async()=>{deletes++;return true};
 await assert.rejects(cleanupOnce({db,signIn:async()=>({subject:item.id,token:'test'}),remove}),/identity mismatch/);
 await assert.rejects(cleanupOnce({db:{...db,batch:async()=>({subject,items:[{...item,key:'other.jpg'}]})},signIn:async()=>({subject,token:'test'}),remove}),/Invalid cleanup batch/);
 assert.equal(deletes,0);
});
test('worker transport only signs in and deletes exact fixed bucket; rejects broad keys',async()=>{
 const calls=[];const t=createTransport({publishableKey:'sb_publishable_fixture',email:'worker@example.invalid',password:'synthetic',transport:async(url,o)=>{calls.push({url,method:o.method,body:o.body});return new Response(JSON.stringify(url.includes('/auth/')?{user:{id:subject},access_token:'test'}:[{name:item.key}]),{status:200})}});
 const auth=await t.signIn();assert.equal(auth.subject,subject);
 assert.equal(await t.remove('other.jpg',auth.token),false);
 assert.equal(await t.remove(item.key,auth.token),true);
 assert.equal(calls.length,2);assert.equal(calls[1].method,'DELETE');assert.match(calls[1].url,/\/storage\/v1\/object\/scc-temp-evidence$/);assert.deepEqual(JSON.parse(calls[1].body),{prefixes:[item.key]});
 assert.throws(()=>createTransport({publishableKey:'sb_secret_fixture',email:'a',password:'b'}));
 await assert.rejects(runDev({SCC_ENV:'production'}),/disabled/);
});
