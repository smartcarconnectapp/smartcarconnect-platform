import {once} from 'node:events';
import {randomUUID} from 'node:crypto';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';

test('actual HTTP gate only saves with the same successful test, validates before probing, and fails closed',async()=>{
 const req={requestId:randomUUID(),sourceUrl:'https://th.shp.ee/savedSource?fromSource=copy_link',affiliateUrl:'https://s.shopee.co.th/providerFixture'};
 const good={status:'ready',accounts:[],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false};
 const receipts=new Map(); let probeCalls=0,open=false,owner=true,writes=0;
 const api=createApi({health:async()=>({status:'ready'}),affiliateAdmin:async(_subject,session,payload)=>{
  if(!owner)return {status:'denied'};
  const key=JSON.stringify([session,payload.sourceUrl,payload.affiliateUrl]);
  if(payload.action==='c01BindingAccess')return good;
  if(payload.action==='c01RecordSavedLinkTest'){receipts.set(payload.requestId,key);return good;}
  if(payload.action==='c01BindTestPassed'){
   if(receipts.get(payload.requestId)!==key)return {status:'conflict'};
   writes++;return good;
  }
  return {status:'invalid'};
 }},'scc138-test',{verify:async()=>({kind:'verified',subject:randomUUID(),sessionId:'fixture-session'})},
 undefined,undefined,undefined,async(url,source)=>{assert.equal(url,req.affiliateUrl);assert.equal(source,req.sourceUrl);probeCalls++;return open;});
 api.listen(0,'127.0.0.1');await once(api,'listening');
 const {port}=api.address();
 const post=(action,body=req)=>fetch('http://127.0.0.1:'+port+'/api/admin/affiliate',{
  method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({action,...body})});
 try{
  assert.equal((await post('c01SaveTestedLink')).status,409);
  assert.equal((await post('c01RecordSavedLinkTest')).status,400);
  owner=false;assert.equal((await post('c01TestSavedLink')).status,403);assert.equal(probeCalls,0);
  owner=true;assert.equal((await post('c01TestSavedLink')).status,422);
  assert.equal((await post('c01SaveTestedLink')).status,409);
  open=true;const tested=await post('c01TestSavedLink');
  assert.equal(tested.status,200);assert.equal((await tested.json()).testId,req.requestId);
  assert.equal(writes,0);
  assert.equal((await post('c01SaveTestedLink',{...req,affiliateUrl:req.affiliateUrl+'Edited'})).status,409);
  assert.equal((await post('c01SaveTestedLink')).status,200);
  assert.equal(writes,1);assert.equal(probeCalls,2);
 }finally{await new Promise(resolve=>api.close(resolve));}
});
