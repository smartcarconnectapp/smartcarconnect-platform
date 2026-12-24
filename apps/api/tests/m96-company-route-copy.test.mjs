import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createOwnerPositionHistory} from '../dist/owner-position-history.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={kind:'COMPANY',vehicleId:id(3),periodId:id(4),scopeId:id(5)};
const identity={verify:async x=>x==='Bearer fixture'?{kind:'verified',subject:id(1),sessionId:id(2)}:{kind:'unauthorized'}};
const shape=[[15,100],[15.01,100]],checksum='a'.repeat(64);
async function serve(store,thunk){
 const api=createApi({health:async()=>({status:'ready'}),ownerPositionHistory:store},'local',identity);
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 try{await thunk((body,token='fixture')=>fetch('http://127.0.0.1:'+api.address().port+'/api/vehicles/owner-position-history-routine-company-copy',{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)}));}
 finally{await new Promise(resolve=>api.close(resolve));}
}
test('M96 company-copy endpoint stays closed until enabled, denies personal and malformed scope',async()=>{
 const calls=[],q=async(sql,args)=>{calls.push([sql,args]);return {rows:[{result:{status:'ready',scope,routes:[{id:id(6),name:'source',vehicleLabel:'Truck',alignment:shape,secret:'omit'}],hasMore:false,nextAfter:null}}]};};
 const body={scope,details:{action:'company-list',search:'',after:null}};
 await serve(createOwnerPositionHistory(q,true,true,()=>true,true,false),async call=>assert.equal((await call(body)).status,404));
 await serve(createOwnerPositionHistory(q,true,true,()=>true,true,true),async call=>{
  assert.equal((await call(body,'')).status,401);
  assert.equal((await call({...body,scope:{...scope,kind:'PERSONAL'}})).status,403);
  assert.equal((await call({...body,details:{...body.details,after:'bad'}})).status,400);
  assert.equal((await call({...body,details:{...body.details,sourceRouteId:id(6)}})).status,400);
  const r=await call(body);assert.equal(r.status,200);assert.deepEqual(await r.json(),{status:'ready',scope,routes:[{id:id(6),name:'source',vehicleLabel:'Truck'}],hasMore:false,nextAfter:null});
 });
 assert.equal(calls.length,1);assert.match(calls[0][0],/gps_routine_company_copy_v1/);assert.deepEqual(calls[0][1].slice(0,6),[id(1),id(2),scope.vehicleId,scope.periodId,scope.scopeId,scope.kind]);
});
test('M96 preview/copy require explicit source and checksum and project only validated geometry',async()=>{
 const q=async(sql,args)=>{const d=JSON.parse(args[6]);return {rows:[{result:d.action==='company-preview'?{status:'ready',scope,sourceRouteId:d.sourceRouteId,name:'source',alignment:shape,shapeChecksum:checksum,private:'omit'}:{status:'ready',scope,savedRoute:{id:id(7),name:d.name,alignment:shape,private:'omit'}}}]};};
 await serve(createOwnerPositionHistory(q,true,true,()=>true,true,true),async call=>{
  const a=await call({scope,details:{action:'company-preview',sourceRouteId:id(6)}});assert.equal(a.status,200);assert.deepEqual(await a.json(),{status:'ready',scope,sourceRouteId:id(6),name:'source',alignment:shape,shapeChecksum:checksum});
  assert.equal((await call({scope,details:{action:'company-copy',sourceRouteId:id(6),name:'new',shapeChecksum:'bad'}})).status,400);
  const b=await call({scope,details:{action:'company-copy',sourceRouteId:id(6),name:'new',shapeChecksum:checksum}});assert.equal(b.status,200);assert.deepEqual(await b.json(),{status:'ready',scope,savedRoute:{id:id(7),name:'new',alignment:shape}});
 });
});
