import {useEffect,useRef,useState} from 'react';
import {bridgeMarkerKey,bridgePrefix,decodeEnrollmentCallback,nativeEnrollmentIntentLink,releasePhoneOrigin} from './device-enrollment-link';
import type {VehicleLocationScope} from './vehicle-location-model';

const canonical=()=>location.origin===releasePhoneOrigin&&location.pathname==='/';
const personalEnabled=()=>import.meta.env.VITE_SCC_PERSONAL_ANDROID_LINK_ENABLED==='true'&&canonical();
const companyEnabled=()=>import.meta.env.VITE_SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED==='true'&&canonical();
const guestEnabled=()=>import.meta.env.VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true'&&import.meta.env.VITE_SCC_B09_PERSONAL_GUEST_ENROLLMENT_ENABLED==='true'&&canonical();
type ConnectionScope=VehicleLocationScope|{kind:'PERSONAL_GUEST';vehicleId:string;periodId:string;scopeId:string};
const endpoint='/api/b09/durable-device/';
export function ConnectPersonalPhone({scope,accountId}:{scope:ConnectionScope;accountId:string}){
 const [attempt,setAttempt]=useState(()=>crypto.randomUUID()),[problem,setProblem]=useState(false);
 const href=nativeEnrollmentIntentLink(attempt,navigator.userAgent);
 const company=scope.kind==='COMPANY';
 if(!(scope.kind==='PERSONAL_GUEST'?guestEnabled():company?companyEnabled():personalEnabled())||(company&&scope.fleetUseId)||!/Android/i.test(navigator.userAgent)||!href)return null;
 return <span className="inline-flex flex-col gap-1">
  <a className="rounded-lg border border-border px-3 py-2 text-sm text-action-ink" href={href} referrerPolicy="no-referrer" rel="noreferrer"
    onClick={e=>{
      if(e.button!==0||e.altKey||e.ctrlKey||e.metaKey||e.shiftKey){e.preventDefault();return;}
      try{localStorage.setItem(bridgeMarkerKey,JSON.stringify({attempt,accountId,vehicle:scope.vehicleId,scope:scope.scopeId,period:scope.periodId,expires:Date.now()+120000,...(scope.kind==='PERSONAL'?{}:{kind:scope.kind})}));setProblem(false);
       window.setTimeout(()=>setAttempt(crypto.randomUUID()),400);}
      catch{e.preventDefault();setProblem(true);}
    }}>เชื่อมโทรศัพท์</a>
  {problem&&<span role="status">ยังเตรียมการเชื่อมโทรศัพท์ไม่ได้</span>}
 </span>;
}
export function PersonalPhonePilot({scope,token,accountId}:{scope:VehicleLocationScope;token:string;accountId:string}){
 const {vehicleId,scopeId,periodId}=scope;
 const eligible=scope.kind==='PERSONAL'&&personalEnabled()&&/Android/i.test(navigator.userAgent);
 const [allowedToken,setAllowedToken]=useState<string|null>(null);
 useEffect(()=>{
  if(!eligible)return;
  const c=new AbortController();
  void fetch(endpoint+'pilot-available',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({vehicle:vehicleId,scope:scopeId,period:periodId}),cache:'no-store',signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])})
   .then(r=>{if(!c.signal.aborted)setAllowedToken(r.ok?token:null);}).catch(()=>{});
  return()=>c.abort();
 },[token,eligible,vehicleId,scopeId,periodId]);
 return eligible&&allowedToken===token?<ConnectPersonalPhone scope={scope} accountId={accountId}/>:null;
}
export function usePersonalPhoneEnrollmentReturn(accountId:string|null,token:string|null){
 const [message,setMessage]=useState('');
 const latestToken=useRef(token);latestToken.current=token;const authenticated=!!token;
 useEffect(()=>{
  if(!accountId||!authenticated||!(personalEnabled()||companyEnabled()||guestEnabled()))return;
  let ctrl:AbortController|null=null;
  let ownedAttempt:string|null=null;
  const clear=(attempt:string)=>{try{if(JSON.parse(localStorage.getItem(bridgeMarkerKey)??'null')?.attempt===attempt)localStorage.removeItem(bridgeMarkerKey);}catch{}};
  const handle=()=>{
   const h=location.hash;if(!h.startsWith(bridgePrefix))return;
   history.replaceState(history.state,'',location.pathname+location.search);
   let callback:ReturnType<typeof decodeEnrollmentCallback>=null;
   try{callback=decodeEnrollmentCallback(h,localStorage.getItem(bridgeMarkerKey),accountId,Date.now());}catch{}
   if(!callback||!(callback.m.kind==='PERSONAL_GUEST'?guestEnabled():callback.m.kind==='COMPANY'?companyEnabled():personalEnabled())){setMessage('คำขอเชื่อมโทรศัพท์หมดอายุหรือไม่ตรงกับบัญชีนี้');return;}
   ctrl?.abort();const c=new AbortController();ctrl=c;
   const {m,challenge}=callback;
   ownedAttempt=m.attempt;
   const post=async(path:string,body:Record<string,unknown>)=>{
    const current=latestToken.current;if(!current)throw Error();
    const res=await fetch(endpoint+path,{method:'POST',headers:{Authorization:'Bearer '+current,'Content-Type':'application/json'},cache:'no-store',
      redirect:'error',body:JSON.stringify(body),signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
    return {ok:res.ok,data:await res.json()};
   };
   void(async()=>{
     try {
      setMessage('กำลังเชื่อมโทรศัพท์กับบัญชีเดิม');
      const start=await post('issue',{attempt:m.attempt,vehicle:m.vehicle,scope:m.scope,period:m.period,kind:m.kind??'PERSONAL',fleetUse:null,challenge});
      if(!start.ok||start.data.status!=='pending')throw Error();
      while(!c.signal.aborted&&Date.now()<m.expires){
       const result=await post('enrollment-status',{attempt:m.attempt});
       if(result.ok&&result.data.status==='linked'){if(!c.signal.aborted)setMessage('ระบบยืนยันการเชื่อมโทรศัพท์แล้ว การแชร์ตำแหน่งยังปิดอยู่');return;}
       if(!result.ok||result.data.status!=='pending')throw Error();
       await new Promise(resolve=>setTimeout(resolve,800));
      }
      if(!c.signal.aborted)throw Error();
     }catch{if(!c.signal.aborted)setMessage('ยังเชื่อมโทรศัพท์ไม่ได้ กรุณาลองจากหน้ารถอีกครั้ง');}
     finally {clear(m.attempt);if(ownedAttempt===m.attempt)ownedAttempt=null;}
   })();
  };
  handle();window.addEventListener('hashchange',handle);
  return()=>{window.removeEventListener('hashchange',handle);ctrl?.abort();if(ownedAttempt)clear(ownedAttempt);};
 },[accountId,authenticated]);
 return message;
}
