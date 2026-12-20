import test from 'node:test';
import assert from 'node:assert/strict';
import {handlePersonalNotifications} from '../dist/personal-notifications.js';

const vehicleId='82f96a17-4aef-4140-b028-ccaaed610161';
const periodId='a214fd62-a022-426f-b330-97cecdfcf558';
const ready={status:'ready',channel:'IN_APP',vehicleId,periodId,preferences:[],reminders:[]};
const body={vehicleId,periodId,details:{action:'list'}};
const identity={verify:async()=>({kind:'verified',subject:'verified-subject',sessionId:'verified-session'})};
async function call({payload=body, verify=identity, store, headers={authorization:'Bearer fixture'}}={}){
 const reply={headers:{},setHeader(k,v){this.headers[k]=v;},writeHead(n){this.code=n;},end(s){this.body=JSON.parse(s);}};
 await handlePersonalNotifications({url:'/api/notifications/list',method:'POST',headers},reply,verify,store,async()=>payload);
 return reply;
}
test('A07 default closed and never stores before verified identity or with caller authority',async()=>{
 const calls=[];
 const store=async(...args)=>{calls.push(args);return ready;};
 assert.equal((await call()).code,404);
 assert.equal((await call({verify:{verify:async()=>({kind:'invalid'})},store})).code,401);
 assert.equal((await call({payload:{...body,details:{action:'list',subject:'forged'}},store})).code,400);
 assert.deepEqual(calls,[]);
 const result=await call({store});
 assert.equal(result.code,200);
 assert.equal(result.headers['Cache-Control'],'private, no-store');
 assert.deepEqual(calls,[['verified-subject','verified-session',vehicleId,{action:'list',periodId}]]);
});
test('A07 rejects stale scopes and propagates restricted store denial without returning account or transport details',async()=>{
 assert.equal((await call({store:async()=>({...ready,periodId:vehicleId})})).code,503);
 assert.equal((await call({store:async()=>({status:'denied',subscription:'hidden'})})).code,403);
 const result=await call({store:async()=>({...ready,subscription:'hidden'})});
 assert.equal(result.code,200);
 assert.ok(!('subscription' in result.body));
});
