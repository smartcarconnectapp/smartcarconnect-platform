import {useEffect,useState} from 'react';
import type {MouseEvent} from 'react';
import {isValidScope,type LocationScope} from './b09-location-model';
const web='https://smartcarconnect-platform.vercel.app';
const native='https://smartcarconnect-platform.onrender.com/b09/owner-open';
const key='scc:durable-phone-attempt';
const returnPath='/b09/android-return';
const prefix='#b09-durable?';
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const ttl=120_000;
const enabled=()=>import.meta.env.VITE_SCC_B09_DURABLE_ANDROID_ENROLL_ENABLED==='true'&&window.location.origin===web&&window.location.pathname==='/';
type Marker={attempt:string;kind:'PERSONAL'|'COMPANY';vehicle:string;scope:string;period:string;fleetUse:string|null;expires:number};
export function parseDurableReturn(hash:string,raw:string|null,now:number):{marker:Marker;challenge:string}|null{
 if(!hash.startsWith(prefix))return null;
 try {
  const p=new URLSearchParams(hash.slice(prefix.length));
  const attempt=p.get('attempt'),challenge=p.get('challenge');
  if([...p.keys()].length!==2||!attempt||!uuid.test(attempt)||!challenge||!hex.test(challenge))return null;
  const m=JSON.parse(raw??'null') as Marker|null;
  if(!m||m.attempt!==attempt||!Number.isFinite(m.expires)||m.expires<=now||m.expires>now+ttl||
     !uuid.test(m.vehicle)||!uuid.test(m.scope)||!uuid.test(m.period)||
     !(m.kind==='PERSONAL'?m.fleetUse===null:m.kind==='COMPANY'&&(m.fleetUse===null||uuid.test(m.fleetUse))))return null;
  return {marker:m,challenge};
 }catch{return null;}
}
export function DurableEnrollmentControl({scope}:{scope:LocationScope}){
 const [attempt,next]=useState(()=>crypto.randomUUID());
 const [failed,setFailed]=useState(false);
 if(!enabled()||!/Android/i.test(navigator.userAgent)||!isValidScope(scope))return null;
 function connect(e:MouseEvent<HTMLAnchorElement>){
  if(e.button!==0||e.altKey||e.ctrlKey||e.metaKey||e.shiftKey){e.preventDefault();return;}
  try{
   const m:Marker={attempt,kind:scope.kind,vehicle:scope.vehicleId,period:scope.periodId,expires:Date.now()+ttl,
    scope:scope.kind==='PERSONAL'?scope.scopeId:scope.organizationId,fleetUse:scope.kind==='COMPANY'?scope.fleetUseId??null:null};
   localStorage.setItem(key,JSON.stringify(m));setFailed(false);window.setTimeout(()=>next(crypto.randomUUID()),400);
  }catch{e.preventDefault();setFailed(true);}
 }
 return <span className="inline-flex flex-col items-end">
  <a href={native+'#action=enroll&attempt='+attempt} onClick={connect} referrerPolicy="no-referrer"
   className="inline-flex min-h-11 shrink-0 items-center rounded-xl border border-border bg-surface px-3 text-xs font-semibold text-action-ink hover:bg-accent focus-visible:outline-2 focus-visible:outline-offset-2">เชื่อมโทรศัพท์</a>
  {failed&&<span role="status" className="text-xs">ยังเปิดการเชื่อมไม่ได้</span>}
 </span>;
}
export function durableEnrollmentEnabled(){return enabled();}
export function useDurableEnrollmentReturn(token:string|null){
 const [notice,setNotice]=useState('');
 useEffect(()=>{
  if(!token||import.meta.env.VITE_SCC_B09_DURABLE_ANDROID_ENROLL_ENABLED!=='true'||window.location.origin!==web||!(window.location.pathname==='/'||window.location.pathname===returnPath))return;
  let ctrl:AbortController|null=null;
  const stop=()=>ctrl?.abort();
  const resume=()=>{
   const hash=location.hash;if(!hash.startsWith(prefix))return;
   history.replaceState(history.state,'',location.pathname===returnPath?'/':location.pathname+location.search);
   let request:null|ReturnType<typeof parseDurableReturn>=null;
   try{request=parseDurableReturn(hash,localStorage.getItem(key),Date.now());}catch{}
   if(!request){setNotice('คำขอเชื่อมโทรศัพท์ไม่มีผล กรุณาเริ่มจากหน้ารถเดิม');return;}
   stop();const a=new AbortController();ctrl=a;
   const {marker:m,challenge}=request;
   const post=async(action:string,p:Record<string,unknown>)=>{
    const r=await fetch('/api/b09/durable-device/'+action,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify(p),cache:'no-store',redirect:'error',signal:AbortSignal.any([a.signal,AbortSignal.timeout(8_000)])});
    return {ok:r.ok,status:(await r.json()).status as unknown};
   };
   void(async()=>{
    try{
     setNotice('กำลังเชื่อมโทรศัพท์ ไม่ได้เริ่มแชร์ตำแหน่ง');
     const r=await post('issue',{attempt:m.attempt,vehicle:m.vehicle,scope:m.scope,period:m.period,kind:m.kind,fleetUse:m.fleetUse,challenge});
     if(!r.ok||r.status!=='pending')throw Error();
     while(!a.signal.aborted&&Date.now()<m.expires){
      const s=await post('enrollment-status',{attempt:m.attempt});
      if(s.ok&&s.status==='linked'){setNotice('เชื่อมโทรศัพท์แล้ว ยังไม่ได้แชร์ตำแหน่ง');break;}
      if(!s.ok||s.status!=='pending')throw Error();
      await new Promise(resolve=>setTimeout(resolve,800));
     }
     if(!a.signal.aborted&&Date.now()>=m.expires)throw Error();
    }catch{if(!a.signal.aborted)setNotice('ยังเชื่อมโทรศัพท์ไม่สำเร็จ กรุณาลองจากหน้ารถอีกครั้ง');}
    finally{try{if(JSON.parse(localStorage.getItem(key)??'null')?.attempt===m.attempt)localStorage.removeItem(key);}catch{}}
   })();
  };
  resume();window.addEventListener('hashchange',resume);
  return()=>{window.removeEventListener('hashchange',resume);stop();};
 },[token]);
 return notice;
}
