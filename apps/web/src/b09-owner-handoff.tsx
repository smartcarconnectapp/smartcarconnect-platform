import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {isValidScope,matchingTrial,type LocationScope} from './b09-location-model';

const dev='https://smartcarconnect-platform.vercel.app';
const fromNative='https://smartcarconnect-platform.onrender.com';
const prefix='#b09-owner?';
const trialPattern=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const challengePattern=/^[a-f0-9]{64}$/;
const statePattern=/^[A-Za-z0-9_-]{43}$/;
const lifetime=180_000;
export type OwnerPhoneRequest={trialId:string;challenge:string;state:string;expires:number};
export type OwnerSetup={request:OwnerPhoneRequest;scope:LocationScope;vehicleLabel:string};
export const ownerSetupEnabled=()=>import.meta.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED==='true'&&window.location.origin===dev&&window.location.pathname==='/';
export function parseOwnerPhoneHash(hash:string,now=Date.now()):OwnerPhoneRequest|null{
 if(!hash.startsWith(prefix))return null;
 const values=new URLSearchParams(hash.slice(prefix.length));
 const trialId=values.get('trial'),challenge=values.get('challenge'),state=values.get('state');
 if([...values.keys()].length!==3||!trialId||!trialPattern.test(trialId)||!challenge||!challengePattern.test(challenge)||!state||!statePattern.test(state))return null;
 return {trialId,challenge,state,expires:now+lifetime};
}
export function takeOwnerPhoneRequest():OwnerPhoneRequest|null{
 const hash=window.location.hash;
 if(!ownerSetupEnabled()||!hash.startsWith(prefix))return null;
 history.replaceState(history.state,'',location.pathname+location.search);
 return parseOwnerPhoneHash(hash);
}
export const sameScope=(a:LocationScope,b:LocationScope)=>
 a.vehicleId===b.vehicleId&&a.periodId===b.periodId&&(a.kind==='PERSONAL'&&b.kind==='PERSONAL'?a.scopeId===b.scopeId:
 a.kind==='COMPANY'&&b.kind==='COMPANY'&&a.organizationId===b.organizationId&&a.fleetUseId===b.fleetUseId);
export function resolveOwnerSetup(vehicles:unknown,request:OwnerPhoneRequest,now=Date.now()):OwnerSetup|null{
 if(!Array.isArray(vehicles)||request.expires<=now)return null;
 const exactly=vehicles.filter(c=>c&&typeof c==='object'&&c.trialId===request.trialId);
 if(exactly.length!==1)return null;
 const c=exactly[0];
 if(typeof c.vehicle!=='string'||!c.vehicle.trim()||typeof c.vehicleId!=='string'||typeof c.periodId!=='string')return null;
 const base={vehicleId:c.vehicleId,periodId:c.periodId};
 let scope:LocationScope;
 if(c.scopeKind==='PERSONAL'&&typeof c.scopeId==='string')scope={...base,kind:'PERSONAL',scopeId:c.scopeId};
 else if(c.scopeKind==='COMPANY'&&typeof c.organizationId==='string'&&(c.fleetUseId===null||typeof c.fleetUseId==='string'))
  scope={...base,kind:'COMPANY',organizationId:c.organizationId,fleetUseId:c.fleetUseId??undefined};
 else return null;
 if(!isValidScope(scope)||matchingTrial(vehicles,scope,now)!==request.trialId)return null;
 return {scope,request,vehicleLabel:c.vehicle.trim()};
}

