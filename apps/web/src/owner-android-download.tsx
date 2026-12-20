import {useEffect,useState} from 'react';
import {Download} from 'lucide-react';
import type {VehicleLocationScope} from './vehicle-location-model';
const filename='SmartCarConnect-Android-0.1.0-rc3.apk';
const mime='application/vnd.android.package-archive';
type Scope=VehicleLocationScope|{kind:'PERSONAL_GUEST';vehicleId:string;periodId:string;scopeId:string};
type Invitation={invitationId:string;vehicleId:string;periodId:string;vehicle:string};
const downloadEnabled=()=>import.meta.env.VITE_SCC_OWNER_ANDROID_DOWNLOAD_ENABLED==='true'&&
  location.origin==='https://smartcarconnect.vercel.app'&&/Android/i.test(navigator.userAgent);
export function InvitedAndroidDownloads({token}:{token:string}){
 const [items,setItems]=useState<Invitation[]>([]);
 useEffect(()=>{
  setItems([]);
  if(!downloadEnabled())return;
  const abort=new AbortController();
  void fetch('/api/vehicles/android-app',{method:'POST',cache:'no-store',redirect:'error',
   signal:AbortSignal.any([AbortSignal.timeout(8000),abort.signal]),
   headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action:'list-invited'})
  }).then(async r=>{if(!r.ok)return;const result=await r.json();
   if(!abort.signal.aborted&&result.status==='ready'&&Array.isArray(result.vehicles))setItems(result.vehicles);
  }).catch(()=>undefined);
  return()=>abort.abort();
 },[token]);
 if(!items.length)return null;
 return <section className="space-y-2" aria-label="รถที่ได้รับคำเชิญ">
  <h2 className="font-semibold">รถที่ได้รับคำเชิญ</h2>
  {items.map(i=><div key={i.invitationId} className="space-y-2 rounded-xl border border-border p-3"><p>{i.vehicle}</p>
   <OwnerAndroidDownload token={token} scope={{kind:'PERSONAL_GUEST',scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId}}/>
  </div>)}
 </section>;
}
export function OwnerAndroidDownload({scope,token}:{scope:Scope;token:string}){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const [ready,setReady]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState(false);
 const enabled=downloadEnabled();
 const request=(action:'check'|'download',signal:AbortSignal)=>fetch('/api/vehicles/android-app',{method:'POST',cache:'no-store',redirect:'error',signal,
  headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,kind,vehicleId,periodId,scopeId})});
 useEffect(()=>{
  setReady(false);setError(false);
  if(!enabled)return;
  const c=new AbortController();
  void request('check',AbortSignal.any([c.signal,AbortSignal.timeout(8000)])).then(async r=>{
    if(r.ok&&(await r.json())?.status==='ready'&&!c.signal.aborted)setReady(true);
  }).catch(()=>undefined);
  return()=>c.abort();
 },[enabled,kind,vehicleId,periodId,scopeId,token]);
 async function download(){
  setBusy(true);setError(false);
  try{
   const r=await request('download',AbortSignal.timeout(12000));
   if(!r.ok||r.headers.get('Content-Type')?.split(';')[0]!==mime)throw Error('Unavailable');
   const apk=await r.blob();if(apk.size!==37272)throw Error('Invalid APK');
   const url=URL.createObjectURL(apk);
   const link=document.createElement('a');link.href=url;link.download=filename;
   document.body.appendChild(link);link.click();link.remove();
   window.setTimeout(()=>URL.revokeObjectURL(url),30_000);
  }catch{setError(true);}finally{setBusy(false);}
 }
 if(!enabled||!ready)return null;
 return <div className="space-y-1">
   <button type="button" disabled={busy} className="inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink" onClick={()=>void download()}>
    <Download size={16} aria-hidden="true"/>{busy?'กำลังดาวน์โหลด…':'ดาวน์โหลดแอปสำหรับ Android'}
   </button>
   {error&&<p role="alert" className="text-sm text-error">ดาวน์โหลดไม่ได้ กรุณาลองใหม่จากหน้ารถ</p>}
  </div>;
}
