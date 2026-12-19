import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {fileURLToPath} from 'node:url';
import {loadTrialApk} from './b09-owner-trial.js';

type Body=Record<string,unknown>;
type Scope={kind:'PERSONAL';scopeId:string;vehicleId:string;periodId:string}|
 {kind:'COMPANY';organizationId:string;vehicleId:string;periodId:string;fleetUseId?:string};
type Permit={subject:string;scope:Scope;expires:number};
type Query=(sql:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const route='/api/b09/owner-install/';
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const validId=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const record=(v:unknown):Body|null=>v!==null&&typeof v==='object'&&!Array.isArray(v)?v as Body:null;
const keys=(b:Body,names:string[])=>Object.keys(b).length===names.length&&names.every(n=>Object.hasOwn(b,n));
function getScope(v:unknown):Scope|null{
 const b=record(v);if(!b||!validId(b.vehicleId)||!validId(b.periodId))return null;
 const common={vehicleId:b.vehicleId,periodId:b.periodId};
 if(b.kind==='PERSONAL'&&keys(b,['kind','scopeId','vehicleId','periodId'])&&validId(b.scopeId))
  return {kind:'PERSONAL',scopeId:b.scopeId,...common};
 if(b.kind==='COMPANY'&&validId(b.organizationId)){
  const required=['kind','organizationId','vehicleId','periodId'];
  if(keys(b,required))return {kind:'COMPANY',organizationId:b.organizationId,...common};
  if(keys(b,[...required,'fleetUseId'])&&validId(b.fleetUseId))
   return {kind:'COMPANY',organizationId:b.organizationId,...common,fleetUseId:b.fleetUseId};
 }
 return null;
}
function same(a:Scope,b:Scope):boolean{
 if(a.vehicleId!==b.vehicleId||a.periodId!==b.periodId)return false;
 if(a.kind==='PERSONAL'&&b.kind==='PERSONAL')return a.scopeId===b.scopeId;
 return a.kind==='COMPANY'&&b.kind==='COMPANY'&&a.organizationId===b.organizationId&&a.fleetUseId===b.fleetUseId;
}
function configuredPermit(env:NodeJS.ProcessEnv, now:()=>number):Permit|null{
 if(env.SCC_ENV!=='dev'||env.SCC_B09_OWNER_INSTALL_ENABLED!=='true'||
    env.SCC_B09_OWNER_TRIAL_ENABLED==='true'||env.SCC_B01_ANDROID_ENABLED==='true'||env.SCC_B09_ACCOUNT_ENROLL_ENABLED==='true')return null;
 try{
  const b=record(JSON.parse(env.SCC_B09_OWNER_INSTALL_PERMIT??''));
  if(!b||!keys(b,['subject','scope','expiresAt'])||!validId(b.subject)||typeof b.expiresAt!=='string'||
    !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(b.expiresAt))return null;
  const expires=Date.parse(b.expiresAt),scope=getScope(b.scope);
  if(!scope||!Number.isFinite(expires)||expires<=now()||expires-now()>48*60*60*1000)return null;
  return {subject:b.subject,scope,expires};
 }catch{return null;}
}
// Fixed read paths only. They re-check the current live Phase 1 session and selected ownership scope.
// No new functions, grants, pilot rows, credentials or GPS reads/writes are needed.
async function existingAccess(q:Query,subject:string,session:string,scope:Scope):Promise<'allow'|'deny'|'unavailable'>{
 const result=scope.kind==='PERSONAL'?
  await q("SELECT scc.personal_garage($1::uuid,$2::uuid,'list'::text,NULL::uuid,NULL::jsonb) AS result",[subject,session]):
  await q("SELECT scc.a17_fleet($1::uuid,$2::uuid,$3::jsonb) AS result",[subject,session,JSON.stringify({action:'vehicles',organizationId:scope.organizationId,after:null})]);
 const b=record(result.rows[0]?.result);
 if(!b||b.status==='unavailable')return 'unavailable';
 if(b.status!=='ready'||!Array.isArray(b.vehicles))return 'deny';
 if(scope.kind==='PERSONAL'?b.garageId!==scope.scopeId:b.role!=='OWNER')return 'deny';
 const matching=b.vehicles.filter((raw:unknown)=>{
  const v=record(raw);
  return v?.id===scope.vehicleId&&v.periodId===scope.periodId&&(scope.kind==='PERSONAL'?v.status==='ACTIVE':v.status===undefined||v.status==='ACTIVE')&&
   (scope.kind==='PERSONAL'||(v.fleetUseId??undefined)===scope.fleetUseId);
 });
 return matching.length===1?'allow':'deny';
}
export function createB09OwnerInstall(env:NodeJS.ProcessEnv,q:Query,now:()=>number=Date.now){
 const permit=configuredPermit(env,now);
 if(!permit)return undefined;
 let file:Promise<Buffer|null>|undefined;
 return {
  active:()=>now()<permit.expires,
  apk:()=>file??=loadTrialApk({...env,SCC_B09_OWNER_TRIAL_APK_PATH:env.SCC_B09_OWNER_TRIAL_APK_PATH??
   fileURLToPath(new URL('../dev-artifacts/SmartCarConnect-B09-Web-DEV.apk',import.meta.url))}),
  check:async (subject:string,session:string,scope:Scope):Promise<'allow'|'deny'|'unavailable'>=>{
   if(now()>=permit.expires||subject!==permit.subject||!same(scope,permit.scope))return 'deny';
   return existingAccess(q,subject,session,scope);
  }
 };
}
export type B09OwnerInstall=NonNullable<ReturnType<typeof createB09OwnerInstall>>;
export async function handleB09OwnerInstall(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:B09OwnerInstall|undefined,read:(r:IncomingMessage)=>Promise<Body|null>){
 const path=req.url??'';
 if(!path.startsWith(route))return false;
 const send=(code:number,b:Body)=>{res.writeHead(code,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'});res.end(JSON.stringify(b));return true;};
 if(!service?.active())return send(404,{status:'unavailable'});
 const action=path.slice(route.length);
 if(action!=='status'&&action!=='apk')return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try {
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
  if(actor.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  const scope=b&&keys(b,['scope'])?getScope(b.scope):null;
  if(!scope)return send(400,{status:'invalid'});
  const result=await service.check(actor.subject,actor.sessionId,scope);
  if(result!=='allow')return send(result==='deny'?403:503,{status:result==='deny'?'denied':'unavailable'});
  const apk=await service.apk();
  if(!service.active())return send(404,{status:'unavailable'});
  if(action==='status')return send(200,{status:'ready',apkAvailable:!!apk});
  if(!apk)return send(404,{status:'unavailable'});
  res.writeHead(200,{'Content-Type':'application/vnd.android.package-archive','Content-Disposition':'attachment; filename="SmartCarConnect-GPS-DEV.apk"',
   'Content-Length':apk.length,'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'});
  res.end(apk);
  return true;
 }catch{return send(503,{status:'unavailable'});}
}
