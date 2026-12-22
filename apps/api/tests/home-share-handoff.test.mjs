import test from 'node:test';
import assert from 'node:assert/strict';
import {handleHomeShareHandoff} from '../src/home-share-handoff.ts';
const key='10000000-0000-4000-a000-000000000001', scope={kind:'PERSONAL',vehicleId:key,periodId:key,scopeId:key,action:'start',audienceOwnerId:null};
const identity={verify:async()=>({kind:'verified',subject:key,sessionId:key})};
const valid={...scope,deviceId:key,consent:true};
async function call(mode,headers,body,result=key,verify=identity,pilotSubject=key){
 let status, data, argumentsSeen, cache;
 await handleHomeShareHandoff({method:'POST',headers},{writeHead(code,h){status=code;cache=h['Cache-Control']},end(s){data=JSON.parse(s)}},mode,verify,async(sql,args)=>{argumentsSeen=args;return {rows:[{result}]}},async()=>body,pilotSubject);
 return {status,data,argumentsSeen,cache};
}
const web={origin:'https://smartcarconnect.vercel.app',authorization:'Bearer example'};
const auth={authorization:'Bearer sccad1.'+key+'.'+'a'.repeat(43)};
test('issue derives actor and session from verified login and returns only opaque ID',async()=>{
 const x=await call('issue',web,valid);
 assert.equal(x.status,200);assert.deepEqual(x.data,{status:'ready',requestId:key});assert.equal(x.cache,'no-store');assert.deepEqual(x.argumentsSeen.slice(0,3),[key,key,key]);
});
test('rejects same-origin action without consent and noncanonical origins',async()=>{
 for(const [headers,body,status] of [[web,{...valid,consent:false},400],[{...web,origin:'https://example.invalid'},valid,403],[web,{...valid,subject:key},400]]) {
  const x=await call('issue',headers,body);assert.equal(x.status,status);assert.equal(x.argumentsSeen,undefined);
 }
});
test('claim only accepts handset authorization and exact request ID',async()=>{
 assert.equal((await call('claim',web,{requestId:key})).status,401);
 assert.equal((await call('claim',auth,{requestId:key,vehicleId:key})).status,400);
 const x=await call('claim',auth,{requestId:key},{...scope,deviceId:key});
 assert.equal(x.status,200);assert.deepEqual(x.data,{status:'ready',command:scope});assert.match(x.argumentsSeen[2],/^[0-9a-f]{64}$/);
});
test('denied database claim never returns a command',async()=>{
 const x=await call('claim',auth,{requestId:key},null);
 assert.deepEqual(x.data,{status:'denied'});assert.equal(x.status,403);
});

test('context derives scoped parameters and does not leak extra database fields',async()=>{
 const c={status:'ready',recipient:'Owner',deviceId:key,audienceOwnerId:null,sharingState:'stopped'};
 const x=await call('context',web,{kind:'PERSONAL',vehicleId:key,periodId:key,scopeId:key},{...c,privateExtra:'not part of context'});
 assert.equal(x.status,200);assert.deepEqual(x.data,c);assert.deepEqual(x.argumentsSeen,[key,key,'PERSONAL',key,key,key]);
});

test('no configured pilot cannot use either action, and another signed-in account cannot request a command',async()=>{
 const inactive=await call('issue',web,valid,key,identity,'');
 assert.equal(inactive.status,404);assert.equal(inactive.argumentsSeen,undefined);
 const another={verify:async()=>({kind:'verified',subject:'10000000-0000-4000-a000-000000000099',sessionId:key})};
 const denied=await call('issue',web,valid,key,another);
 assert.equal(denied.status,403);assert.equal(denied.argumentsSeen,undefined);
});
