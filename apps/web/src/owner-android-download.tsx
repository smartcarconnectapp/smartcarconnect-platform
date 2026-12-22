import {useEffect,useState} from 'react';
import {HomeShareCard,homeShareEnabled} from './home-share-card';
import {personalGuestPhoneLink} from './personal-phone-link';
import {ChevronDown,Download} from 'lucide-react';
import type {VehicleLocationScope} from './vehicle-location-model';
import {androidOffer,checkSmartCarAndroidApp} from './android-install-detection';
const supportedDownloads=[{filename:'SmartCarConnect-Android-0.1.0-rc3.apk',bytes:37272},{filename:'SmartCarConnect-Android-0.1.0-rc6.apk',bytes:41369},{filename:'SmartCarConnect-Android-0.1.0-rc13.apk',bytes:49561},{filename:'SmartCarConnect-Android-0.1.0-rc14.apk',bytes:53657},{filename:'SmartCarConnect-Android-0.1.0-rc15.apk',bytes:53655}] as const;
const mime='application/vnd.android.package-archive';
type Scope=VehicleLocationScope|{kind:'PERSONAL_GUEST';vehicleId:string;periodId:string;scopeId:string};
type Invitation={invitationId:string;vehicleId:string;periodId:string;vehicle:string};
const downloadEnabled=()=>import.meta.env.VITE_SCC_OWNER_ANDROID_DOWNLOAD_ENABLED==='true'&&
  location.origin==='https://smartcarconnect.vercel.app'&&/Android/i.test(navigator.userAgent);
const invitationId=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
export const assignedVehicleRefresh='scc:assigned-vehicle-refresh';
const assignedEnabled=import.meta.env.VITE_SCC_DRIVER_INVITATION_LINKS_ENABLED==='true'||import.meta.env.VITE_SCC_OWNER_ANDROID_DOWNLOAD_ENABLED==='true';
function assignedVehicles(value:unknown):Invitation[]{
 if(!Array.isArray(value))return [];
 const byVehicle=new Map<string,Invitation>();
 for(const item of value.slice(0,100)){
  if(!item||typeof item!=='object')continue;
  const {invitationId:id,vehicleId,periodId,vehicle}=item as Partial<Invitation>;
  if(!id||!vehicleId||!periodId||![id,vehicleId,periodId].every(s=>typeof s==='string'&&invitationId.test(s))||typeof vehicle!=='string'||!vehicle.trim())continue;
  const key=vehicleId+':'+periodId;
  if(!byVehicle.has(key))byVehicle.set(key,{invitationId:id,vehicleId,periodId,vehicle:vehicle.trim().slice(0,160)});
 }
 return [...byVehicle.values()];
}
export function InvitedDrivingVehicles({token,accountId}:{token:string;accountId:string}){
 const [items,setItems]=useState<Invitation[]>([]);
 useEffect(()=>{
  setItems([]);
  if(!assignedEnabled)return;
  let active:AbortController|null=null;
  function refresh(){
   if(active||document.visibilityState==='hidden'||!navigator.onLine)return;
   const c=new AbortController();active=c;
   const timeout=window.setTimeout(()=>{if(active===c){active=null;c.abort();setItems([]);}},8000);
   void fetch('/api/vehicles/android-app',{method:'POST',cache:'no-store',redirect:'error',signal:c.signal,
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action:'list-invited'})
   }).then(async r=>{if(c.signal.aborted)return;if(!r.ok){setItems([]);return;}const result=await r.json();
    if(!c.signal.aborted)setItems(result.status==='ready'?assignedVehicles(result.vehicles):[]);
   }).catch(()=>{if(!c.signal.aborted)setItems([]);})
    .finally(()=>{window.clearTimeout(timeout);if(active===c)active=null;});
  }
  function reset(){const c=active;active=null;c?.abort();setItems([]);}
  function visibility(){if(document.visibilityState==='hidden')reset();else refresh();}
  refresh();
  function refreshAssigned(){const c=active;active=null;c?.abort();refresh();}
  window.addEventListener(assignedVehicleRefresh,refreshAssigned);
  window.addEventListener('online',refresh);
  window.addEventListener('offline',reset);
  document.addEventListener('visibilitychange',visibility);
  return()=>{active?.abort();window.removeEventListener(assignedVehicleRefresh,refreshAssigned);window.removeEventListener('online',refresh);window.removeEventListener('offline',reset);document.removeEventListener('visibilitychange',visibility);};
 },[token]);
 if(!items.length)return null;
 return <section className="space-y-2" aria-label="รถที่ได้รับสิทธิ์ขับ">
  <h2 className="text-xl font-bold">รถที่ได้รับสิทธิ์ขับ</h2>
  {items.map(i=><article key={i.invitationId} className="relative flex items-start gap-1 rounded-2xl border border-border bg-surface px-3 pb-2.5 pt-1.5"><details className="min-w-0 flex-1">
   <summary className="flex min-h-11 cursor-pointer list-none items-center gap-1.5 text-left [&::-webkit-details-marker]:hidden focus-visible:outline-2 focus-visible:outline-offset-2">
    <span className="min-w-0 flex-1 truncate text-base font-semibold sm:text-lg">{i.vehicle}</span>
    <ChevronDown className="shrink-0 text-action-ink" size={18} aria-hidden="true"/>
   </summary>
   <div className="space-y-2 border-t border-border p-3">
    <p className="text-sm">คุณได้รับสิทธิ์ขับรถคันนี้ ไม่ได้เป็นเจ้าของรถ</p>
    <OwnerAndroidDownload token={token} scope={{kind:'PERSONAL_GUEST',scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId}}/>
   </div>
  </details>
  {homeShareEnabled()&&<HomeShareCard key={accountId+':'+i.periodId+':'+i.invitationId} token={token} accountId={accountId} vehicleName={i.vehicle}
   scope={{kind:'PERSONAL_GUEST',scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId}}
   offlineStopLink={personalGuestPhoneLink({scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId},'stop')}
   download={<OwnerAndroidDownload onDemand token={token} scope={{kind:'PERSONAL_GUEST',scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId}}/>}/>}
  </article>)}
 </section>;
}

