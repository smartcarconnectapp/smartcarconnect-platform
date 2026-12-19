import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';

type EnrollmentScope={kind:"PERSONAL"|"COMPANY";vehicle:string;scope:string;period:string;fleetUse:string|null};
type WebIdentity={verify(header:string|undefined):Promise<{kind:string;subject?:string;sessionId?:string}>};
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const secret=/^[A-Za-z0-9_-]{43}$/;
const is=(x:unknown,re:RegExp):x is string=>typeof x==="string"&&re.test(x);
const exact=(p:Record<string,unknown>,...keys:string[])=>Object.keys(p).length===keys.length&&keys.every(k=>Object.hasOwn(p,k));
type Action='verify'|'rotate';
export type DurableDeviceStore={
 credential(device:string,digest:string,action:Action,next:string|null):Promise<Date|null>;
 enrollment?:{
   issue(subject:string,session:string,scope:EnrollmentScope,attempt:string,proof:string):Promise<boolean>;
   status(subject:string,session:string,attempt:string):Promise<string|null>;
   claim(attempt:string,proof:string,device:string,digest:string):Promise<boolean>;
 };
};
const token=/^sccad1\.([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.([A-Za-z0-9_-]{43})$/;
const prefix='/api/b09/durable-device/';
export async function handleDurableDevice(req:IncomingMessage,res:ServerResponse,store:DurableDeviceStore|undefined,
 body:(req:IncomingMessage)=>Promise<Record<string,unknown>|null>,identity?:WebIdentity):Promise<boolean>{
 const path=new URL(req.url??'/', 'http://localhost').pathname;
 if(!path.startsWith(prefix))return false;
 const send=(status:number,data:Record<string,unknown>)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data));return true;};
 if(!store)return send(404,{status:'unavailable'});
 const action=path.slice(prefix.length);
 if(req.method!=='POST')return send(404,{status:'invalid'});
 if(action==='issue'||action==='claim'||action==='enrollment-status'){
  const enrollment=store.enrollment;if(!enrollment)return send(404,{status:'unavailable'});
  try{
   const p=await body(req);if(!p||!is(p.attempt,uuid))return send(400,{status:'invalid'});
   if(action==='claim'){
    if(!exact(p,'attempt','verifier','device','deviceDigest')||!is(p.verifier,secret)||!is(p.device,uuid)||!is(p.deviceDigest,hex))return send(400,{status:'invalid'});
    const digest=createHash('sha256').update(p.verifier,'utf8').digest('hex');
    return await enrollment.claim(p.attempt,digest,p.device,p.deviceDigest)?send(200,{status:'ready'}):send(403,{status:'denied'});
   }
   const who=await identity?.verify(req.headers.authorization);
   if(!who||who.kind==='unavailable')return send(503,{status:'unavailable'});
   if(who.kind!=='verified'||!is(who.subject,uuid)||!is(who.sessionId,uuid))return send(401,{status:'denied'});
   if(action==='enrollment-status'){
    if(!exact(p,'attempt'))return send(400,{status:'invalid'});
    const status=await enrollment.status(who.subject,who.sessionId,p.attempt);
    return status==='pending'||status==='linked'||status==='expired'?send(200,{status}):send(404,{status:'unavailable'});
   }
   if(!exact(p,'attempt','vehicle','scope','period','kind','fleetUse','challenge')||
     !is(p.vehicle,uuid)||!is(p.scope,uuid)||!is(p.period,uuid)||!is(p.challenge,hex)||
     (p.kind!=='PERSONAL'&&p.kind!=='COMPANY')||(p.fleetUse!==null&&!is(p.fleetUse,uuid))||
     (p.kind==='PERSONAL'&&p.fleetUse!==null))return send(400,{status:'invalid'});
   const scope:EnrollmentScope={kind:p.kind,vehicle:p.vehicle,scope:p.scope,period:p.period,fleetUse:p.fleetUse};
   return await enrollment.issue(who.subject,who.sessionId,scope,p.attempt,p.challenge)?send(200,{status:'pending'}):send(403,{status:'denied'});
  }catch{return send(503,{status:'unavailable'});}
 }
 if(action!=='verify'&&action!=='rotate')return send(404,{status:'invalid'});
 const auth=req.headers.authorization;
 const match=typeof auth==='string'&&auth.startsWith('Bearer ')?token.exec(auth.slice(7)):null;
 if(!match)return send(401,{status:'denied'});
 const payload=await body(req);
 if(!payload||(action==='verify'?Object.keys(payload).length!==0:Object.keys(payload).length!==1||typeof payload.nextDigest!=='string'||!/^[a-f0-9]{64}$/.test(payload.nextDigest)))return send(400,{status:'invalid'});
 try{
   const digest=createHash('sha256').update(match[0],'utf8').digest('hex');
   const expiry=await store.credential(match[1]!,digest,action,action==='rotate'?payload.nextDigest as string:null);
   if(!expiry)return send(403,{status:'denied'});
   return send(200,{status:'ready',validUntil:expiry.toISOString()});
 }catch{return send(503,{status:'unavailable'});}
}

