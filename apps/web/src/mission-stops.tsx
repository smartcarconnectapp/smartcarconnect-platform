import {lazy,Suspense,useEffect,useRef,useState} from 'react';
import type {LocationPoint,VehicleLocationScope} from './vehicle-location-model';
const StreetMap=lazy(()=>import('./street-location-map').then(m=>({default:m.StreetLocationMap})));
const enabled=import.meta.env.VITE_SCC_OWNER_MISSION_STOPS_ENABLED==='true';
type Stop={id:string;label:string;latitude:number;longitude:number;radiusMeters:number;dwellMinutes:number;notifyOverrun:boolean};
type Status={label:string;observedMinutes:number;dwellMinutes:number;observedAt:string};
type Payload={stops:Stop[];missionStatus:Status|null};
const valid=(s:Stop)=>s.label.trim().length>0&&s.label.trim().length<=80&&Number.isFinite(s.latitude)&&Math.abs(s.latitude)<=85&&Number.isFinite(s.longitude)&&Math.abs(s.longitude)<=180&&Number.isInteger(s.radiusMeters)&&s.radiusMeters>=25&&s.radiusMeters<=2000&&Number.isInteger(s.dwellMinutes)&&s.dwellMinutes>=5&&s.dwellMinutes<=480;
const time=new Intl.DateTimeFormat('th-TH',{hour:'2-digit',minute:'2-digit',timeZone:'Asia/Bangkok'});
async function call(token:string,scope:VehicleLocationScope,stops:Stop[]|null,signal:AbortSignal):Promise<Payload>{
 const {kind,scopeId,vehicleId,periodId}=scope;
 const r=await fetch('/api/vehicles/owner-stationary-alerts',{method:'POST',cache:'no-store',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
  body:JSON.stringify({action:stops===null?'mission-get':'mission-set',kind,scopeId,vehicleId,periodId,...(stops===null?{}:{stops})}),signal});
 if(!r.ok)throw Error('mission');
 const j=await r.json();if(j.status!=='ready'||!Array.isArray(j.stops)||j.stops.length>20||!j.stops.every(valid))throw Error('mission');
 return {stops:j.stops,missionStatus:j.missionStatus??null};
}
export function MissionStops({token,scope,point}:{token:string;scope:VehicleLocationScope;point:LocationPoint|null}){
 const key=[scope.kind,scope.scopeId,scope.vehicleId,scope.periodId].join(':');
 const [open,setOpen]=useState(false),[payload,setPayload]=useState<Payload|null>(null),[draft,setDraft]=useState<Stop|null>(null);
 const [message,setMessage]=useState(''),[busy,setBusy]=useState(false),[choose,setChoose]=useState(false),[mapError,setMapError]=useState(false);
 const [manualCoordinates,setManualCoordinates]=useState(false);
 const controller=useRef<AbortController|null>(null);
 const generation=useRef(0);
 const locationRequest=useRef(0),locationPending=useRef(false);
 const [locating,setLocating]=useState(false),[locationMessage,setLocationMessage]=useState('');
 const cancelLocation=()=>{locationRequest.current++;locationPending.current=false;setLocating(false);setLocationMessage('');};
 useEffect(()=>{setOpen(false);setPayload(null);setDraft(null);setChoose(false);setMessage('');},[key,token]);
 useEffect(()=>{
  const n=++generation.current;cancelLocation();setBusy(false);setPayload(null);setDraft(null);setChoose(false);setMessage('');
  if(!enabled||!open)return;
  const c=new AbortController();controller.current=c;
  void call(token,scope,null,AbortSignal.any([c.signal,AbortSignal.timeout(8000)]))
   .then(p=>{if(n===generation.current)setPayload(p);}).catch(()=>{if(n===generation.current&&!c.signal.aborted)setMessage('ยังโหลดจุดจอดไม่ได้ ลองปิดแล้วเปิดใหม่');});
  return()=>{generation.current++;locationRequest.current++;locationPending.current=false;controller.current?.abort();controller.current=null;};
 },[open,key,token]);
 if(!enabled||(scope.kind==='COMPANY'&&scope.fleetUseId))return null;
 const edit=(s:Stop)=>{cancelLocation();setDraft(s);setChoose(false);setManualCoordinates(false);setMapError(false);setMessage('');};
 const update=(change:Partial<Stop>)=>{
  if('latitude'in change||'longitude'in change||'radiusMeters'in change)cancelLocation();
  setDraft(s=>s?{...s,...change}:s);
 };
 const useCurrentPosition=()=>{
  if(!draft||busy||locationPending.current)return;
  if(!window.isSecureContext||!navigator.geolocation){setLocationMessage('เครื่องนี้ไม่รองรับการใช้พิกัดปัจจุบัน กรุณาเลือกจุดบนแผนที่');return;}
  const n=++locationRequest.current,scopeGeneration=generation.current,stopId=draft.id;
  const limit=Number.isFinite(draft.radiusMeters)?Math.min(100,Math.max(25,draft.radiusMeters)):100;
  locationPending.current=true;setLocating(true);setLocationMessage('กำลังขอพิกัดจากเครื่องนี้…');
  const current=()=>n===locationRequest.current&&scopeGeneration===generation.current&&locationPending.current;
  const finish=()=>{locationPending.current=false;setLocating(false);};
  const fail=(message:string)=>{if(!current())return;finish();setLocationMessage(message);};
  try{
   // One explicit request only. Do not start GPS sharing, watchPosition, or send any coordinates to the server here.
   navigator.geolocation.getCurrentPosition(position=>{
    if(!current())return;
    const {latitude,longitude,accuracy}=position.coords;
    if(!Number.isFinite(latitude)||Math.abs(latitude)>85||!Number.isFinite(longitude)||Math.abs(longitude)>180||
       !Number.isFinite(accuracy)||accuracy<0||!Number.isFinite(position.timestamp)||Math.abs(Date.now()-position.timestamp)>60000){
     fail('ไม่ได้พิกัดปัจจุบันที่เชื่อถือได้ กรุณาลองใหม่หรือเลือกจุดบนแผนที่');return;
    }
    if(accuracy>limit){fail('พิกัดคลาดเคลื่อนประมาณ '+Math.ceil(accuracy)+' เมตร ยังไม่เหมาะกับรัศมีนี้ กรุณาลองใหม่หรือเลือกจุดบนแผนที่');return;}
    finish();
    setDraft(s=>s?.id===stopId?{...s,latitude:Number(latitude.toFixed(6)),longitude:Number(longitude.toFixed(6))}:s);
    setLocationMessage('ได้พิกัดจากเครื่องนี้แล้ว · คลาดเคลื่อนประมาณ '+Math.ceil(accuracy)+' เมตร ตรวจสอบก่อนบันทึก');
   },error=>fail(error.code===1?'ยังไม่ได้อนุญาตตำแหน่ง ให้เปิดสิทธิ์ตำแหน่งของเบราว์เซอร์แล้วลองใหม่':'หาตำแหน่งปัจจุบันไม่ได้ กรุณาลองใหม่หรือเลือกจุดบนแผนที่'),
   {enableHighAccuracy:true,maximumAge:0,timeout:15000});
  }catch{fail('หาตำแหน่งปัจจุบันไม่ได้ กรุณาลองใหม่หรือเลือกจุดบนแผนที่');}
 };
 const save=async(stops:Stop[])=>{
  if(controller.current?.signal.aborted||busy||locationPending.current||!payload||stops.length>20||!stops.every(valid))return;
  const n=generation.current,c=new AbortController();controller.current=c;cancelLocation();setBusy(true);setMessage('');
  try{const saved=await call(token,scope,stops,AbortSignal.any([c.signal,AbortSignal.timeout(8000)]));
   if(n===generation.current){setPayload(saved);setDraft(null);setChoose(false);setMessage('บันทึกจุดจอดแล้ว');}
  }catch{if(n===generation.current)setMessage('ยังบันทึกไม่ได้ ลองอีกครั้ง');}
  finally{if(n===generation.current)setBusy(false);}
 };
 const button='min-h-11 rounded-lg border border-border px-3 text-sm';
 return <section className="space-y-2" aria-label="จุดจอดภารกิจ">
  <button type="button" aria-expanded={open} className={button} onClick={()=>setOpen(v=>!v)}>จุดจอดภารกิจ</button>
  {open&&<div className="space-y-3 rounded-xl border border-border p-3">
   <p className="text-sm text-muted-foreground">เพิ่มสถานที่ที่รถจอดทำงานได้ เช่น โรงแรมหรือจุดส่งของ กำหนดระยะและเวลาตามงานได้</p>
   {payload&&<>{payload.missionStatus&&<p className="rounded-lg bg-accent p-2 text-sm">อยู่ที่ {payload.missionStatus.label} · {payload.missionStatus.observedMinutes} / {payload.missionStatus.dwellMinutes} นาที · ตรวจล่าสุด {time.format(new Date(payload.missionStatus.observedAt))}</p>}
    {payload.stops.length===0?(!draft&&<p className="text-sm">ยังไม่มีจุดจอดภารกิจ</p>):<ul className="space-y-2">{payload.stops.map(s=><li key={s.id} className="flex items-center justify-between gap-2 border-b border-border py-2">
     <div className="min-w-0"><p className="truncate font-medium">{s.label}</p><p className="text-xs text-muted-foreground">{s.radiusMeters} ม. · {s.dwellMinutes} นาที · {s.notifyOverrun?'เตือนเมื่อเกินเวลา':'ไม่เตือนในจุดนี้'}</p></div>
     <button type="button" className={button} disabled={busy} onClick={()=>edit(s)}>แก้ไข</button>
    </li>)}</ul>}
    {!draft&&payload.stops.length<20&&<button type="button" className={button} disabled={busy} onClick={()=>edit({id:crypto.randomUUID(),label:'',latitude:NaN,longitude:NaN,radiusMeters:100,dwellMinutes:30,notifyOverrun:false})}>+ เพิ่มจุดจอด</button>}
   </>}
   {!payload&&!message&&<p role="status" className="text-sm">กำลังโหลดจุดจอด…</p>}
   {draft&&payload&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(!valid(draft))return;void save([...payload.stops.filter(s=>s.id!==draft.id),{...draft,label:draft.label.trim()}]);}}>
    <fieldset disabled={busy} className="space-y-2">
     <label className="block text-sm">ชื่อจุดจอด<input required maxLength={80} className="mt-1 block min-h-11 w-full rounded border border-border bg-surface px-2" value={draft.label} onChange={e=>update({label:e.target.value})}/></label>
     <div className="space-y-1"><p className="font-medium text-sm">ตำแหน่งจุดจอด</p><p className="text-xs text-muted-foreground">เลือกพิกัดด้วยโทรศัพท์หรือจากแผนที่ ไม่จำเป็นต้องกรอกตัวเลข</p></div>
     <div className="grid gap-2 sm:flex sm:flex-wrap"><button type="button" className={button+" bg-accent font-medium"} disabled={locating} onClick={useCurrentPosition}>{locating?'กำลังหาพิกัด…':'ใช้พิกัดปัจจุบัน'}</button><button type="button" className={button} onClick={()=>{cancelLocation();setChoose(v=>!v);setMapError(false);}}>{choose?'ปิดแผนที่เลือกจุด':'เลือกจุดบนแผนที่'}</button>
      {point&&<button type="button" className={button} onClick={()=>update({latitude:point.latitude,longitude:point.longitude})}>ใช้พิกัดรถล่าสุด</button>}</div>
     {choose&&<Suspense fallback={<p role="status">กำลังเปิดแผนที่</p>}><StreetMap point={Number.isFinite(draft.latitude)&&Number.isFinite(draft.longitude)?{latitude:draft.latitude,longitude:draft.longitude,accuracyMeters:draft.radiusMeters||0}:point} fresh={false} source="osm-standard" onUnavailable={()=>setMapError(true)} onChoose={([latitude,longitude])=>update({latitude,longitude})}/></Suspense>}
     {locationMessage&&<p role="status" className="text-sm">{locationMessage}</p>}{mapError&&<p role="status" className="text-sm">โหลดแผนที่ไม่ได้ ยังสามารถกรอกพิกัดได้</p>}
     <p role="status" className={'text-xs '+(Number.isFinite(draft.latitude)&&Number.isFinite(draft.longitude)?'text-action-ink':'text-muted-foreground')}>{Number.isFinite(draft.latitude)&&Number.isFinite(draft.longitude)?'เลือกพิกัดแล้ว ตรวจสอบก่อนบันทึก':'ยังไม่ได้เลือกพิกัด'}</p>
     <button type="button" className="min-h-11 text-sm underline text-action-ink" aria-expanded={manualCoordinates} onClick={()=>setManualCoordinates(x=>!x)}>{manualCoordinates?'ซ่อนตัวเลขพิกัด':'กรอกพิกัดเอง'}</button>
     {manualCoordinates&&<div className="grid grid-cols-2 gap-2"><label className="min-w-0 text-sm">ละติจูด<input required type="number" min="-85" max="85" step="any" className="mt-1 min-h-11 w-full rounded border border-border bg-surface px-2" value={Number.isFinite(draft.latitude)?draft.latitude:''} onChange={e=>update({latitude:e.target.valueAsNumber})}/></label>
     <label className="min-w-0 text-sm">ลองจิจูด<input required type="number" min="-180" max="180" step="any" className="mt-1 min-h-11 w-full rounded border border-border bg-surface px-2" value={Number.isFinite(draft.longitude)?draft.longitude:''} onChange={e=>update({longitude:e.target.valueAsNumber})}/></label></div>}
     <p className="font-medium text-sm">ขอบเขตและเวลาจอด</p>
     <div className="grid grid-cols-2 gap-2"><label className="min-w-0 text-sm">รัศมี (เมตร)<input required type="number" min="25" max="2000" step="1" className="mt-1 min-h-11 w-full rounded border border-border bg-surface px-2" value={Number.isFinite(draft.radiusMeters)?draft.radiusMeters:''} onChange={e=>update({radiusMeters:e.target.valueAsNumber})}/></label>
     <label className="text-sm">เวลาภารกิจ (นาที)<input required type="number" min="5" max="480" step="1" className="mt-1 min-h-11 w-full rounded border border-border bg-surface px-2" value={Number.isFinite(draft.dwellMinutes)?draft.dwellMinutes:''} onChange={e=>update({dwellMinutes:e.target.valueAsNumber})}/></label></div>
     <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.notifyOverrun} onChange={e=>update({notifyOverrun:e.target.checked})}/>แจ้งเตือนหากเกินเวลาภารกิจ</label>
     <div className="grid gap-2 sm:flex sm:flex-wrap"><button className={button+' bg-accent font-semibold disabled:opacity-50'} type="submit" disabled={locating||!valid(draft)}>บันทึกจุดจอด</button>
      <button type="button" className={button} onClick={()=>{cancelLocation();setDraft(null);setChoose(false);}}>ยกเลิก</button>
      {payload.stops.some(s=>s.id===draft.id)&&<button type="button" className={button} onClick={()=>{if(window.confirm('นำจุดจอดนี้ออกจากรายการหรือไม่?'))void save(payload.stops.filter(s=>s.id!==draft.id));}}>ลบจุดจอด</button>}</div>
    </fieldset>
   </form>}
   {message&&<p role="status" className="text-sm">{message}</p>}
  </div>}
 </section>;
}
