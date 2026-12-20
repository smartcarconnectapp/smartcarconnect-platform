import test from 'node:test';
import {createApi} from '../dist/server.js';
import assert from 'node:assert/strict';
import {createCompanyDriverLocation,handleCompanyDriverLocation} from '../dist/company-driver-location.js';
const ids=Array.from({length:5},(_,i)=>'00000000-0000-0000-0000-'+String(i+1).padStart(12,'0'));
const [subject,session,vehicleId,periodId,scopeId]=ids;
const body={vehicleId,periodId,scopeId};
const verified={verify:async()=>({kind:'verified',subject,sessionId:session})};
async function call({identity=verified,store,data=body,url='/api/vehicles/company-driver-location/status',method='POST'}={}){
 const res={writeHead(n,h){this.code=n;this.headers=h;},end(payload){this.payload=JSON.parse(payload);}};
 const handled=await handleCompanyDriverLocation({url,method,headers:{authorization:'Bearer fixture'}},res,identity,store,async()=>data);
 return {handled,...res};
}
test('company driver status is closed without adapter; authorizes only verified identity with exact vehicle scope',async()=>{
 const records=[];
 const store=createCompanyDriverLocation(async(sql,params)=>{records.push({sql,params});return {rows:[{result:{status:'ready',view:'driver',sharingState:'stopped'}}]};});
 assert.equal((await call()).code,404);
 assert.equal((await call({store,identity:{verify:async()=>({kind:'denied'})}})).code,401);
 assert.equal((await call({store,data:{...body,subject}})).code,400);
 assert.equal((await call({store,data:{...body,assignmentId:null}})).code,400);
 assert.equal((await call({store,url:'/api/vehicles/company-driver-location/status?share=1'})).code,404);
 assert.equal(records.length,0);
 assert.equal((await call({store})).code,200);
 assert.deepEqual(records[0].params,ids);
 assert.match(records[0].sql,/\bb09_company_driver_location_for_vehicle\(/);
});
test('company driver status never forwards raw coordinates, owner state or internal authorization data',async()=>{
 const result=await call({store:async()=>({status:'ready',view:'driver',sharingState:'sharing',latitude:1,longitude:2,latestPoint:{latitude:1},internalToken:'hidden'})});
 assert.equal(result.code,200);
 assert.equal(result.headers['Cache-Control'],'private, no-store');
 assert.deepEqual(result.payload,{status:'ready',view:'driver',sharingState:'sharing'});
 assert.equal((await call({store:async()=>({status:'ready',view:'owner',sharingState:'sharing'})})).code,503);
 assert.deepEqual((await call({store:async()=>({status:'denied',latestPoint:{latitude:1}})})).payload,{status:'denied'});
});
test('the actual server returns 404 when the company driver status gate is closed',async()=>{
 const api=createApi({health:async()=>({status:'ready'})},'local',verified);
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 try{
  const r=await fetch('http://127.0.0.1:'+api.address().port+'/api/vehicles/company-driver-location/status',{method:'POST',headers:{Authorization:'Bearer fixture','Content-Type':'application/json'},body:JSON.stringify(body)});
  assert.equal(r.status,404);
  assert.deepEqual(await r.json(),{status:'unavailable'});
 }finally{await new Promise(resolve=>api.close(resolve));}
});
