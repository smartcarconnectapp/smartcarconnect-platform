import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {handleOwnerRouteWatch} from '../dist/owner-route-watch.js';
const uuid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={kind:'PERSONAL',vehicleId:uuid(1),periodId:uuid(2),scopeId:uuid(3)};
const ident={verify:async a=>a==='Bearer fixture'?{kind:'verified',subject:uuid(4),sessionId:uuid(5)}:{kind:'unauthorized'}};
const body={scope,details:{action:'read'}};
const at='2026-12-20T05:50:00.000Z';
const sample={at,lat:15.72,lng:100.12,accuracy:10,private:'not a public field'};
async function run(store,f){
 const server=createServer((req,res)=>{void handleOwnerRouteWatch(req,res,ident,store,async r=>{let s='';for await(const ch of r)s+=ch;return JSON.parse(s);});});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 try{await f((data=body,authorization='Bearer fixture')=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-route-watch',{method:'POST',headers:{Authorization:authorization},body:JSON.stringify(data)}));}
 finally{await new Promise(resolve=>server.close(resolve));}
}
test('route watch remains closed by default',()=>run(undefined,async call=>assert.equal((await call()).status,404)));
test('route watch refuses anonymous and database scope mismatch',()=>run(async()=>({status:'ready',scope:{...scope,periodId:uuid(9)}}),async call=>{
 assert.equal((await call(body,'')).status,401);
 const r=await call();assert.equal(r.status,503);assert.deepEqual(await r.json(),{status:'unavailable'});
}));
test('ordinary reads cannot leak any sampled coordinates; deliberate authorized history strips private fields',()=>run(async()=>({
 status:'ready',scope,revision:1,mode:'routine',toleranceMeters:120,currentState:'incident',lastFixAt:at,history:[sample],
 events:[{id:uuid(6),openedAt:at,closedAt:null,private:'filter'}],trips:[{id:uuid(7),startedAt:at,endedAt:null}]
}),async call=>{
 const r=await call();assert.equal(r.headers.get('cache-control'),'private, no-store');const base=await r.json();
 assert.deepEqual(base.history,[]);assert.deepEqual(base.events,[{id:uuid(6),openedAt:at,closedAt:null}]);
 const hist=await (await call({scope,details:{action:'history',tripId:uuid(7)}})).json();
 assert.deepEqual(hist.history,[{at,lat:15.72,lng:100.12,accuracy:10}]);
}));

test('explicit authorized incident returns just the matching historic fix; malformed IDs and broad reads cannot obtain it',()=>run(async(_sub,_sid,_scope,d)=>{
 assert.ok(d.action==='incident'||d.action==='read');
 return {status:'ready',scope,revision:1,mode:'routine',toleranceMeters:120,currentState:'not_sharing',
  history:[sample],traceRoute:[[15.71,100.1],[15.72,100.12]]};
},async call=>{
 const request={scope,details:{action:'incident',incidentId:uuid(6)}};
 const bad=await call({scope,details:{...request.details,tripId:uuid(7)}});
 assert.equal(bad.status,400);
 const r=await call(request);
 assert.equal(r.status,200);
 assert.deepEqual(await r.json(),{status:'ready',scope,point:{at,lat:15.72,lng:100.12,accuracy:10},route:[[15.71,100.1],[15.72,100.12]]});
 assert.deepEqual((await (await call()).json()).history,[]);
}));
