import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';

test('#138 retires public writes at HTTP without blocking existing bookmark and affiliate contracts',async()=>{
 const calls=[];
 const record=(name,result)=>async(s,k,p)=>{calls.push([name,s,k,p.action]);return result;};
 const api=createApi({
  health:async()=>({status:'ready'}),
  savedProducts:record('saved',{status:'ready',items:[],reorder:{source:'ORIGINAL',effectiveUrl:'https://shopee.co.th/product/10/20'}}),
  catalogOffers:record('offers',{status:'ready',items:[]}),
  affiliateAdmin:record('affiliate',{status:'ready'})
 },'scc138-fixture',{verify:async h=>h==='Bearer fixture'?{kind:'verified',subject:'test-owner',sessionId:'test-session'}:{kind:'unauthorized'},config:()=>null});
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 const base='http://127.0.0.1:'+api.address().port;
 const post=(path,action,token='fixture')=>fetch(base+'/api/'+path,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action})});
 try{
  for(const [path,action] of [['admin/affiliate','publicListing'],['admin/affiliate','taskDraft'],['catalog/offers','review'],['saved-products','submitPublicListing'],['saved-products','autoIntakeGrant']]){
   assert.equal((await post(path,action,'anonymous')).status,401);
   const r=await post(path,action);
   assert.equal(r.status,410);
   assert.deepEqual(await r.json(),{error:'public_listing_retired'});
  }
  assert.deepEqual(calls,[]);
  for(const [p,a] of [['saved-products','list'],['saved-products','save'],['saved-products','click'],['saved-products','withdrawPublicListing'],['saved-products','autoIntakeRevoke'],['admin/affiliate','c01SavedListingDraft'],['admin/affiliate','c01SavedUrlDraft'],['admin/affiliate','c01ConfirmSavedAlias'],['catalog/offers','list']]){
   const r=await post(p,a);
   assert.equal(r.status,200,a);
   if(a==='click')assert.equal((await r.json()).reorder.effectiveUrl,'https://shopee.co.th/product/10/20');
  }
  assert.equal(calls.length,9);
  assert.ok(calls.every(c=>c[1]==='test-owner'&&c[2]==='test-session'));
 }finally{await new Promise(resolve=>api.close(resolve));}
});
