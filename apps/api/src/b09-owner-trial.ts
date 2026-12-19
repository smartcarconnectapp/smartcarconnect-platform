import {createHash,randomBytes,randomUUID} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {open} from 'node:fs/promises';
import {isAbsolute} from 'node:path';
import type {Identity} from './identity.js';
import type {B01Store} from './b01-android.js';
type Body=Record<string,unknown>;
type Query=(text:string,values:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const states=['ready','invalid','denied','conflict','unavailable','expired','revoked','consent_required'] as const;
type Result=Body&{status:(typeof states)[number]};
const run=async(q:Query,sql:string,args:unknown[]):Promise<Result>=>{
 try{const r=(await q(sql,args)).rows[0]?.result as Result|undefined;
  return r&&states.includes(r.status)?r:{status:'unavailable'};
 }catch{return {status:'unavailable'};}
};
// A test artifact is served only after the exact current viewer scope is verified.
export const loadTrialApk=async(env:NodeJS.ProcessEnv=process.env):Promise<Buffer|null>=>{
 const path=env.SCC_B09_OWNER_TRIAL_APK_PATH;
 const digest=env.SCC_B09_OWNER_TRIAL_APK_SHA256;
 const maxBytes=25*1024*1024;
 if(!path||!isAbsolute(path)||!digest||!/^[a-f0-9]{64}$/.test(digest))return null;
 try {
  const file=await open(path,'r');
  try {
   const info=await file.stat();
   if(!info.isFile()||info.size<4||info.size>maxBytes)return null;
   // A bounded read avoids unbounded allocation if the file changes while being read.
   const buffer=Buffer.alloc(info.size);
   let offset=0;
   while(offset<buffer.length){
    const step=await file.read(buffer,offset,buffer.length-offset,offset);
    if(!step.bytesRead)return null;
    offset+=step.bytesRead;
   }
   if((await file.stat()).size!==buffer.length
    ||buffer.readUInt32BE(0)!==0x504b0304
    ||createHash('sha256').update(buffer).digest('hex')!==digest)return null;
   return buffer;
  }finally{await file.close();}
 }catch{return null;}
};
export const createB09OwnerTrial=(q:Query,env:NodeJS.ProcessEnv=process.env)=>{
 const configured=env.SCC_B09_OWNER_COORD_TRIAL_ID;
 const canShare=(trial:string)=>typeof configured==='string'&&uuid.test(configured)&&trial===configured;
 const driverInstall=env.SCC_B09_DRIVER_INSTALL_ENABLED==='true';
 let artifact:Promise<Buffer|null>|undefined;
 return {
 canShare,driverInstall,
 apk:()=>artifact??=loadTrialApk(),
 account:(...args:(string|null)[])=>run(q,
 'SELECT scc.b09_trial_account($1::text,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::text) AS result',args),
 work:{
  enrollment:async()=>({status:'denied'} as const),
  work:(phone,trial,proof,action,body)=>action==='verify'||canShare(trial)
   ?run(q,
    'SELECT scc.b09_trial_work($1::uuid,$2::uuid,$3::text,$4::text,$5::jsonb) AS result',
     [phone,trial,proof,action,JSON.stringify(body)]) : Promise.resolve({status:'denied'} as const)
 } satisfies B01Store,
 };
};
export type B09OwnerTrial=ReturnType<typeof createB09OwnerTrial>;
const prefix='/api/b09/owner-trial/';
const hash=(x:string)=>createHash('sha256').update(x).digest('hex');
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const part=/^[A-Za-z0-9_-]{43}$/;
const hex=/^[a-f0-9]{64}$/;
const is=(x:unknown,r:RegExp):x is string=>typeof x==='string'&&r.test(x);
const exact=(x:Body,...keys:string[])=>Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const status={ready:200,invalid:400,denied:403,conflict:409,unavailable:503,expired:403,revoked:403,consent_required:403};
export async function handleB09OwnerTrial(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:B09OwnerTrial|undefined,read:(r:IncomingMessage)=>Promise<Body|null>,installOnlyAppLinks=false){
 const path=req.url??'';
 if(path==='/.well-known/assetlinks.json'||path==='/b09/owner-return'||path==='/b09/owner-open'){
  if((!service&&!(installOnlyAppLinks&&path==='/.well-known/assetlinks.json'))||req.method!=='GET')return false;
  res.setHeader('Cache-Control','no-store');
  res.setHeader('X-Content-Type-Options','nosniff');
  res.setHeader('Referrer-Policy','no-referrer');
  if(path==='/b09/owner-return'){
   res.writeHead(200,{'Content-Type':'text/plain; charset=utf-8','Content-Security-Policy':"default-src 'none'"});
   res.end('Open this link on the Android test phone with SmartCarConnect Owner Trial installed.');
  }else if(path==='/b09/owner-open'){
   // If Android has not assigned the verified link to the companion, the
   // browser remains the entry point. Never start work or issue tokens here.
   res.writeHead(200,{'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; base-uri 'none'; frame-ancestors 'none'"});
   res.end('<!doctype html><html lang="th"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>SmartCarConnect</title><main><h1>ยังเปิดตัวส่งตำแหน่งไม่ได้</h1><p>กลับไปที่ SmartCarConnect เพื่อติดตั้งตัวส่งตำแหน่ง หรือตรวจการเปิดลิงก์ที่รองรับใน Android</p><p><a href="https://smartcarconnect-platform.vercel.app/">กลับไป SmartCarConnect DEV</a></p></main></html>');
  }else{
   res.writeHead(200,{'Content-Type':'application/json; charset=utf-8'});
   res.end(JSON.stringify([{relation:['delegate_permission/common.handle_all_urls'],target:{
    namespace:'android_app',package_name:'app.smartcarconnect.b09ownertrial',
    sha256_cert_fingerprints:['FC:56:E0:16:F5:18:85:50:F0:2D:A3:EB:7E:42:F6:B6:56:C6:87:04:DB:3E:7A:D8:F7:DA:25:E6:1E:F5:59:98']}}]));
  }
  return true;
 }
 if(!path.startsWith(prefix))return false;
 const send=(code:number,body:Body)=>{res.writeHead(code,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(body));return true;};
 if(!service)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 const action=path.slice(prefix.length);
 if(!['vehicles','authorize','redeem','claim','status','latest','apk','switch'].includes(action))return send(404,{status:'unavailable'});
 try{
 const b=await read(req);if(!b)return send(400,{status:'invalid'});
 const reply=(r:Result,values:Body={})=>send(status[r.status],{status:r.status,...(r.status==='ready'?values:{})});
 if(action==='claim'){
   if(!exact(b,'trialId','attemptId','verifier','deviceDigest')||!is(b.trialId,uuid)||!is(b.attemptId,uuid)
     ||!is(b.verifier,part)||!is(b.deviceDigest,hex))return send(400,{status:'invalid'});
   const r=await service.account('claim',null,null,b.trialId,b.attemptId,null,hash(b.verifier),b.deviceDigest);
   return reply(r,{validUntil:r.validUntil});
 }
 if(action==='redeem'){
   if(!exact(b,'grant','verifier','deviceDigest')||typeof b.grant!=='string'||b.grant.length>126||!is(b.verifier,part)||!is(b.deviceDigest,hex))return send(400,{status:'invalid'});
   const [tag,p,t,secret,...rest]=b.grant.split('.');
   if(tag!=='b09g'||!is(p,uuid)||!is(t,uuid)||!is(secret,part)||rest.length)return send(400,{status:'invalid'});
   const r=await service.account('redeem',null,null,t,p,hash(secret),hash(b.verifier),b.deviceDigest);
   return reply(r,{validUntil:r.validUntil});
 }
 const user=await identity?.verify(req.headers.authorization);
 if(!user||user.kind==='unavailable')return send(503,{status:'unavailable'});
 if(user.kind!=='verified')return send(401,{status:'denied'});
 if(action==='vehicles'){
   if(!exact(b))return send(400,{status:'invalid'});
   const r=await service.account('vehicles',user.subject,user.sessionId,null,null,null,null,null);
   return reply(r,{vehicles:r.vehicles});
 }
 if(!is(b.trialId,uuid))return send(400,{status:'invalid'});
 if(action==='switch'){
   if(!service.canShare(b.trialId))return send(403,{status:'denied'});
   if(!exact(b,'trialId','requestId','enabled')||!is(b.requestId,uuid)||typeof b.enabled!=='boolean')return send(400,{status:'invalid'});
   const r=await service.account(b.enabled?'switch_on':'switch_off',user.subject,user.sessionId,b.trialId,b.requestId,null,null,null);
   return reply(r);
 }
 if(action==='status'||action==='latest'||action==='apk'){
   if(!exact(b,'trialId'))return send(400,{status:'invalid'});
   const r=await service.account(action==='latest'?'latest':'status',user.subject,user.sessionId,b.trialId,null,null,null,null);
   if(r.status!=='ready')return reply(r);
   // The closed vehicle card needs control state, not a point or install artifact.
   if(action==='status')return reply(r,{sharingState:r.sharingState,deliveryHealth:r.deliveryHealth,
    switchOffPending:r.switchOffPending,phoneLinked:r.phoneLinked,viewerRole:r.viewerRole,
    canControl:r.canControl===true,pairingOnly:!service.canShare(b.trialId),
    ...(r.viewerRole==='DRIVER'&&r.canControl===true&&service.driverInstall?{apkAvailable:!!(await service.apk?.())}:{})});
   if(action==='apk'&&(r.canControl!==true||r.viewerRole==='DRIVER'&&!service.driverInstall))return send(403,{status:'denied'});
   const apk=r.canControl===true?await service.apk?.():null;
   if(action==='latest')return reply(r,{latest:r.locationRestricted===true?null:r.latest,...(r.locationRestricted===true?{locationRestricted:true}:{}),sharingState:r.sharingState,deliveryHealth:r.deliveryHealth,switchOffPending:r.switchOffPending,phoneLinked:r.phoneLinked,viewerRole:r.viewerRole,canControl:r.canControl===true,pairingOnly:!service.canShare(b.trialId),apkAvailable:!!apk});
   if(!apk)return send(404,{status:'unavailable'});
   res.writeHead(200,{'Content-Type':'application/vnd.android.package-archive','Content-Disposition':'attachment; filename="SmartCarConnect-GPS-DEV.apk"',
    'Content-Length':apk.length,'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'});
   res.end(apk);
   return true;
 }
 if(exact(b,'trialId','deviceChallenge','confirmPhone','attemptId')){
   if(!is(b.attemptId,uuid)||!is(b.deviceChallenge,hex)||b.confirmPhone!==true)return send(400,{status:'invalid'});
   const reserved=hash(randomBytes(32).toString('base64url'));
   const r=await service.account('issue_one_tap',user.subject,user.sessionId,b.trialId,b.attemptId,reserved,b.deviceChallenge,null);
   return reply(r,{validUntil:r.validUntil});
 }
 if(!exact(b,'trialId','deviceChallenge','confirmPhone')||!is(b.deviceChallenge,hex)||b.confirmPhone!==true)return send(400,{status:'invalid'});
 const phone=randomUUID(),secret=randomBytes(32).toString('base64url');
 const r=await service.account('issue',user.subject,user.sessionId,b.trialId,phone,hash(secret),b.deviceChallenge,null);
 return reply(r,{grant:['b09g',phone,b.trialId,secret].join('.'),validUntil:r.validUntil});
 }catch{return send(503,{status:'unavailable'});}
}
