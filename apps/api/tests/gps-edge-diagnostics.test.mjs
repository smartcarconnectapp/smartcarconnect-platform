import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {parseEdgeDiagnostic,EdgeDiagnostics,createEdgeDiagnostics} from '../dist/gps-edge-diagnostics.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const token=d=>'Bearer sccad1.'+d+'.'+'a'.repeat(43);
const body={action:'permit',shareId:id(1),vehicleId:id(2),periodId:id(3),scopeId:id(4)};
const report='v1,1,1,1,1,22,18,4,3,2,200,0';
test('diagnostic accepts health counters only; no free text, coordinates or identifiers',()=>{
 assert.deepEqual(parseEdgeDiagnostic(report),{edge:1,provider:1,registered:1,lease:1,callbacks:22,valid:18,stored:4,fixAgeSeconds:3,pending:2,batchHttp:200,abandoned:0});
 for(const raw of [report+';latitude=15',report.replace(',22,',',1,'),report.replace(',200,',',42,'),report.replace(',3,',',9999,'),report.replace(',4,',',25,'),[report],id(9),null])assert.equal(parseEdgeDiagnostic(raw),undefined);
 const now=Date.now();
 assert.equal(createEdgeDiagnostics({},()=>now),undefined);
 assert.equal(createEdgeDiagnostics({SCC_GPS_EDGE_DIAGNOSTIC_DEVICE_ID:id(5),SCC_GPS_EDGE_DIAGNOSTIC_UNTIL:new Date(now+31*60000).toISOString()},()=>now),undefined);
});
test('only scoped authorized permit receives diagnostic negotiation; batch log does not expose point data',async()=>{
 let now=Date.parse('2026-12-24T12:00:00Z'),allowed=true;
 const lines=[];
 const diag=new EdgeDiagnostics(id(5),now+120000,()=>now,x=>lines.push(JSON.parse(x.slice('SCC_EDGE_DIAG '.length))));
 const store=Object.assign(async(device,digest,action,s,p)=>allowed?(action==='batch-v1'?{status:'ready',eventIds:p.events.map(e=>e.eventId),accepted:p.events.length,replayed:0}:{status:'ready',serverNow:new Date(now).toISOString(),endsAt:new Date(now+360000).toISOString()}):{status:'denied'},{batchEnabled:true,edgeAllowed:()=>true});
 const api=createApi({health:async()=>({status:'ready'}),edgeDiagnostics:diag,personalPhoneLocation:store},'diag-test');
 await new Promise(r=>api.listen(0,'127.0.0.1',r));
 const call=(d=id(5),p=body,h=report)=>fetch('http://127.0.0.1:'+api.address().port+'/api/vehicles/personal-phone-location',{method:'POST',headers:{Authorization:token(d),'Content-Type':'application/json','X-SCC-Edge-Diagnostic':h},body:JSON.stringify(p)});
 try{
   assert.equal((await (await call(id(6))).json()).edgeDiagnosticVersion,undefined);assert.equal(lines.length,0);
   let r=await call();assert.equal((await r.json()).edgeDiagnosticVersion,1);assert.equal(lines.length,1);assert.equal(lines[0].report.stored,4);
   allowed=false;now+=6000;r=await call();assert.equal(r.status,403);assert.equal(lines[1].report,'absent');allowed=true;
   const event={eventId:id(10),occurredAt:new Date(now-2000).toISOString(),latitude:15.123456,longitude:100.654321,accuracyMeters:9};
   r=await call(id(5),{...body,action:'batch-v1',events:[event]});assert.equal(r.status,200);assert.equal(lines[2].events,1);
   assert.ok(!JSON.stringify(lines).includes('15.123456'));assert.ok(!JSON.stringify(lines).includes(id(5)));
   now+=120001;r=await call();assert.equal((await r.json()).edgeDiagnosticVersion,undefined);assert.equal(lines.length,3);
 }finally{await new Promise(r=>api.close(r));}
});