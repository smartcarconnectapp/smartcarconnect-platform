import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash,randomBytes,randomUUID} from 'node:crypto';
const base='https://scc-b09-online-field-staging.onrender.com';
const pass=readFileSync(process.argv[2],'utf8').trim();
assert.match(pass,/^[a-f0-9]{64}$/);
const call=async(path,{method='POST',token,body}={})=>{
 const r=await fetch(base+path,{method,headers:{...(token?{Authorization:'Bearer '+token}:{}),...(body?{'Content-Type':'application/json'}:{})},body:body?JSON.stringify(body):undefined,redirect:'error',signal:AbortSignal.timeout(11000)});
 const x=await r.json();return [r.status,x];
};
const api=key=>'/api/b01/android/'+key;
const op=(path,options={})=>call('/operator/'+path,{...options,token:pass});
const status=async()=>{const [code,x]=await op('status',{method:'GET'});assert.equal(code,200);return x;};
async function until(predicate){
 const end=Date.now()+26000;
 do{const x=await status();if(predicate(x))return x;await new Promise(r=>setTimeout(r,800));}while(Date.now()<end);
 throw Error('operator readback timed out');
}
function equalCode(pair,expected,label){if(pair[0]!==expected)throw Error(label+' unexpected HTTP '+pair[0]);return pair[1];}
let armed=false;
try{
 equalCode(await call(api('ingest'),{body:{}}),404,'closed ingest');
 equalCode(await call('/operator/status',{method:'GET'}),404,'unauthorized operator');
 equalCode(await op('arm'),202,'arm');armed=true;
 await until(x=>x.phase==='ready');
 const {ticket}=equalCode(await op('ticket'),200,'ticket issue');
 assert.ok(typeof ticket==='string'&&/^b01p\./.test(ticket));
 equalCode(await op('ticket'),404,'ticket pickup repeat');
 const [,source,assignment]=ticket.split('.');
 const secret=randomBytes(32).toString('base64url');
 const deviceDigest=createHash('sha256').update(JSON.stringify(['scc-b01-v1','device',source,assignment,secret])).digest('hex');
 const body={ticket,deviceDigest,acceptWorkLocationConsent:true};
 equalCode(await call('/fixture/pair',{body}),200,'pair');
 equalCode(await call('/fixture/pair',{body}),409,'pair replay');
 const token=['b01d',source,assignment,secret].join('.'),sessionId=randomUUID(),fix={sessionId,eventId:randomUUID(),occurredAt:new Date().toISOString(),latitude:0.5,longitude:0.7,accuracyMeters:8};
 equalCode(await call(api('ingest'),{body:fix}),401,'anonymous ingest');
 equalCode(await call(api('ingest'),{token,body:fix}),403,'inactive ingest');
 const start=equalCode(await call(api('start'),{token,body:{sessionId,permission:true,consent:true,controlRevision:1}}),200,'start');
 assert.equal(start.intervalSeconds,300);
 fix.occurredAt=new Date().toISOString();
 const submit=()=>call(api('ingest'),{token,body:fix});
 assert.equal(equalCode(await submit(),200,'ingest').replayed,false);
 assert.equal(equalCode(await submit(),200,'duplicate').replayed,true);
 equalCode(await call(api('stop'),{token,body:{sessionId,controlRevision:2}}),200,'stop');
 fix.eventId=randomUUID();
 equalCode(await call(api('ingest'),{token,body:fix}),403,'post-stop ingest');
 const reading=await until(x=>x.latest?.stored===1&&x.latest?.state==='inactive');
 assert.equal(reading.latest.stored,1);
 equalCode(await call(api('withdraw'),{token,body:{sessionId,controlRevision:3}}),200,'withdraw');
 await until(x=>x.latest?.stored===1&&x.latest?.visible===0);
 console.log('B09_ONLINE_SYNTHETIC_PASS authorized_pair once 300s dedupe stop withdraw');
}finally{
 if(armed){
  equalCode(await op('close'),202,'close');
  await until(x=>x.phase==='closed'&&x.clean===true);
  equalCode(await call(api('ingest'),{body:{}}),404,'closed after purge');
  console.log('B09_ONLINE_FIELD_PURGE_PASS');
 }
}
