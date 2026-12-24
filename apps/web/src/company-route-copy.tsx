import {lazy,Suspense,useEffect,useRef,useState,type FormEvent} from 'react';
import type {VehicleLocationScope} from './vehicle-location-model';
const MapView=lazy(()=>import('./street-location-map').then(x=>({default:x.StreetLocationMap})));
type Source={id:string;name:string;vehicleLabel:string};
type Preview={id:string;name:string;alignment:[number,number][];shapeChecksum:string};
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const shape=(v:unknown):v is [number,number][]=>Array.isArray(v)&&v.length>=2&&v.length<=384&&v.every(p=>Array.isArray(p)&&p.length===2&&p.every(Number.isFinite)&&Math.abs(p[0])<=80&&Math.abs(p[1])<=180);
const errorText=(e:unknown)=>e instanceof Error&&e.message==='name_exists'?'รถคันนี้มีชื่อเส้นทางดังกล่าวแล้ว กรุณาตั้งชื่อใหม่':e instanceof Error&&e.message==='route_limit'?'รถคันนี้บันทึกได้สูงสุด 20 เส้นทาง':e instanceof Error&&e.message==='denied'?'ไม่มีสิทธิ์ใช้เส้นทางนี้แล้ว':e instanceof Error&&e.message==='conflict'?'ข้อมูลเปลี่ยนแล้ว กรุณาเลือกเส้นทางใหม่':'ยังไม่สามารถใช้เส้นทางจากรถคันอื่นได้ กรุณาลองใหม่';
export function CompanyRouteCopy({token,scope,onCopied}:{token:string;scope:VehicleLocationScope;onCopied:(id:string)=>void}){
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[msg,setMsg]=useState('');
 const [search,setSearch]=useState(''),[appliedSearch,setAppliedSearch]=useState('');
 const [sources,setSources]=useState<Source[]>([]),[next,setNext]=useState<string|null>(null),[loaded,setLoaded]=useState(false);
 const [preview,setPreview]=useState<Preview|null>(null),[name,setName]=useState(''),[mapReady,setMapReady]=useState(false),[mapError,setMapError]=useState(false);
 const abort=useRef<AbortController|null>(null);
 const {kind,vehicleId,periodId,scopeId}=scope;
 const btn='min-h-11 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink';
 const input='w-full min-h-11 rounded-lg border border-border bg-background p-2 text-sm';
 const call=async(details:object,signal:AbortSignal)=>{
  const r=await fetch('/api/vehicles/owner-position-history-routine-company-copy',{method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({scope:{kind,vehicleId,periodId,scopeId},details}),signal:AbortSignal.any([signal,AbortSignal.timeout(10000)])});
  const j=await r.json();if(!r.ok||j.status!=='ready')throw Error(j.status??'unavailable');
  if(!j.scope||j.scope.kind!==kind||j.scope.vehicleId!==vehicleId||j.scope.periodId!==periodId||j.scope.scopeId!==scopeId)throw Error('unavailable');return j;
 };
 const run=async(work:(signal:AbortSignal)=>Promise<void>)=>{
  abort.current?.abort();const c=new AbortController();abort.current=c;setBusy(true);setMsg('');
  try{await work(c.signal);}catch(e){if(!c.signal.aborted)setMsg(errorText(e));}finally{if(!c.signal.aborted)setBusy(false);}
 };
 const resetPreview=()=>{setPreview(null);setName('');setMapReady(false);setMapError(false);};
 const load=(q:string,after:string|null)=>void run(async signal=>{
  if(!after){resetPreview();setLoaded(false);setSources([]);setNext(null);}
  const r=await call({action:'company-list',search:q,after},signal);
  if(!Array.isArray(r.routes)||r.routes.length>50||r.routes.some((x:Source)=>!uuid(x.id)||typeof x.name!=='string'||typeof x.vehicleLabel!=='string')||typeof r.hasMore!=='boolean'||(r.hasMore?!uuid(r.nextAfter):r.nextAfter!==null))throw Error('unavailable');
  if(signal.aborted)return;
  setSources(old=>after?[...old,...r.routes.filter((x:Source)=>!old.some(y=>y.id===x.id))]:r.routes);setNext(r.nextAfter);setAppliedSearch(q);setLoaded(true);
 });
 useEffect(()=>{abort.current?.abort();setOpen(false);setBusy(false);setMsg('');setSearch('');setSources([]);setLoaded(false);setNext(null);resetPreview();return()=>abort.current?.abort();},[token,kind,vehicleId,periodId,scopeId]);
 if(kind!=='COMPANY'||import.meta.env.VITE_SCC_GPS_COMPANY_ROUTE_COPY_ENABLED!=='true')return null;
 const close=()=>{abort.current?.abort();setOpen(false);setBusy(false);setMsg('');setSearch('');setSources([]);setLoaded(false);setNext(null);resetPreview();};
 return <div className="space-y-2">
  <button type="button" className={btn} aria-expanded={open} onClick={()=>{if(open)close();else{setOpen(true);load('',null);}}}>{open?'ปิดเลือกเส้นทางจากรถอื่น':'ใช้เส้นทางจากรถคันอื่น'}</button>
  {open&&<section aria-label="ใช้เส้นทางจากรถคันอื่น" className="space-y-2 rounded-lg border border-border p-3">
   <p className="text-xs text-muted-foreground">เลือกรถในบริษัทเดียวกัน บันทึกเป็นสำเนาเฉพาะรถคันนี้ ไม่เปลี่ยนเส้นทางหรือการเฝ้าระวังของคันเดิม</p>
   {msg&&<p role="status" className="text-sm">{msg}</p>}
   <form className="flex gap-2" onSubmit={(e:FormEvent)=>{e.preventDefault();load(search.trim(),null);}}>
    <input className={input} aria-label="ค้นหารถหรือชื่อเส้นทาง" placeholder="ค้นหารถหรือเส้นทาง" maxLength={100} value={search} onChange={e=>setSearch(e.target.value)}/><button type="submit" className={btn} disabled={busy}>ค้นหา</button>
   </form>
   {loaded&&sources.length===0&&<p className="text-sm text-muted-foreground">ไม่พบเส้นทางของรถคันอื่น</p>}
   {sources.length>0&&<ul className="max-h-60 overflow-auto space-y-1">{sources.map(s=><li key={s.id}>
    <button type="button" className="min-h-11 w-full text-left rounded-lg border border-border px-3 py-2 text-sm" disabled={busy} onClick={()=>void run(async signal=>{
     resetPreview();const p=await call({action:'company-preview',sourceRouteId:s.id},signal);
     if(p.sourceRouteId!==s.id||!shape(p.alignment)||!hash(p.shapeChecksum)||typeof p.name!=='string')throw Error('unavailable');
     if(!signal.aborted){setPreview({id:s.id,name:p.name,alignment:p.alignment,shapeChecksum:p.shapeChecksum});setName(p.name);}
    })}><span className="font-medium block">{s.name}</span><span className="text-xs text-muted-foreground">{s.vehicleLabel}</span></button>
   </li>)}</ul>}
   {next&&<button type="button" className={btn} disabled={busy} onClick={()=>load(appliedSearch,next)}>แสดงเพิ่มเติม</button>}
   {preview&&<div className="space-y-2">
    <p className="text-sm font-medium">ตรวจสอบเส้นทางที่จะใช้กับรถคันนี้</p>
    {import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapError&&<Suspense fallback={<p>กำลังเปิดแผนที่</p>}><MapView key={preview.id} point={null} fresh={false} source="osm-standard" route={preview.alignment} fitRoute onReady={()=>setMapReady(true)} onUnavailable={()=>{setMapError(true);setMapReady(false);}}/></Suspense>}
    {mapError&&<p>เปิดแผนที่ไม่สำเร็จ กรุณาเลือกใหม่ก่อนบันทึก</p>}
    <label className="block text-sm">ชื่อเส้นทางสำหรับรถคันนี้<input className={input} maxLength={80} value={name} onChange={e=>setName(e.target.value)}/></label>
    <button type="button" className={btn} disabled={busy||!mapReady||!name.trim()} onClick={()=>void run(async signal=>{
     const p=await call({action:'company-copy',sourceRouteId:preview.id,name:name.trim(),shapeChecksum:preview.shapeChecksum},signal);
     if(!uuid(p.savedRoute?.id))throw Error('unavailable');
     if(!signal.aborted){close();onCopied(p.savedRoute.id);}
    })}>บันทึกสำเนาเส้นทาง</button>
   </div>}
  </section>}
 </div>;
}