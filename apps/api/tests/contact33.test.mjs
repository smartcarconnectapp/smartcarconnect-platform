import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {Contact33,createContact33,localRoads} from '../dist/contact33.js';

const device=id(),subject=id(),sid=id(),s={vehicleId:id(),scopeId:id(),periodId:id(),shareId:id()};
const env={SCC_CONTACT33_DEVICE:device,SCC_CONTACT33_VEHICLE:s.vehicleId,SCC_CONTACT33_ENABLED:'true'};
const iso=t=>new Date(t).toISOString();
const t=Date.now()-70000,ends=iso(t+150000),starts=iso(t-1000);
const pulse={state:'network',at:t+70000,guides:[[t+35000,0.0001,.003,30],[t+50000,0.0001,.005,30],[t+65000,.0001,.007,30]]};
const hello={edgeParkVersion:1,contactVersion:1,contactReceived:true,parkConfirmed:false};
const fix={occurredAt:iso(t),latitude:0,longitude:0,accuracyMeters:5};
const turn=()=>new Promise(r=>setImmediate(r));
test('off by default, exact pair required, no accidental grants on optional DB outage',async()=>{
 const unavailable=async()=>{throw Error('disabled')};
 for(const patch of [{SCC_CONTACT33_DEVICE:''},{SCC_CONTACT33_VEHICLE:'*'},{SCC_CONTACT33_ENABLED:'false'}])
   assert.equal(createContact33({...env,...patch},unavailable),undefined);
 const a=createContact33(env,unavailable);
 assert.equal(a.allows(id(),s),false);
 assert.equal(a.allows(device,{...s,vehicleId:id()}),false);
 assert.deepEqual(await a.permit(s,device,'test',ends,'v1',pulse),{});
 assert.deepEqual(await a.owner(subject,sid,s,starts,ends,fix.occurredAt),{});
});
test('watchdog sleeps when idle, resumes only after negotiated contact',async()=>{
 let sweeps=0;
 const a=createContact33(env,async sql=>({rows:[{result:sql.includes('sweep')?(sweeps++,-1):hello}]}));
 await a.sweep();await a.sweep();assert.equal(sweeps,1);
 await a.permit(s,id(),'test',ends,'v1',pulse);await a.sweep();assert.equal(sweeps,1);
 await a.permit(s,device,'test',ends,'v1',pulse);await a.sweep();assert.equal(sweeps,2);
});
test('a close return lane cannot break a tie when one projection jumps ahead',async()=>{
 const {onRoad}=await import('../dist/continuity-road.js');
 const m=(x,y)=>[y/111195,x/111195];
 const paths=[0,1].map(x=>[m(x,0),m(x,800),m(x+10,800),m(x+10,-10)]);
 const gps={p:m(0,0),accuracy:5,at:0};
 const hints=[150,300,450,600].map((d,i)=>({at:15000*(i+1),accuracy:30,p:m(i===2?5.3:1,d)}));
 assert.equal(onRoad([paths[1]],gps,hints).kind,'estimated');
 assert.equal(onRoad(paths,gps,hints).kind,'unknown');
 assert.equal(onRoad(paths.reverse(),gps,hints).kind,'unknown');
});
test('local router restrictions and alternatives',async()=>{
 let calls=0;
 const paths=await localRoads({p:[0,0]},{p:[0,.007]},async(url,init)=>{
   calls++;assert.equal(url.origin,'http://127.0.0.1:5000');assert.equal(init.redirect,'error');
   assert.equal(url.searchParams.get('alternatives'),'true');
   return Response.json({code:'Ok',routes:[0,.0001].map(y=>({geometry:{type:'LineString',coordinates:[[0,0],[.003,y],[.007,y]]}}))});
 });
 assert.equal(calls,1);assert.equal(paths.length,2);
 assert.deepEqual(await localRoads({p:[0,0]},{p:[0,.007]},async()=>Response.json({code:'NoRoute'})),[]);
});
test('route shown only with authorized view, distinct choices and valid observations; review is non-additive',async()=>{
 // Two roads ~8 m apart near recovery. A fix halfway between them cannot select
 // a branch. A precise fix on the first road may resolve the previously unknown trace.
 for(const [ambiguous,midpoint] of [[true,true],[true,false],[false,false]]){
   let status='network',authorized=true;
   const query=async(sql,args)=>{
     if(sql.includes('write')){
       assert.equal(args.length,10);
       assert.ok(!JSON.stringify(args).includes('guides'));
       return {rows:[{result:hello}]};
     }
     return {rows:[{result:authorized?{id:s.shareId,seen:Date.now(),status}:{}}]};
   };
   const a=new Contact33(query,device,s.vehicleId,undefined,async()=>ambiguous?
     [[[0,0],[0,.01]],[[0,0],[.0001,.01]]]:[[[0,0],[0,.01]]]);
   await a.permit(s,device,'test',ends,'v1',undefined);
   a.fixes(s,device,[fix]);
   await a.permit(s,device,'test',ends,'v1',pulse);await turn();
   const view=await a.owner(subject,sid,s,starts,ends,fix.occurredAt);
   assert.equal(!!view.contact32.estimate,!ambiguous);
   if(!ambiguous)assert.equal(view.contact32.estimate.road.at(-1)[0],0);
   assert.ok(!JSON.stringify(view).includes(s.shareId)&&!('latest' in view));
   const back={...fix,occurredAt:iso(t+69900),longitude:.0075,latitude:midpoint ? .0000375 : 0,accuracyMeters:midpoint?5:3};
   a.fixes(s,device,[back]);status='gps';await turn();
   const after=await a.owner(subject,sid,s,starts,ends,back.occurredAt);
   assert.equal(after.contact32.estimate,undefined);
   assert.equal(!!after.contact32.reviewed,!midpoint);
   if(!midpoint)assert.deepEqual(after.contact32.reviewed,{metres:834,estimated:true});
   authorized=false;
   assert.deepEqual(await a.owner(subject,sid,s,starts,ends,back.occurredAt),{});
   a.stop(s,device);authorized=true;
   assert.equal((await a.owner(subject,sid,s,starts,ends,back.occurredAt)).contact32.reviewed,undefined);
 }
});
