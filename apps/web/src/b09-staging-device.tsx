import {useEffect,useState} from 'react';
import type {MouseEvent} from 'react';
export type LocationScope={kind:'PERSONAL';vehicleId:string;periodId:string;scopeId:string}|{kind:'COMPANY';vehicleId:string;periodId:string;organizationId:string;fleetUseId?:string};
function isValidScope(s:LocationScope){return uuid.test(s.vehicleId)&&uuid.test(s.periodId)&&
 (s.kind==='PERSONAL'?uuid.test(s.scopeId):uuid.test(s.organizationId)&&(s.fleetUseId===undefined||uuid.test(s.fleetUseId)));}
const web='https://scc-b09-integrated-web-staging.vercel.app';
const native='https://scc-b09-online-field-staging.onrender.com/b09/durable-android';
const key='scc:durable-phone-attempt';
const connectionKey=(account:string)=>'scc:durable-phone-known:'+account;
const connectionEvent='scc:durable-phone-known';
function wasConnected(account:string){try{return localStorage.getItem(connectionKey(account))==='1';}catch{return false;}}
function rememberConnection(account:string,value:boolean){try{if(value)localStorage.setItem(connectionKey(account),'1');else localStorage.removeItem(connectionKey(account));}catch{} window.dispatchEvent(new Event(connectionEvent));}
const returnPath='/b09/android-return';
const prefix='#b09-durable?';
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const ttl=120_000;
const enabled=()=>import.meta.env.VITE_SCC_B09_STAGING_DEVICE_ENABLED==='true'&&window.location.origin===web&&window.location.pathname==='/';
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
export function DurableEnrollmentControl({scope,accountId}:{scope:LocationScope;accountId:string}){
 const [attempt,next]=useState(()=>crypto.randomUUID());
 const [failed,setFailed]=useState(false),[known,setKnown]=useState(()=>wasConnected(accountId));
 useEffect(()=>{const update=()=>setKnown(wasConnected(accountId));update();window.addEventListener(connectionEvent,update);return()=>window.removeEventListener(connectionEvent,update);},[accountId]);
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
   className="inline-flex min-h-11 shrink-0 items-center rounded-xl border border-border bg-surface px-3 text-xs font-semibold text-action-ink hover:bg-accent focus-visible:outline-2 focus-visible:outline-offset-2">{known?'ใช้โทรศัพท์เครื่องนี้':'เชื่อมโทรศัพท์ครั้งแรก'}</a>
  {failed&&<span role="status" className="text-xs">ยังเปิดการเชื่อมไม่ได้</span>}
 </span>;
}
export function durableEnrollmentEnabled(){return enabled();}
export function useDurableEnrollmentReturn(token:string|null,accountId:string|null){
 const [notice,setNotice]=useState('');
 useEffect(()=>{
  if(!token||!accountId||import.meta.env.VITE_SCC_B09_STAGING_DEVICE_ENABLED!=='true'||window.location.origin!==web||!(window.location.pathname==='/'||window.location.pathname===returnPath))return;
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
      if(s.ok&&s.status==='linked'){rememberConnection(accountId,true);setNotice('โทรศัพท์พร้อมใช้งาน ยังไม่ได้แชร์ตำแหน่ง');break;}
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
 },[token,accountId]);
 return notice;
}

type Device={id:string;enrolledAt:string;expiresAt:string};
export function StagingDeviceSettings({token,accountId,refreshKey}:{token:string;accountId:string;refreshKey:string}){
 const [rows,setRows]=useState<Device[]>([]),[message,setMessage]=useState(''),[opened,setOpened]=useState(false),[busy,setBusy]=useState(false);
 async function invoke(action:string,body:Record<string,unknown>,signal?:AbortSignal){
  const r=await fetch('/api/b09/durable-device/'+action,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(body),cache:'no-store',redirect:'error',signal});
  if(!r.ok)throw Error();
  return r.json() as Promise<{status:string;devices?:unknown[]}>;
 }
 useEffect(()=>{
  if(!opened||!enabled())return;
  const c=new AbortController();setRows([]);setMessage('');
  void invoke('devices',{},c.signal).then(r=>{
   if(c.signal.aborted)return;
   if(r.status!=='ready'||!Array.isArray(r.devices))throw Error();
   setRows(r.devices.filter((v):v is Device=>!!v&&typeof v==='object'&&'id' in v&&'expiresAt' in v&&'enrolledAt' in v&&typeof v.id==='string'&&uuid.test(v.id)&&typeof v.enrolledAt==='string'&&Date.parse(v.enrolledAt)>0&&typeof v.expiresAt==='string'&&Date.parse(v.expiresAt)>0));
  }).catch(()=>{if(!c.signal.aborted)setMessage('ยังโหลดรายการโทรศัพท์ไม่ได้');});
  return()=>c.abort();
 },[opened,token,refreshKey]);
 if(!enabled())return null;
 async function revoke(id:string){
  if(busy||!window.confirm('ยกเลิกสิทธิ์ของโทรศัพท์เครื่องนี้ใช่ไหม?'))return;
  setBusy(true);setMessage('');
  try{
   const r=await invoke('revoke',{device:id});
   if(r.status!=='revoked')throw Error();
   rememberConnection(accountId,false);setRows(v=>v.filter(x=>x.id!==id));setMessage('ยกเลิกสิทธิ์โทรศัพท์แล้ว');
  }catch{setMessage('ยังยกเลิกสิทธิ์ไม่ได้');}finally{setBusy(false);}
 }
 return <details className="rounded-lg p-2" onToggle={e=>setOpened(e.currentTarget.open)}>
  <summary>โทรศัพท์ที่เชื่อม</summary>
  {/Android/i.test(navigator.userAgent)&&<div className="space-x-3"><a href="/smartcarconnect-staging-device.apk" download>ดาวน์โหลดแอปสำหรับ Android (Staging)</a></div>}
  {rows.length===0&&!message&&<p>ไม่มีโทรศัพท์ที่เชื่อมไว้ หรือกำลังโหลด</p>}
  {rows.map(d=><div key={d.id}><span>เครื่อง {d.id.slice(-6)} · เชื่อมอยู่</span>{' '}
   <button type="button" disabled={busy} onClick={()=>void revoke(d.id)}>ยกเลิกสิทธิ์</button></div>)}
  {message&&<p role="status">{message}</p>}
 </details>;
}
