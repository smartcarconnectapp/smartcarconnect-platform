import {useRef,useState,useEffect} from 'react';
import {locationRequest,onHistoryDenied} from './history-access';
import type {VehicleLocationScope} from './vehicle-location-model';

type Ticket={url:string;until:number};
const requestId=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
// Explicit package avoids relaunching the same site. Only an opaque, single-use
// lookup is carried; Android still authenticates the handset and the owner.
function archiveLink(id:string){
 const path='smartcarconnect.vercel.app/gps/phone.html?historyRequest='+id;
 return /Chrome\//i.test(navigator.userAgent)?
   'intent://'+path+'#Intent;scheme=https;package=app.smartcarconnect.releasebridge;end':
   'https://'+path;
}
export function PhoneStatusEntry({scope,token,history=false}:{scope:VehicleLocationScope;token:string;history?:boolean}){
 const [error,setError]=useState(''),[busy,setBusy]=useState(false);
 const [ticket,setTicket]=useState<Ticket|null>(null);
 const pending=useRef<AbortController|null>(null);
 const {kind,vehicleId,periodId,scopeId}=scope;
 useEffect(()=>{
   const clear=()=>{pending.current?.abort();pending.current=null;setBusy(false);setTicket(null);setError('');};
   clear();
   const hide=()=>{if(document.hidden)clear()};
   const off=onHistoryDenied({kind,vehicleId,periodId,scopeId},token,()=>{
     clear();setError('ยืนยันสิทธิ์ไม่สำเร็จ กรุณาเปิดหน้ารถใหม่');
   });
   document.addEventListener('visibilitychange',hide);
   window.addEventListener('pagehide',clear);
   return ()=>{off();pending.current?.abort();pending.current=null;document.removeEventListener('visibilitychange',hide);window.removeEventListener('pagehide',clear)};
 },[kind,vehicleId,periodId,scopeId,token]);
 const expire=()=>{setTicket(null);setError('ลิงก์หมดเวลาแล้ว แตะอีกครั้งเพื่อขอเปิดประวัติใหม่')};
 useEffect(()=>{
   if(!ticket)return;
   const timer=window.setTimeout(expire,Math.max(0,ticket.until-Date.now()));
   return ()=>window.clearTimeout(timer);
 },[ticket]);
 if(!token||!(/Android/i.test(navigator.userAgent))||scope.kind==='COMPANY'&&scope.fleetUseId)return null;
 const open=async()=>{
  if(pending.current||document.hidden||ticket)return;
  const c=pending.current=new AbortController();setBusy(true);setError('');
  const until=Date.now()+50000; // expire locally before the server's 60 s deadline
  try{
    const r=await locationRequest(scope,token,'/api/vehicles/owner-edge-archive-issue',{method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify({kind,vehicleId,periodId,scopeId,deviceId:null}),signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)])});
    const b=r.ok?await r.json():null;
    if(c.signal.aborted||document.hidden)return;
    if(b?.status!=='ready'||typeof b.requestId!=='string'||b.requestId.length!==36||!requestId.test(b.requestId))throw Error();
    if(Date.now()>=until){expire();return}
    const url=archiveLink(b.requestId);
    setTicket({url,until});
    // If activation has expired or Chrome refuses the automatic handoff,
    // keep a user-tappable link in place, using the same request.
    if(navigator.userActivation?.isActive){
      try{window.location.assign(url)}catch{/* use the explicit link below */}
    }
  }catch{if(!c.signal.aborted)setError('ยังเปิดประวัติไม่ได้ โปรดใช้โทรศัพท์เจ้าของรถที่เชื่อมบัญชีไว้แล้ว')}
  finally{if(pending.current===c){pending.current=null;setBusy(false)}}
 };
 const label=history?'ประวัติบนโทรศัพท์':'ตรวจสถานะบนโทรศัพท์';
 return <div className="min-w-0">
  {ticket?<><a className="inline-flex min-h-11 items-center rounded-lg border border-border px-3 text-sm font-medium text-action-ink"
    href={ticket.url} rel="noreferrer" referrerPolicy="no-referrer"
    onClick={e=>{if(document.hidden||Date.now()>=ticket.until){e.preventDefault();expire()}}}>เปิดประวัติในแอป SmartCarConnect</a>
   <p role="status" className="text-xs text-muted-foreground">ถ้าแอปยังไม่เปิด ให้แตะลิงก์ด้านบน ไม่ต้องเริ่มแชร์ใหม่</p></>:
   <button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm text-action-ink" disabled={busy} onClick={()=>void open()}>{busy?'กำลังเปิด…':label}</button>}
  {error&&<p role="status" className="text-sm text-muted-foreground">{error}</p>}
 </div>;
}
