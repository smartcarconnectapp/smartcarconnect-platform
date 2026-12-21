import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {MAX_ROUTE_SHAPE_POINTS} from '../dist/route-suggestion.js';

test('large route suggestion, configure and owner read fit actual API transport',async()=>{
 const id='00000000-0000-4000-8000-000000000056';
 const scope={kind:'PERSONAL',vehicleId:id,periodId:id,scopeId:id};
 const dense=Array.from({length:MAX_ROUTE_SHAPE_POINTS},(_,i)=>[15.7+(i%2)*.001,Number((100.1+i*.0002).toFixed(6))]);
 let current=[],writes=0;
 const server=createApi({
  health:async()=>({}),routeSuggester:async()=>dense,
  ownerRouteWatch:async(_s,_a,_scope,d)=>{
   if(d.action==='configure'){writes++;current=d.route;}
   return {status:'ready',scope,revision:writes,mode:writes?'routine':'free',route:current,activeRoute:current,toleranceMeters:120,currentState:'not_sharing'};
  }
 },'test',{verify:async()=>({kind:'verified',subject:id,sessionId:id})});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 try{
  const call=d=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-route-watch',{
    method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer fixture'},body:JSON.stringify({scope,details:d})
  });
  const preview=await call({action:'suggest',anchors:[dense[0],dense.at(-1)]});
  assert.equal(preview.status,200); assert.deepEqual((await preview.json()).route,dense); assert.equal(writes,0);
  const save=await call({action:'configure',revision:0,mode:'routine',route:dense,toleranceMeters:120});
  assert.equal(save.status,200);assert.deepEqual((await save.json()).route,dense);assert.equal(writes,1);
  const over=await call({action:'configure',revision:1,mode:'routine',route:[...dense,[15.7,100.1768]],toleranceMeters:120});
  assert.equal(over.status,400);assert.equal(writes,1);
  const read=await call({action:'read'});assert.deepEqual((await read.json()).activeRoute,dense);
 }finally{await new Promise(resolve=>server.close(resolve));}
});
