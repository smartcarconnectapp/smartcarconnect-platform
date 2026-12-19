import { useEffect, useId, useState } from 'react';
import { MapPin } from 'lucide-react';
import { B09OwnerLiveMap } from './b09-owner-live-map';
import type { LocationPoint } from './b09-location-model';

const origin='https://scc-b09-integrated-web-staging.vercel.app';
const pilot={garage:'48932c9c-9bce-448c-ad1a-5839ab0f8017',vehicle:'56e64323-fd12-4e67-b199-11825618b18c',period:'41226043-0ea4-4b0c-b740-9f8209b70a07'};
const liveEnabled=import.meta.env.VITE_SCC_B09_VIGO_LIVE_ENABLED==='true';
const androidLink='https://scc-b09-online-field-staging.onrender.com/b09/durable-android#action=vigo-gps';
type Reading={status:'closed'|'waiting'|'receiving'|'stale';point:LocationPoint|null};
function decode(raw:unknown):Reading {
 if(!raw||typeof raw!=='object')throw Error();
 const d=raw as Record<string,unknown>;
 if(d.status!=='closed'&&d.status!=='waiting'&&d.status!=='receiving'&&d.status!=='stale')throw Error();
 const p=d.latest;
 if(p===undefined&&d.status!=='receiving')return {status:d.status,point:null};
 if(!p||typeof p!=='object'||(d.status!=='receiving'&&d.status!=='stale'))throw Error();
 const x=p as Record<string,unknown>;
 const num=(v:unknown,min:number,max:number):v is number=>typeof v==='number'&&Number.isFinite(v)&&v>=min&&v<=max;
 if(typeof x.occurredAt!=='string'||!Number.isFinite(Date.parse(x.occurredAt))||
    !num(x.latitude,-90,90)||!num(x.longitude,-180,180)||!num(x.accuracyMeters,0,10000))throw Error();
 return {status:d.status,point:{occurredAt:x.occurredAt,latitude:x.latitude,longitude:x.longitude,accuracyMeters:x.accuracyMeters}};
}
const sample:LocationPoint={latitude:13.7563,longitude:100.5018,accuracyMeters:20,occurredAt:'2026-12-01T03:00:00.000Z'};
type Access = {token:string;garageId:string;vehicleId:string;periodId:string};
type Snapshot={status?:unknown;garageId?:unknown;selectedVehicleId?:unknown;vehicles?:unknown};
function matches(data:Snapshot){
 return data?.status==='ready'&&data.garageId===pilot.garage&&data.selectedVehicleId===pilot.vehicle&&Array.isArray(data.vehicles)&&
   data.vehicles.some(v=>v?.id===pilot.vehicle&&v?.periodId===pilot.period&&v?.status==='ACTIVE');
}
export function B09StagingVigoMap(props:Access) {
 if(window.location.origin!==origin||!props.token||props.garageId!==pilot.garage||props.vehicleId!==pilot.vehicle||props.periodId!==pilot.period)return null;
 return <Pilot token={props.token}/>;
}
function Pilot({token}:{token:string}){
 const [open,setOpen]=useState(false);
 const [result,setResult]=useState<{token:string;status:'allowed'|'denied';reading?:Reading}|null>(null);
 const id=useId();
 useEffect(()=>{
  if(!open)return;
  let active=true, request:AbortController|null=null;
  const check=async()=>{
   if(request)return;
   if(!navigator.onLine){setResult({token,status:'denied'});return;}
   const c=new AbortController(); request=c;
   const time=window.setTimeout(()=>c.abort(),8000);
   try{
    const response=await fetch('/api/garage',{method:'GET',headers:{Authorization:'Bearer '+token},cache:'no-store',redirect:'error',signal:c.signal});
    const allowed=response.ok&&matches(await response.json() as Snapshot);
    if(!allowed){if(active)setResult({token,status:'denied'});return;}
    if(!liveEnabled){if(active)setResult({token,status:'allowed'});return;}
    const res=await fetch('/api/b09/vigo-gps/latest',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:'{}',cache:'no-store',redirect:'error',signal:c.signal});
    if(!res.ok)throw Error();
    const reading=decode(await res.json());
    if(active)setResult({token,status:'allowed',reading});
   }catch{if(active)setResult({token,status:'denied'});}
   finally{window.clearTimeout(time);request=null;}
  };
  const loseConnection=()=>{request?.abort();setResult({token,status:'denied'});};
  const focus=()=>{if(document.visibilityState==='visible')void check();};
  void check();
  const poll=window.setInterval(()=>{if(document.visibilityState==='visible')void check();},15000);
  window.addEventListener('offline',loseConnection);
  window.addEventListener('online',focus);
  document.addEventListener('visibilitychange',focus);
  return ()=>{
   active=false;request?.abort();window.clearInterval(poll);
   window.removeEventListener('offline',loseConnection);window.removeEventListener('online',focus);
   document.removeEventListener('visibilitychange',focus);
  };
 },[open,token]);
 const status=result?.token===token?result.status:null;
 const reading=result?.token===token?result.reading:null;
 return <div className="space-y-2">
  <button type="button" aria-label="แผนที่ตำแหน่งรถ (ทดสอบ)" aria-expanded={open} aria-controls={id}
   className="inline-flex min-h-11 items-center gap-2 rounded-lg border border-border px-3 text-sm font-semibold"
   onClick={()=>{setResult(null);setOpen(v=>!v);}}>
   <MapPin size={18} aria-hidden="true"/> ดูตำแหน่ง
  </button>
  <section id={id} hidden={!open} aria-label="แผนที่จากหน้ารถ Vigo บน Staging" className="space-y-3 rounded-xl border border-border bg-surface p-4">
   {!status&&<p role="status">กำลังตรวจสิทธิ์จาก SmartCarConnect…</p>}
   {status==='denied'&&<p role="status">ยังยืนยันสิทธิ์ของรถคันนี้ไม่ได้ จึงไม่แสดงแผนที่</p>}
   {open&&status==='allowed'&&liveEnabled&&reading&&<>
     {/Android/i.test(navigator.userAgent)&&<a className="inline-flex min-h-11 items-center font-semibold underline" href={androidLink} referrerPolicy="no-referrer">เปิดสวิตช์แชร์ตำแหน่งบนโทรศัพท์</a>}
     <p role="status" className="text-sm">{reading.status==='closed'?'ยังไม่ได้แชร์ตำแหน่ง หรือรอบทดสอบปิดแล้ว':reading.status==='waiting'?'เปิดแชร์แล้ว รอพิกัดจากโทรศัพท์':reading.status==='stale'?'ยังไม่ได้รับพิกัดใหม่จากโทรศัพท์':'ได้รับพิกัดจากโทรศัพท์แล้ว'}</p>
     {reading.point&&<><B09OwnerLiveMap point={reading.point} fresh={reading.status==='receiving'}/><p className="text-sm">เวลาของพิกัด: <time dateTime={reading.point.occurredAt}>{new Date(reading.point.occurredAt).toLocaleTimeString('th-TH',{timeZone:'Asia/Bangkok'})} น.</time></p></>}
   </>}
   {open&&status==='allowed'&&!liveEnabled&&<>
     <p className="rounded-lg bg-amber-50 p-2 text-sm text-amber-950">ยืนยันสิทธิ์จากบัญชีเจ้าของรถแล้ว · หมุดนี้เป็นพิกัดจำลอง ไม่มีการรับ GPS จริง</p>
     <B09OwnerLiveMap point={sample} fresh={false} demo/>
   </>}
  </section>
 </div>;
}
