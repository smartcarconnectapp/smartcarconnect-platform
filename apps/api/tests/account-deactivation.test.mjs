import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createAccountRightsService} from '../dist/account-rights-route.js';
const verified={kind:'verified',subject:randomUUID(),sessionId:randomUUID(),providers:['facebook']};
const challenge=randomUUID();
const mock=(r)=>createAccountRightsService({query:async()=>({rows:[r]})},false,false,true).disable;
test('deactivation is off even if the two vehicle controls are enabled',()=>{
 assert.equal(createAccountRightsService({},true,true).disable,undefined);
});
test('identity wrapper fails closed, permits only an affirmative live session',async()=>{
 const auth={config:()=>null,verify:async()=>verified};
 assert.equal((await mock({enabled:true}).wrap(auth).verify('fixture')).kind,'verified');
 for(const value of [false,'true',null,undefined,1]){
  assert.equal((await mock({enabled:value}).wrap(auth).verify('fixture')).kind,'unauthorized');
 }
 const broken=createAccountRightsService({query:async()=>{throw Error()}},false,false,true).disable;
 assert.equal((await broken.wrap(auth).verify('fixture')).kind,'unavailable');
});
test('account always comes from verification and actor cannot be substituted by the client',async()=>{
 let calls=0;
 const service=createAccountRightsService({query:async()=>{calls++;throw Error()}},false,false,true).disable;
 for(const body of [null,{action:'delete'},{action:'preview',subject:verified.subject},{action:'confirm',challenge},{action:'confirm',challenge,confirmed:false},{action:'confirm',challenge,confirmed:true,accountId:randomUUID()}]){
  assert.equal((await service.act(verified,body)).code,400);
 }
 assert.equal((await service.act({kind:'unauthorized'},{action:'preview'})).code,401);
 assert.equal(calls,0);
});
test('do not return internals or represent suspension as deletion',async()=>{
 const result={status:'disabled',accountId:randomUUID(),private:'never',deleted:false};
 const body={action:'confirm',challenge,confirmed:true};
 assert.deepEqual((await mock({result}).act(verified,body)).body,{status:'disabled',deleted:false});
 await assert.rejects(mock({result:{...result,deleted:true}}).act(verified,body));
 await assert.rejects(mock({result}).act(verified,{action:'preview'}));
});