export function OwnerAndroidDownload({scope,token,onDemand=false}:{scope:Scope;token:string;onDemand?:boolean}){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const [offer,setOffer]=useState<'install'|'update'|'unknown'|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState(false),[requestedInstall,setRequestedInstall]=useState(false);
 const enabled=downloadEnabled();
 const request=(action:'check'|'download',signal:AbortSignal)=>fetch('/api/vehicles/android-app',{method:'POST',cache:'no-store',redirect:'error',signal,
  headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,kind,vehicleId,periodId,scopeId})});
 useEffect(()=>{
  setOffer(null);setError(false);setRequestedInstall(false);
  if(!enabled)return;
  let active:AbortController|undefined;
  const refresh=()=>{
   if(document.visibilityState==='hidden')return;
   active?.abort();
   const c=new AbortController();active=c;
   void (async()=>{
    const installed=await checkSmartCarAndroidApp(navigator,import.meta.env.VITE_SCC_HOME_SHARE_ANDROID_ASSOCIATION_VERIFIED==='true');
    if(c.signal.aborted)return;
    if(installed.status==='unknown'&&!onDemand){setOffer(null);return;}
    try{
     const r=await request('check',AbortSignal.any([c.signal,AbortSignal.timeout(8000)]));
     const info=r.ok?await r.json():null;
     if(c.signal.aborted)return;
     setOffer(androidOffer(info?.status==='ready',info?.release,installed,onDemand));
    }catch{if(!c.signal.aborted)setOffer(null);}
   })();
  };
  refresh();
  document.addEventListener('visibilitychange',refresh);window.addEventListener('pageshow',refresh);
  return()=>{active?.abort();document.removeEventListener('visibilitychange',refresh);window.removeEventListener('pageshow',refresh);};
 },[enabled,kind,vehicleId,periodId,scopeId,token,onDemand]);
 async function download(){
  setBusy(true);setError(false);
  try{
   const r=await request('download',AbortSignal.timeout(12000));
   if(!r.ok||r.headers.get('Content-Type')?.split(';')[0]!==mime)throw Error('Unavailable');
   const release=supportedDownloads.find(x=>r.headers.get('Content-Disposition')==='attachment; filename="'+x.filename+'"');
   if(!release)throw Error('Unknown APK release');
   const apk=await r.blob();if(apk.size!==release.bytes)throw Error('Invalid APK');
   const url=URL.createObjectURL(apk);
   const link=document.createElement('a');link.href=url;link.download=release.filename;
   document.body.appendChild(link);link.click();link.remove();setRequestedInstall(false);
   window.setTimeout(()=>URL.revokeObjectURL(url),30_000);
  }catch{setError(true);}finally{setBusy(false);}
 }
 if(!enabled||!offer)return null;
 if(offer==='unknown'&&!requestedInstall)return <button type="button" className="min-h-11 text-xs text-action-ink underline" onClick={()=>setRequestedInstall(true)}>ยังไม่มีแอป Android?</button>;
 return <div className="space-y-1">
   <button type="button" disabled={busy} className="inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink" onClick={()=>void download()}>
    <Download size={16} aria-hidden="true"/>{busy?'กำลังดาวน์โหลด…':offer==='update'?'อัปเดตแอป Android':'ดาวน์โหลดแอปสำหรับ Android'}
   </button>
   {error&&<p role="alert" className="text-sm text-error">ดาวน์โหลดไม่ได้ กรุณาลองใหม่จากหน้ารถ</p>}
  </div>;
}