// Parameterized adapter; only wired by the explicit DEV switch. DB ACL remains closed
// until deployment uses a limited database entrypoint. No vehicle or capture access here.
type DeviceQuery=(statement:string,bind:Array<string|null>)=>Promise<{rows:Array<{result:unknown}>}>;
type AttendedEnrollment={subject:string;vehicle:string;scope:string;period:string;opensAt:number;closesAt:number};
export function parseAttendedEnrollment(raw:string|undefined):AttendedEnrollment|undefined{
 try{
  const p=JSON.parse(raw??'null') as Record<string,unknown>|null;
  if(!p||!exact(p,'subject','vehicle','scope','period','opensAt','closesAt')||
    !is(p.subject,uuid)||!is(p.vehicle,uuid)||!is(p.scope,uuid)||!is(p.period,uuid)||
    typeof p.opensAt!=='string'||typeof p.closesAt!=='string')return;
  const opensAt=Date.parse(p.opensAt),closesAt=Date.parse(p.closesAt);
  if(!Number.isFinite(opensAt)||!Number.isFinite(closesAt)||closesAt<=opensAt||closesAt-opensAt>90*60_000)return;
  return {subject:p.subject,vehicle:p.vehicle,scope:p.scope,period:p.period,opensAt,closesAt};
 }catch{return;}
}
export function createDurableDeviceStore(query:DeviceQuery,gate:AttendedEnrollment):DurableDeviceStore{
 const active=()=>Date.now()>=gate.opensAt&&Date.now()<gate.closesAt;
 const exactEnrollment=(subject:string,scope:EnrollmentScope)=>subject===gate.subject&&scope.kind==='PERSONAL'&&
   scope.vehicle===gate.vehicle&&scope.scope===gate.scope&&scope.period===gate.period&&scope.fleetUse===null;
 const first=async(statement:string,args:Array<string|null>)=>(await query(statement,args)).rows[0]?.result;
 return {async credential(device,digest,action,next){
   if(!active())return null;
   const expiry=await first('select scc.b09_durable_android_credential_route($1::uuid,$2::text,$3::text,$4::text) as result',[device,digest,action,next]);
   return expiry instanceof Date&&Number.isFinite(expiry.getTime())?expiry:null;
 },enrollment:{
   issue:async(subject:string,session:string,scope:EnrollmentScope,attempt:string,proof:string)=>
     active()&&exactEnrollment(subject,scope)&&await first('select scc.b09_durable_android_issue_scope($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::uuid,$7::uuid,$8::uuid,$9::text) as result',
       [subject,session,scope.vehicle,scope.kind,scope.scope,scope.period,scope.fleetUse,attempt,proof])===true,
   status:async(subject:string,session:string,attempt:string)=>{
     if(!active()||subject!==gate.subject)return null;
     const state=await first('select scc.b09_durable_android_enrollment_status($1::uuid,$2::uuid,$3::uuid) as result',[subject,session,attempt]);return typeof state==='string'?state:null;
   },
   claim:async(attempt:string,proof:string,device:string,digest:string)=>
     active()&&await first('select scc.b09_durable_android_claim_route($1::uuid,$2::text,$3::uuid,$4::text) as result',[attempt,proof,device,digest])===device
 }};
}
