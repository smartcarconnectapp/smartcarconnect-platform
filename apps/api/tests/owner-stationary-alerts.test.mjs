import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={kind:'COMPANY',vehicleId:id(4),periodId:id(5),scopeId:id(6)};
const identity={verify:async x=>x==='Bearer fixture'?{kind:'verified',subject:id(1),sessionId:id(2)}:{kind:'unauthorized'}};
const fixed={id:id(8),kind:'stationary',label:'Company fixture',observedAt:'2026-12-21T06:00:00.000Z',observedMinutes:20};
async function serve(store,thunk){
 const api=createApi({health:async()=>({status:'ready'}),ownerStationaryAlerts:store},'local',identity);
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 try{await thunk((body,token)=>fetch('http://127.0.0.1:'+api.address().port+'/api/vehicles/owner-stationary-alerts',
  {method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)}));}
 finally{await new Promise(resolve=>api.close(resolve));}
}
test('stationary alert interface is closed by default and authenticated when enabled',async()=>{
 await serve(undefined,async call=>assert.equal((await call({action:'inbox'})).status,404));
 const requests=[];
 const store=async(...args)=>{requests.push(args);return {status:'ready',events:[{...fixed,latitude:15.7,longitude:100.13,raw:'private'}]};};
 await serve(store,async call=>{
  assert.equal((await call({action:'inbox'})).status,401);
  assert.equal((await call({action:'inbox',subject:id(9)},'fixture')).status,400);
  const r=await call({action:'inbox'},'fixture');
  assert.equal(r.status,200);assert.match(r.headers.get('cache-control'),/no-store/);
  assert.deepEqual(await r.json(),{status:'ready',events:[fixed]});
 });
 assert.deepEqual(requests,[[id(1),id(2),{action:'inbox'}]]);
});
test('sets preference only for an exact vehicle scope and validates 5–120 minutes',async()=>{
 const requests=[];
 await serve(async(s,auth,p)=>{requests.push([s,auth,p]);return p.vehicleId===scope.vehicleId?{status:'ready',thresholdMinutes:p.thresholdMinutes,enabled:p.enabled}:{status:'denied'};},async call=>{
  assert.equal((await call({...scope,action:'set',enabled:false,thresholdMinutes:0},'fixture')).status,400);
  assert.equal((await call({...scope,action:'set',enabled:false,thresholdMinutes:20,accountId:id(7)},'fixture')).status,400);
  assert.equal((await call({...scope,vehicleId:id(9),action:'set',enabled:false,thresholdMinutes:20},'fixture')).status,403);
  const resp=await call({...scope,action:'set',enabled:false,thresholdMinutes:20},'fixture');
  assert.deepEqual(await resp.json(),{status:'ready',thresholdMinutes:20,enabled:false});
 });
 assert.deepEqual(requests.at(-1),[id(1),id(2),{...scope,action:'set',enabled:false,thresholdMinutes:20}]);
});
