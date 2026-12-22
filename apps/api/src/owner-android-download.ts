import {createHash} from 'node:crypto';
import type { HomeShareQuery } from './home-share-handoff.js';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {GarageAction,GarageResult,TransferResult} from './database.js';
import type {Identity} from './identity.js';
const path='/api/vehicles/android-app';
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const releases={
 rc3:{prefix:'SCC_ANDROID_RC3_B64_',filename:'SmartCarConnect-Android-0.1.0-rc3.apk',size:37272,parts:8,digest:'de6b733a156cc0fb166ee79d0916d6f5b5c88dc91b2ab1be06bc168cf862c1bf'},
 rc6:{prefix:'SCC_ANDROID_RC6_B64_',filename:'SmartCarConnect-Android-0.1.0-rc6.apk',size:41369,parts:8,digest:'09b5dd1fed950feea1949d2a55f314bbb835a5e79f46d9699de61d1133666363'},
 rc13:{prefix:'SCC_ANDROID_RC13_B64_',filename:'SmartCarConnect-Android-0.1.0-rc13.apk',size:49561,parts:10,digest:'efc3cb4f24407780274234fa05ce336b23c7f2ab08005f3a3ab13c2ba870a8e6'},
 rc14:{prefix:'SCC_ANDROID_RC14_B64_',filename:'SmartCarConnect-Android-0.1.0-rc14.apk',size:53657,parts:11,digest:'2deb614cc621040637368bdb4495e5a3b6310c286fe10e2aa04cf89fbfbd1f26'},
 rc15:{prefix:'SCC_ANDROID_RC15_B64_',filename:'SmartCarConnect-Android-0.1.0-rc15.apk',size:53655,parts:11,digest:'0865209a84e0162a266898139cf92a6befb1fb791220824bccd3cfb107769259'},
} as const;
const mime='application/vnd.android.package-archive';
type Scope={kind:'PERSONAL'|'COMPANY'|'PERSONAL_GUEST';vehicleId:string;periodId:string;scopeId:string};
type Garage=(subject:string,session:string,action:GarageAction,vehicle:string|null,details:unknown)=>Promise<GarageResult>;
type Fleet=(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;
export type InvitedAndroidVehicles=(subject:string,session:string)=>Promise<unknown>;
type CompanyGrantDownload=(subject:string,session:string,vehicle:string,period:string,organization:string)=>Promise<boolean>;
export function createAuthorizedCompanyAndroidDownload(query:HomeShareQuery|undefined,env:NodeJS.ProcessEnv=process.env):CompanyGrantDownload|undefined{
 if(!query||env.SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED!=='true'||env.SCC_COMPANY_GRANT_GPS_ENABLED!=='true'||
   env.SCC_B09_COMPANY_PHONE_LOCATION_ENABLED!=='true')return;
 return async(subject,session,vehicle,period,organization)=>(await query(
   'SELECT scc.b09_m72_company_grant_android_download($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result',
   [subject,session,vehicle,period,organization])).rows[0]?.result===true;
}
function invitationRows(value:unknown){
 return !Array.isArray(value)?null:value.flatMap(x=>{
  const r=record(x);return r&&isId(r.invitationId)&&isId(r.vehicleId)&&isId(r.periodId)&&typeof r.vehicle==='string'?
   [{invitationId:r.invitationId,vehicleId:r.vehicleId,periodId:r.periodId,vehicle:r.vehicle.slice(0,160)}]:[];
 });
}
const isId=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const record=(x:unknown):Record<string,unknown>|null=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Record<string,unknown>:null;

// Keep the signed binary server-side, outside Git, the static web build, and public storage.
export function readOwnerAndroidArtifact(env:NodeJS.ProcessEnv):Buffer|undefined{
 if(env.SCC_OWNER_ANDROID_DOWNLOAD_ENABLED!=='true'||!['dev','production'].includes(env.SCC_ENV??''))return;
 const selected=env.SCC_ANDROID_DOWNLOAD_RELEASE??'rc3';
 if(selected!=='rc3'&&selected!=='rc6'&&selected!=='rc13'&&selected!=='rc14'&&selected!=='rc15')return;
 const release=releases[selected];
 const parts=Array.from({length:release.parts},(_,i)=>env[release.prefix+(i+1)]??'');
 if(parts.some(p=>!p||p.length>7000||!/^[A-Za-z0-9+/]+={0,2}$/.test(p)))return;
 const raw=parts.join('');
 if(raw.length!==4*Math.ceil(release.size/3))return;
 const apk=Buffer.from(raw,'base64');
 if(apk.length===release.size&&apk.toString('base64')===raw&&createHash('sha256').update(apk).digest('hex')===release.digest)return apk;
}
function previousUuid(id:string):string|null {
 const n=BigInt('0x'+id.replaceAll('-',''));if(n===0n)return null;
 return (n-1n).toString(16).padStart(32,'0').replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/,'$1-$2-$3-$4-$5');
}
export async function canDownloadAndroid(garage:Garage|undefined,fleet:Fleet|undefined,subject:string,session:string,s:Scope,invited?:InvitedAndroidVehicles,companyGrant?:CompanyGrantDownload):Promise<boolean>{
 if(s.kind==='PERSONAL_GUEST'){
  const rows=invitationRows(await invited?.(subject,session));
  return rows?.some(x=>x.invitationId===s.scopeId&&x.vehicleId===s.vehicleId&&x.periodId===s.periodId)===true;
 }
 if(s.kind==='PERSONAL'){
  const r=await garage?.(subject,session,'list',null,null);
  return r?.status==='ready'&&r.garageId===s.scopeId&&r.vehicles.some(v=>{
   const c=record(v);return c?.id===s.vehicleId&&c.periodId===s.periodId&&c.status==='ACTIVE';
  });
 }
 if(await companyGrant?.(subject,session,s.vehicleId,s.periodId,s.scopeId))return true;
 // The existing live fleet policy checks role/revocation and current ownership. A cursor
 // just below the requested UUID avoids scanning large fleets; a linked private car
 // can be used by an assigned driver, but only its real owner can use an owner path for it.
 const r=await fleet?.(subject,session,{action:'vehicles',organizationId:s.scopeId,after:previousUuid(s.vehicleId)});
 return r?.status==='ready'&&(r.role==='OWNER'||r.role==='DRIVER')&&Array.isArray(r.vehicles)&&r.vehicles.some(v=>{
  const c=record(v);return c?.id===s.vehicleId&&c.periodId===s.periodId&&(r.role==='DRIVER'||!Object.hasOwn(c,'fleetUseId')||c.vehicleOwner===true);
 });
}
export async function handleOwnerAndroidDownload(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 garage:Garage|undefined,fleet:Fleet|undefined,apk:Buffer|undefined,body:(req:IncomingMessage)=>Promise<Record<string,unknown>|null>,invited?:InvitedAndroidVehicles,companyGrantQuery?:HomeShareQuery){
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('Vary','Authorization');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,status:string)=>{res.writeHead(code,{'Content-Type':'application/json'});res.end(JSON.stringify({status}));return true;};
 if(!apk||req.url!==path)return send(404,'unavailable');
 if(req.method!=='POST')return send(405,'invalid');
 try{
  const who=await identity?.verify(req.headers.authorization);
  if(!who||who.kind==='unavailable')return send(503,'unavailable');
  if(who.kind!=='verified'||!isId(who.subject)||!isId(who.sessionId))return send(401,'denied');
  const p=await body(req);
  if(p?.action==='list-invited'&&Object.keys(p).length===1){
   const vehicles=invitationRows(await invited?.(who.subject,who.sessionId));
   if(!vehicles)return send(503,'unavailable');
   res.writeHead(200,{'Content-Type':'application/json'});res.end(JSON.stringify({status:'ready',vehicles}));return true;
  }
  if(!p||Object.keys(p).length!==5||(p.action!=='check'&&p.action!=='download')||
    (p.kind!=='PERSONAL'&&p.kind!=='COMPANY'&&p.kind!=='PERSONAL_GUEST')||!isId(p.vehicleId)||!isId(p.periodId)||!isId(p.scopeId))return send(400,'invalid');
  const release=(Object.keys(releases) as Array<keyof typeof releases>).find(k=>releases[k].size===apk.length);
  const companyGrant=(release==='rc14'||release==='rc15')?createAuthorizedCompanyAndroidDownload(companyGrantQuery):undefined;
  if(!await canDownloadAndroid(garage,fleet,who.subject,who.sessionId,p as Scope,invited,companyGrant))return send(403,'denied');
  if(!release)return send(404,'unavailable');
  if(p.action==='check'){
   if(release!=='rc13'&&release!=='rc14'&&release!=='rc15')return send(200,'ready');
   res.writeHead(200,{'Content-Type':'application/json'});res.end(JSON.stringify({status:'ready',release}));return true;
  }
  const filename=releases[release].filename;
  res.writeHead(200,{'Content-Type':mime,'Content-Disposition':'attachment; filename="'+filename+'"','Content-Length':apk.length});
  res.end(apk);return true;
 }catch{return send(503,'unavailable');}
}