export function useOwnerPhoneSetup(request:OwnerPhoneRequest|null,access:GarageAccess|null){
 const [resolution,setResolution]=useState<{request:OwnerPhoneRequest;account:string;token:string;setup:OwnerSetup|null}|null>(null);
 useEffect(()=>{
  setResolution(null);
  if(!request||!access||!ownerSetupEnabled())return;
  const a=new AbortController();let live=true;
  const set=(setup:OwnerSetup|null)=>{if(live)setResolution({request,account:access.accountId,token:access.token,setup});};
  const validFor=request.expires-Date.now();
  if(validFor<=0){set(null);return;}
  const timeout=setTimeout(()=>a.abort(),10_000),expiry=setTimeout(()=>set(null),validFor);
  void (async()=>{
   try{
    const r=await fetch('/api/b09/owner-trial/vehicles',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},
      body:'{}',cache:'no-store',redirect:'error',signal:a.signal});
    const x=await r.json();set(r.ok&&x.status==='ready'?resolveOwnerSetup(x.vehicles,request):null);
   }catch{set(null);}finally{clearTimeout(timeout);}
  })();
  return()=>{live=false;a.abort();clearTimeout(timeout);clearTimeout(expiry);};
 },[request,access?.accountId,access?.token]);
 if(!resolution||resolution.request!==request||resolution.account!==access?.accountId||resolution.token!==access?.token)return {setup:null,failed:false};
 return {setup:resolution.setup,failed:!resolution.setup};
}

export function OwnerPhoneSetupInVehicle({setup,token,onCancel}:{setup:OwnerSetup;token:string;onCancel:()=>void}){
 const {request,scope,vehicleLabel}=setup;
 const [link,setLink]=useState(''),[note,setNote]=useState(''),[busy,setBusy]=useState(false);
 const pending=useRef<AbortController|null>(null);
 useEffect(()=>()=>{pending.current?.abort();pending.current=null;},[token,request]);
 async function connect(){
  if(!ownerSetupEnabled()||pending.current||link||request.expires<=Date.now())return;
  const a=new AbortController();pending.current=a;setBusy(true);setNote('');
  const timeout=setTimeout(()=>a.abort(),10_000);
  try{
   // Rights are verified again server-side for this exact built-in browser session and immutable trial.
   const r=await fetch('/api/b09/owner-trial/authorize',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({trialId:request.trialId,deviceChallenge:request.challenge,confirmPhone:true}),cache:'no-store',redirect:'error',signal:a.signal});
   const x=await r.json();
   if(a.signal.aborted||pending.current!==a)return;
   if(r.status===409){setNote('มีคำขอเดิมที่ยังไม่หมดอายุ รอสักครู่แล้วลองอีกครั้ง');return;}
   if(!r.ok||x?.status!=='ready'||typeof x.grant!=='string')throw Error();
   const [tag,phone,trial,proof,...rest]=x.grant.split('.');
   if(tag!=='b09g'||!trialPattern.test(phone)||trial!==request.trialId||!statePattern.test(proof)||rest.length)throw Error();
   const callback=new URL('/b09/owner-return',fromNative);
   callback.hash=new URLSearchParams({grant:x.grant,state:request.state}).toString();
   setLink(callback.toString());
  }catch{if(pending.current===a)setNote('ยังเชื่อมโทรศัพท์ไม่ได้ กรุณาลองจากหน้ารถนี้อีกครั้ง');}
  finally{clearTimeout(timeout);if(pending.current===a){pending.current=null;setBusy(false);}}
 }
 return <div className="space-y-2 rounded-xl border border-border bg-accent p-3 text-sm" aria-label="เชื่อมโทรศัพท์กับรถคันนี้">
  <p className="font-medium">{vehicleLabel} · {scope.kind==='COMPANY'?'รถในบริษัท':'รถส่วนตัว'}</p>
  <p>เชื่อมกับโทรศัพท์เครื่องนี้ครั้งแรก การเชื่อมยังไม่ส่งตำแหน่ง</p>
  {!link?<Button type="button" disabled={busy} onClick={()=>void connect()}>ยืนยันเชื่อมโทรศัพท์เครื่องนี้</Button>:
   <a href={link} target="_blank" rel="noopener noreferrer" referrerPolicy="no-referrer" className="inline-flex min-h-11 items-center font-medium text-action-ink underline">เชื่อมต่อบนโทรศัพท์เครื่องนี้</a>}
  {note&&<p role="status">{note}</p>}
  <button type="button" disabled={busy} className="min-h-11 underline" onClick={onCancel}>ปิดการเชื่อมโทรศัพท์</button>
 </div>;
}
