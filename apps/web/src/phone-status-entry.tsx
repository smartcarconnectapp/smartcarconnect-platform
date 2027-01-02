import {useRef,useState,useEffect} from 'react';
import {locationRequest} from './history-access';
import type {VehicleLocationScope} from './vehicle-location-model';

// Same one-use owner ticket as the saved-history screen. No new device identity or background grant.
export function PhoneStatusEntry({scope,token}:{scope:VehicleLocationScope;token:string}){
 const [error,setError]=useState(false), [busy,setBusy]=useState(false);
 const pending=useRef<AbortController|null>(null);
 const {kind,vehicleId,periodId,scopeId}=scope;
 useEffect(()=>{
   setError(false);setBusy(false);
   const abort=()=>{pending.current?.abort();pending.current=null;};
   const hide=()=>{if(document.hidden){abort();setBusy(false);}};
   document.addEventListener('visibilitychange',hide);
   return ()=>{abort();document.removeEventListener('visibilitychange',hide)};
 },[kind,vehicleId,periodId,scopeId,token]);
 if(!token||!(/Android/i.test(navigator.userAgent))||scope.kind==='COMPANY'&&scope.fleetUseId)return null;
 const open=async()=>{
  if(pending.current||document.hidden)return;
  const c=pending.current=new AbortController();setBusy(true);setError(false);
  try{
    const r=await locationRequest(scope,token,'/api/vehicles/owner-edge-archive-issue',{method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify({kind,vehicleId,periodId,scopeId,deviceId:null}),signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)])});
    const b=r.ok?await r.json():null;
    if(b?.status!=='ready'||typeof b.requestId!=='string'||!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(b.requestId))throw Error();
    if(!c.signal.aborted&&!document.hidden)window.location.assign('https://smartcarconnect.vercel.app/gps/phone.html?historyRequest='+b.requestId);
  }catch{if(!c.signal.aborted)setError(true)}
  finally{if(pending.current===c){pending.current=null;setBusy(false)}}
 };
 return <div><button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm text-action-ink" disabled={busy} onClick={()=>void open()}>{busy?'กำลังเปิด…':'ตรวจสถานะบนโทรศัพท์'}</button>
 {error&&<p role="status">กรุณาเปิดจากโทรศัพท์เจ้าของรถที่เชื่อมบัญชีไว้</p>}</div>;
}
