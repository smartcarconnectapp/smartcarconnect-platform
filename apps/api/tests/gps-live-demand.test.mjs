import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {GpsLiveDemand,LIVE_VIEW_LEASE_MS} from '../dist/gps-live-demand.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const selection={shareId:id(1),vehicleId:id(2),periodId:id(3),scopeId:id(4)};
const scope={vehicleId:selection.vehicleId,periodId:selection.periodId,scopeId:selection.scopeId};
const auth='Bearer sccad1.'+id(5)+'.'+'a'.repeat(43);
const owner='Bearer owner-fixture';
const identity={verify:async h=>h===owner?{kind:'verified',subject:id(6),sessionId:id(7),providers:[]}:{kind:'unauthorized'}};
const START=Date.parse('2026-12-24T12:00:00.000Z');
const end=new Date(START+8*3600000).toISOString();
const stamp=ms=>new Date(ms).toISOString();

test('demand is bounded, isolated, and expires without renewal, never persists',()=>{
 let now=START; const demand=new GpsLiveDemand(()=>now,1);
 assert.equal(demand.interval('PERSONAL',scope,end),undefined);
 assert.equal(demand.request('PERSONAL',scope,end),true);
 assert.equal(demand.interval('PERSONAL',scope,end),15);
 for(const k of ['vehicleId','periodId','scopeId'])assert.equal(demand.interval('PERSONAL',{...scope,[k]:id(99)},end),undefined);
 assert.equal(demand.interval('COMPANY',scope,end),undefined);
 assert.equal(demand.interval('PERSONAL',scope,stamp(Date.parse(end)+1)),undefined);
 assert.equal(demand.request('COMPANY',scope,end),false);
 now+=LIVE_VIEW_LEASE_MS-1;assert.equal(demand.interval('PERSONAL',scope,end),15);
 assert.equal(demand.request('PERSONAL',scope,end),true);
 now+=LIVE_VIEW_LEASE_MS;assert.equal(demand.interval('PERSONAL',scope,end),undefined);
 assert.equal(demand.request('COMPANY',scope,end),true);
 assert.equal(new GpsLiveDemand(()=>now).interval('COMPANY',scope,end),undefined);
 assert.equal(new GpsLiveDemand(()=>now,32,()=>false).request('PERSONAL',scope,end),false);
 assert.equal(demand.request('PERSONAL',scope,stamp(now-1)),false);
});

for(const [kind,ownerProperty,phoneProperty,ownerPath,phonePath] of [
 ['PERSONAL','ownerVehicleLocation','personalPhoneLocation','owner-location','personal-phone-location'],
 ['PERSONAL','personalOwnerGuestLocation','personalGuestPhoneLocation','personal-owner-guest-location','personal-guest-phone-location'],
 ['COMPANY','companyOwnerLocation','companyPhoneLocation','company-owner-location','company-phone-location']
]){
 test('actual HTTP demand gates '+phonePath,async()=>{
  let now=START,shareState='sharing',ownerAllowed=true,permitAllowed=true,permitEnd=end,edgeAllowed=true;
  const demand=new GpsLiveDemand(()=>now);
  const phone=Object.assign(async() =>permitAllowed?{status:'ready',endsAt:permitEnd,serverNow:stamp(now)}:{status:'denied'},{batchEnabled:true,edgeAllowed:()=>edgeAllowed});
  const ownerStore=async()=>ownerAllowed?{status:'ready',view:'owner',scope:{kind,...scope},sharingState:shareState,startedAt:stamp(START),endsAt:end,latest:null,reporterRole:'owner'}:{status:'denied'};
  const server=createApi({health:async()=>({status:'ready'}),liveDemand:demand,[ownerProperty]:ownerStore,[phoneProperty]:phone},'local-live',identity);
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const call=(path,body,token,header={})=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/'+path,{method:'POST',headers:{Authorization:token,'Content-Type':'application/json',...header},body:JSON.stringify(body)});
  const view=(headers={},token=owner,body=scope)=>call(ownerPath,body,token,headers);
  const permit=(headers={'X-SCC-Edge-Live-Capable':'1'},body={...selection,action:'permit'})=>call(phonePath,body,auth,headers);
  const h={'X-SCC-Live-View':'1'};
  try{
    assert.equal((await view(h,'Bearer invalid')).status,401);
    ownerAllowed=false;assert.equal((await view(h)).status,403);ownerAllowed=true;
    shareState='stopped';assert.equal((await (await view(h)).json()).liveViewRequested,undefined);shareState='sharing';
    assert.equal((await (await view()).json()).liveViewRequested,undefined);
    assert.equal((await (await permit()).json()).edgeLiveIntervalSeconds,undefined);
    assert.equal((await view(h,owner,{...scope,scopeId:id(99)})).status,503);
    assert.equal((await (await view(h)).json()).liveViewRequested,true);
    assert.equal((await (await permit()).json()).edgeLiveIntervalSeconds,15);
    assert.equal((await (await permit({})).json()).edgeLiveIntervalSeconds,undefined);
    edgeAllowed=false;assert.equal((await (await permit()).json()).edgeLiveIntervalSeconds,undefined);edgeAllowed=true;
    permitAllowed=false;assert.equal((await permit()).status,403);permitAllowed=true;
    permitEnd=stamp(Date.parse(end)+1000);assert.equal((await (await permit()).json()).edgeLiveIntervalSeconds,undefined);permitEnd=end;
    assert.equal((await (await permit(undefined,{...selection,scopeId:id(99),action:'permit'})).json()).edgeLiveIntervalSeconds,undefined);
    now+=LIVE_VIEW_LEASE_MS;assert.equal((await (await permit()).json()).edgeLiveIntervalSeconds,undefined);
    assert.equal((await (await view(h)).json()).liveViewRequested,true);
    assert.equal((await (await permit()).json()).edgeLiveIntervalSeconds,15);
    const legacy=await call(phonePath,{...selection,action:'start',consent:true,permission:true,...(phonePath==='personal-guest-phone-location'?{audienceOwnerId:id(8)}:{})},auth,{'X-SCC-Edge-Live-Capable':'1'});
    assert.equal((await legacy.json()).edgeLiveIntervalSeconds,undefined);
  }finally{await new Promise(r=>server.close(r));}
 });
}