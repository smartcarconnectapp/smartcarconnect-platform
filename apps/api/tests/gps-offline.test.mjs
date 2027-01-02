import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const selection={shareId:id(1),vehicleId:id(2),periodId:id(3),scopeId:id(4)};
const auth='Bearer sccad1.'+id(5)+'.'+'a'.repeat(43);
const events=Array.from({length:4},(_,i)=>({eventId:id(i+10),occurredAt:new Date(1700000000000+i*15000).toISOString(),latitude:15,longitude:100,accuracyMeters:10}));
async function withApi(db,kind,run){
 const api=createApi({health:async()=>({status:'ready'}),...db},'batch-local');
 await new Promise(r=>api.listen(0,'127.0.0.1',r));
 try{return await run((body,token=auth)=>fetch('http://127.0.0.1:'+api.address().port+'/api/vehicles/'+kind+'-phone-location',{method:'POST',headers:{Authorization:token,'Content-Type':'application/json'},body:JSON.stringify(body)}));}
 finally{await new Promise(r=>api.close(r));}
}
const send={...selection,action:'backfill-v1',events};
for(const [kind,property,grant] of [['personal','personalPhoneLocation',false],['personal-guest','personalGuestPhoneLocation',false],['company','companyPhoneLocation',false],['company','companyPhoneLocation',true]]){
 test('offline history: scope, offline opt-in gate, receipt and no live side effects '+kind+' '+grant,async()=>{
  const store=(on,allowed,query)=>createPersonalPhoneLocationStore(query,kind,false,false,true,grant,()=>allowed,true,()=>assert.fail('speed'),()=>assert.fail('stop'),true,()=>assert.fail('route'),on);
  for(const closed of [store(false,true,()=>assert.fail('off')),store(true,false,()=>assert.fail('outside'))])
    await withApi({[property]:closed},kind,async call=>assert.equal((await call(send)).status,404));
  let mismatch=true;
  const live=store(true,true,async(sql,args)=>{
    assert.equal(args[0],grant?'company-grant':kind);
    if(sql.includes('permit'))return {rows:[{result:{status:'ready',sharingState:'sharing',serverNow:'2026-12-24T00:00:00.000Z',endsAt:'2026-12-24T01:00:00.000Z'}}]};
    assert.match(sql,/gps_offline_batch_v1/);
    assert.deepEqual(args.slice(3,7),Object.values(selection));
    assert.deepEqual(JSON.parse(args[7]),{events});
    return {rows:[{result:{status:'ready',eventIds:events.map(e=>mismatch?id(99):e.eventId),accepted:0,replayed:4}}]};
  });
  await withApi({[property]:live},kind,async call=>{
    assert.equal((await (await call({...selection,action:'permit'})).json()).edgeOfflineVersion,1);
    assert.equal((await call({...send,events:[events[0],events[0]]})).status,400);
    assert.equal((await call(send)).status,503);mismatch=false;
    const r=await call(send);assert.equal(r.status,200);assert.equal((await r.json()).replayed,4);
  });
 });
}
