import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';

type EnrollmentScope={kind:"PERSONAL"|"COMPANY"|"PERSONAL_GUEST";vehicle:string;scope:string;period:string;fleetUse:string|null};
type WebIdentity={verify(header:string|undefined):Promise<{kind:string;subject?:string;sessionId?:string}>};
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const secret=/^[A-Za-z0-9_-]{43}$/;
const is=(x:unknown,re:RegExp):x is string=>typeof x==="string"&&re.test(x);
const exact=(p:Record<string,unknown>,...keys:string[])=>Object.keys(p).length===keys.length&&keys.every(k=>Object.hasOwn(p,k));
type Action='verify'|'rotate';
export type DurableDeviceStore={
 /** A GPS pilot may only verify its already-linked handset. */
 credentialOnly?:true;
 list(subject:string,session:string):Promise<unknown[]|null>;
 revoke(subject:string,session:string,device:string):Promise<boolean>;
 credential(device:string,digest:string,action:Action,next:string|null):Promise<Date|null>;
 enrollment?:{
   pilotAvailable?(subject:string,scope:EnrollmentScope):boolean;
   companyScoped?:boolean;
   personalGuestScoped?:boolean;
   issue(subject:string,session:string,scope:EnrollmentScope,attempt:string,proof:string):Promise<boolean>;
   status(subject:string,session:string,attempt:string):Promise<string|null>;
   claim(attempt:string,proof:string,device:string,digest:string):Promise<boolean>;
 };
};
const token=/^sccad1\.([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.([A-Za-z0-9_-]{43})$/;
const prefix='/api/b09/durable-device/';
export async function handleDurableDevice(req:IncomingMessage,res:ServerResponse,store:DurableDeviceStore|undefined,
 body:(req:IncomingMessage)=>Promise<Record<string,unknown>|null>,identity?:WebIdentity):Promise<boolean>{
 const path=req.url?.split('?')[0]??'/';
 if(!path.startsWith(prefix))return false;
 const send=(status:number,data:Record<string,unknown>)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 const action=path.slice(prefix.length);
 if(store.credentialOnly&&action!=='verify')return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(404,{status:'invalid'});
 if(action==='revoke'||action==='devices'){
  try{
   const who=await identity?.verify(req.headers.authorization);
   if(!who||who.kind==='unavailable')return send(503,{status:'unavailable'});
   if(who.kind!=='verified'||!is(who.subject,uuid)||!is(who.sessionId,uuid))return send(401,{status:'denied'});
   const p=await body(req);
   if(action==='devices'){
    if(!p||!exact(p))return send(400,{status:'invalid'});
    const items=await store.list(who.subject,who.sessionId);
    return items?send(200,{status:'ready',devices:items}):send(404,{status:'unavailable'});
   }
   if(!p||!exact(p,'device')||!is(p.device,uuid))return send(400,{status:'invalid'});
   return await store.revoke(who.subject,who.sessionId,p.device as string)?send(200,{status:'revoked'}):send(404,{status:'unavailable'});
  }catch{return send(503,{status:'unavailable'});}
 }
 if(action==='pilot-available'){
  if(!store.enrollment?.pilotAvailable)return send(404,{status:'unavailable'});
  try{
   const who=await identity?.verify(req.headers.authorization);
   if(who?.kind!=='verified'||!is(who.subject,uuid)||!is(who.sessionId,uuid))return send(401,{status:'denied'});
   const p=await body(req);
   if(!p||!exact(p,'vehicle','scope','period')||!is(p.vehicle,uuid)||!is(p.scope,uuid)||!is(p.period,uuid))return send(400,{status:'invalid'});
   return store.enrollment.pilotAvailable(who.subject,{kind:'PERSONAL',vehicle:p.vehicle,scope:p.scope,period:p.period,fleetUse:null})
     ?send(200,{status:'ready'}):send(404,{status:'unavailable'});
  }catch{return send(503,{status:'unavailable'});}
 }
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
     (p.kind!=='PERSONAL'&&(p.kind!=='COMPANY'||enrollment.companyScoped!==true)&&(p.kind!=='PERSONAL_GUEST'||enrollment.personalGuestScoped!==true))||p.fleetUse!==null)return send(400,{status:'invalid'});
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

// Release adapter: no single test account, VIN, organization, host or attended time window.
// Mount only behind a deployment-owned gate, with a role granted only these five routines.
// This milestone cannot run alongside either previous location writer.
type DeviceQuery=(statement:string,bind:Array<string|null>)=>Promise<{rows:Array<{result:unknown}>}>;
export function createClosedGpsDurableDeviceStore(env:NodeJS.ProcessEnv,query:DeviceQuery):DurableDeviceStore|undefined{
 if(env.SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED!=='true'||env.SCC_B01_ANDROID_ENABLED==='true'||
    env.SCC_B09_OWNER_TRIAL_ENABLED==='true'||env.SCC_B09_ACCOUNT_ENROLL_ENABLED==='true')return;
 const piloting=env.SCC_DURABLE_ANDROID_PERSONAL_PILOT!==undefined&&env.SCC_DURABLE_ANDROID_PERSONAL_PILOT!=='off';
 const pilot=piloting?parsePersonalPilot(env.SCC_DURABLE_ANDROID_PERSONAL_PILOT??''):null;
 if(piloting&&(!pilot||['SCC_PERSONAL_PHONE_LOCATION_ENABLED','SCC_OWNER_VEHICLE_LOCATION_ENABLED',
    'SCC_B09_COMPANY_PHONE_LOCATION_ENABLED','SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED',
    'SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED','SCC_B09_PERSONAL_GUEST_ENROLLMENT_ENABLED'].some(k=>env[k]==='true')))return;
 const guestScoped=env.SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true'&&env.SCC_B09_PERSONAL_GUEST_ENROLLMENT_ENABLED==='true';
 const companyGrantScoped=env.SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED==='true'&&env.SCC_COMPANY_GRANT_GPS_ENABLED==='true'&&
   env.SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED==='true'&&env.SCC_B09_COMPANY_PHONE_LOCATION_ENABLED==='true';
 const first=async(statement:string,args:Array<string|null>)=>(await query(statement,args)).rows[0]?.result;
 const store:DurableDeviceStore={
   list:async(subject,session)=>{const items=await first('select scc.b09_durable_android_list($1::uuid,$2::uuid) as result',[subject,session]);return Array.isArray(items)?items:null;},
   revoke:async(subject,session,device)=>await first('select scc.b09_durable_android_revoke($1::uuid,$2::uuid,$3::uuid) as result',[subject,session,device])===true,
   async credential(device,digest,action,next){
    const expiry=await first('select scc.b09_durable_android_credential_route($1::uuid,$2::text,$3::text,$4::text) as result',[device,digest,action,next]);
    return expiry instanceof Date&&Number.isFinite(expiry.getTime())?expiry:null;
   },
   enrollment:{
    companyScoped:env.SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED==='true',personalGuestScoped:guestScoped,
    issue:async(subject,session,scope,attempt,proof)=>scope.kind==='PERSONAL_GUEST'?guestScoped&&await first('select scc.b09_personal_guest_issue_scope($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::text) as result',[subject,session,scope.vehicle,scope.scope,scope.period,attempt,proof])===true:scope.kind==='COMPANY'?
      env.SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED==='true'&&await first(companyGrantScoped?
        'select scc.b09_m72_company_driver_issue_scope($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::text) as result':
        'select scc.b09_company_driver_issue_scope($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::text) as result',
        [subject,session,scope.vehicle,scope.scope,scope.period,attempt,proof])===true:
      await first('select scc.b09_durable_android_issue_scope($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::uuid,$7::uuid,$8::uuid,$9::text) as result',
        [subject,session,scope.vehicle,scope.kind,scope.scope,scope.period,scope.fleetUse,attempt,proof])===true,
    status:async(subject,session,attempt)=>{
      const state=companyGrantScoped?await first('select scc.b09_m72_android_enrollment_status($1::uuid,$2::uuid,$3::uuid,$4::boolean) as result',[subject,session,attempt,String(guestScoped)]):
        await first(guestScoped?'select scc.b09_guest_aware_enrollment_status($1::uuid,$2::uuid,$3::uuid) as result':'select scc.b09_durable_android_enrollment_status($1::uuid,$2::uuid,$3::uuid) as result',[subject,session,attempt]);
      return typeof state==='string'?state:null;
    },
    claim:async(attempt,proof,device,digest)=>
      (companyGrantScoped?await first('select scc.b09_m72_android_claim($1::uuid,$2::text,$3::uuid,$4::text,$5::boolean) as result',[attempt,proof,device,digest,String(guestScoped)]):
      await first(guestScoped?'select scc.b09_guest_aware_claim_route($1::uuid,$2::text,$3::uuid,$4::text) as result':'select scc.b09_durable_android_claim_route($1::uuid,$2::text,$3::uuid,$4::text) as result',[attempt,proof,device,digest]))===device
   }
 };
 return pilot?restrictToPersonalPilot(store,pilot):store;
}
type PersonalPilot={subject:string;vehicle:string;scope:string;period:string;expires:number};
function parsePersonalPilot(raw:string):PersonalPilot|null{
 try{
  const p=JSON.parse(raw) as Record<string,unknown>;
  if(!p||typeof p!=='object'||!exact(p,'subject','vehicle','scope','period','validUntil')||
    !is(p.subject,uuid)||!is(p.vehicle,uuid)||!is(p.scope,uuid)||!is(p.period,uuid)||typeof p.validUntil!=='string')return null;
  const expires=Date.parse(p.validUntil),now=Date.now();
  if(!Number.isFinite(expires)||new Date(expires).toISOString()!==p.validUntil||expires<=now||expires>now+90*60_000)return null;
  return {subject:p.subject,vehicle:p.vehicle,scope:p.scope,period:p.period,expires};
 }catch{return null;}
}
function restrictToPersonalPilot(store:DurableDeviceStore,p:PersonalPilot):DurableDeviceStore{
 const real=store.enrollment!;
 let pending:{attempt:string;expires:number}|null=null, device:string|null=null, busy=false;
 const active=()=>Date.now()<p.expires;
 const owner=(subject:string)=>active()&&subject===p.subject;
 const allowed=(subject:string,s:EnrollmentScope)=>owner(subject)&&s.kind==='PERSONAL'&&s.fleetUse===null&&
    s.vehicle===p.vehicle&&s.scope===p.scope&&s.period===p.period;
 const issued=(attempt:string)=>active()&&pending?.attempt===attempt&&Date.now()<pending.expires;
 return {
  list:async(subject,session)=>owner(subject)?store.list(subject,session):null,
  revoke:async(subject,session,id)=>owner(subject)&&id===device&&await store.revoke(subject,session,id),
  credential:async(id,digest,action,next)=>active()&&device===id?store.credential(id,digest,action,next):null,
  enrollment:{
   pilotAvailable:allowed,
   async issue(subject,session,s,attempt,proof){
    if(!allowed(subject,s)||busy||device)return false;
    busy=true;
    try{
     const existing=await store.list(subject,session);
     if(!active()||!existing||existing.length!==0)return false;
     if(!await real.issue(subject,session,s,attempt,proof))return false;
     pending={attempt,expires:Math.min(p.expires,Date.now()+120_000)};
     return true;
    }finally{busy=false;}
   },
   async status(subject,session,attempt){return owner(subject)&&issued(attempt)?real.status(subject,session,attempt):null;},
   async claim(attempt,idProof,id,digest){
    if(!issued(attempt)||busy||device)return false;
    busy=true;
    try{
     if(!await real.claim(attempt,idProof,id,digest))return false;
     device=id;
     return true;
    }finally{busy=false;}
   }
  }
 };
}
