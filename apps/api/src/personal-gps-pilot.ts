import type { PersonalPhoneLocationStore } from './personal-phone-location.js';
import type { DurableDeviceStore } from './b09-durable-device.js';
import type { OwnerVehicleLocation } from './owner-vehicle-location.js';
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const fields=['subject','device','vehicleId','periodId','scopeId','validUntil'] as const;
type Pilot={subject:string;device:string;vehicleId:string;periodId:string;scopeId:string;expires:number};
const denied={status:'denied'};
/** Only the explicit off value retires a configured pilot; malformed values still fail closed. */
export function personalGpsPilotRequested(env:NodeJS.ProcessEnv):boolean{
 const raw=env.SCC_PERSONAL_GPS_PILOT,mode=env.SCC_PERSONAL_GPS_PILOT_MODE;
 return (raw!==undefined&&raw!=='off')||Boolean(mode&&mode!=='off');
}
export function parsePersonalGpsPilot(env:NodeJS.ProcessEnv,now=Date.now()):Pilot|null {
 const raw=env.SCC_PERSONAL_GPS_PILOT;
 const mode=env.SCC_PERSONAL_GPS_PILOT_MODE;
 if(mode&&mode!=='position')return null;
 if(mode==='position'&&(env.SCC_OWNER_ROUTE_WATCH_ENABLED==='true'||env.SCC_OWNER_ROUTE_PUSH_ENABLED==='true'))return null;
 if(!raw||['SCC_PERSONAL_PHONE_LOCATION_ENABLED','SCC_OWNER_VEHICLE_LOCATION_ENABLED',
  'SCC_B01_ANDROID_ENABLED','SCC_B02_VISIBILITY_ENABLED','SCC_B09_OWNER_TRIAL_ENABLED','SCC_B09_ACCOUNT_ENROLL_ENABLED',
  'SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED','SCC_B09_COMPANY_PHONE_LOCATION_ENABLED',
  'SCC_B09_COMPANY_OWNER_LOCATION_ENABLED','SCC_B09_COMPANY_DRIVER_STATUS_ENABLED',
  'SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED'].some(k=>env[k]==='true'))return null;
 try{
  const p=JSON.parse(raw);
  if(!p||typeof p!=='object'||Object.keys(p).length!==fields.length||
    fields.some(k=>typeof p[k]!=='string'||(k!=='validUntil'&&!uuid.test(p[k]))))return null;
  const expires=Date.parse(p.validUntil);
  if(!Number.isFinite(expires)||new Date(expires).toISOString()!==p.validUntil||expires<=now||expires>now+25*60_000)return null;
  return {subject:p.subject,device:p.device,vehicleId:p.vehicleId,periodId:p.periodId,scopeId:p.scopeId,expires};
 }catch{return null;}
}
export function personalGpsPilotCredentialStore(p:Pilot,verify:(device:string,digest:string)=>Promise<unknown>,clock=Date.now):DurableDeviceStore{
 return {
  credentialOnly:true,
  list:async()=>null,
  revoke:async()=>false,
  async credential(device,digest,action,next){
   if(device!==p.device||action!=='verify'||next!==null||clock()>=p.expires)return null;
   const expiry=await verify(device,digest);
   const t=clock();
   // Return the actual credential expiry; the pilot cutoff is enforced separately by the route.
   // Capping this value would falsely trigger the Android credential-rotation threshold.
   return t<p.expires&&expiry instanceof Date&&Number.isFinite(expiry.getTime())&&expiry.getTime()>t?expiry:null;
  }
 };
}
export function personalGpsPilotStores(p:Pilot,writer:PersonalPhoneLocationStore,reader:OwnerVehicleLocation,clock=Date.now,watchOnly=false){
 const exact=(q:Pick<Pilot,'vehicleId'|'periodId'|'scopeId'>)=>q.vehicleId===p.vehicleId&&q.periodId===p.periodId&&q.scopeId===p.scopeId;
 const timedResult=(result:unknown)=>{
  if(result&&typeof result==='object'&&'status' in result&&result.status==='ready'&&'endsAt' in result&&typeof result.endsAt==='string'&&Date.parse(result.endsAt)>p.expires)
   return {...result,endsAt:new Date(p.expires).toISOString()};
  return result;
 };
 const write:PersonalPhoneLocationStore=async(device,digest,action,selection,payload)=>{
  const t=clock();
  if(device!==p.device||!exact(selection)||action==='audience'||t>=p.expires+(action==='stop'?120_000:0))return denied;
  if(watchOnly&&action==='start'&&payload.watchPolicy!=='OWNER_WATCH_V1')return denied;
  const result=await writer(device,digest,action,selection,payload);
  return action==='start'||action==='permit'?timedResult(result):result;
 };
 const read:OwnerVehicleLocation=async(subject,session,selection)=>{
  if(subject!==p.subject||!exact(selection)||clock()>=p.expires)return denied;
  const result=await reader(subject,session,selection);
  return clock()>=p.expires?denied:timedResult(result);
 };
 return {write,read};
}
