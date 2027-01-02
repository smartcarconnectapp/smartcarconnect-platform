import {locationRequest} from './history-access';
import {lazy,Suspense,useEffect,useRef,useState} from 'react';
import type {VehicleLocationScope} from './vehicle-location-model';
import {RoutinePushToggle} from './routine-push-toggle';
import {CompanyRouteCopy} from './company-route-copy';
const MapView=lazy(()=>import('./street-location-map').then(x=>({default:x.StreetLocationMap})));
type Line=[number,number][];
type Saved={id:string;name:string;alignment:Line};
type Notice={id:string;routeName:string;observedAt:string;distanceMeters:number;toleranceMeters:number;acknowledgedAt:string|null};
type Policy={routeId:string|null;toleranceMeters:number;notices:Notice[]};
type Preview={alignment:Line;shapeChecksum:string;pointCount:number};
const fmt=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Bangkok'});
const shape=(v:unknown):v is Line=>Array.isArray(v)&&v.length>=2&&v.length<=384&&v.every(p=>Array.isArray(p)&&p.length===2&&p.every(Number.isFinite)&&Math.abs(p[0])<=80&&Math.abs(p[1])<=180);
const failure=(s:string)=>s==='trip_incomplete'?'รอบนี้มีพิกัดไม่ครบหรือคุณภาพไม่เพียงพอ กรุณาเลือกรอบอื่น':s==='route_too_complex'?'เส้นทางนี้ซับซ้อนเกินขนาดที่บันทึกได้ กรุณาเลือกรอบสั้นกว่า':s==='name_exists'?'มีชื่อเส้นทางนี้แล้ว':s==='route_limit'?'บันทึกได้สูงสุด 20 เส้นทางต่อรถ':s==='conflict'?'ข้อมูลเปลี่ยนแล้ว กรุณาตรวจเส้นทางใหม่':'ไม่สามารถดำเนินการได้ กรุณาลองอีกครั้ง';
export function RoutineRoute({token,scope,roundKey}:{token:string;scope:VehicleLocationScope;roundKey:string|null}){
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[msg,setMsg]=useState('');
 const [routes,setRoutes]=useState<Saved[]>([]),[policy,setPolicy]=useState<Policy|null>(null),[pending,setPending]=useState(''),[tolerance,setTolerance]=useState(200);
 const [preview,setPreview]=useState<Preview|null>(null),[name,setName]=useState(''),[mapReady,setMapReady]=useState(false),[mapError,setMapError]=useState(false);
 const abort=useRef<AbortController|null>(null);
 const {kind,vehicleId,periodId,scopeId}=scope;
 const call=async(details:object,policyCall=false,signal:AbortSignal)=>{
  const r=await locationRequest(scope,token,'/api/vehicles/owner-position-history-routine-'+(policyCall?'policy':'route'),{method:'POST',cache:'no-store',redirect:'error',
   headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({scope:{kind,vehicleId,periodId,scopeId},details}),signal:AbortSignal.any([signal,AbortSignal.timeout(15000)])});
  const j=await r.json();if(!r.ok||j.status!=='ready')throw Error(j.status??'unavailable');
  if(!j.scope||j.scope.kind!==kind||j.scope.vehicleId!==vehicleId||j.scope.periodId!==periodId||j.scope.scopeId!==scopeId)throw Error('unavailable');return j;
 };
 const refresh=async(signal:AbortSignal)=>{
  const [a,b]=await Promise.all([call({action:'list'},false,signal),call({action:'get'},true,signal)]);
  if(!Array.isArray(a.routes)||!a.routes.every((x:Saved)=>typeof x.id==='string'&&typeof x.name==='string'&&shape(x.alignment))||!Array.isArray(b.notices))throw Error('unavailable');
  if(signal.aborted)return;setRoutes(a.routes);setPolicy(b);setPending(b.routeId??'');setTolerance(b.toleranceMeters);
 };
 const run=async(work:(signal:AbortSignal)=>Promise<void>)=>{
  abort.current?.abort();const c=new AbortController();abort.current=c;setBusy(true);setMsg('');
  try{await work(c.signal);}catch(e){if(!c.signal.aborted)setMsg(failure(e instanceof Error?e.message:''));}
  finally{if(!c.signal.aborted)setBusy(false);}
 };
 useEffect(()=>{setOpen(false);setPolicy(null);setRoutes([]);setPreview(null);setMsg('');return()=>abort.current?.abort();},[token,kind,vehicleId,periodId,scopeId]);
 useEffect(()=>{setPreview(null);setName('');setMapReady(false);setMapError(false);},[roundKey]);
 useEffect(()=>{if(open)void run(refresh);return()=>abort.current?.abort();},[open,roundKey,token,kind,vehicleId,periodId,scopeId]);
 const button='min-h-11 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink';
 const input='min-h-11 w-full rounded-lg border border-border bg-background p-2 text-sm';
 return <section className="space-y-3 rounded-xl border border-border p-3">
  <button className={button+' w-full text-left'} type="button" aria-expanded={open} onClick={()=>setOpen(x=>!x)}>{open?'ซ่อนเส้นทางประจำ':'เส้นทางประจำ / เตือนออกนอกเส้นทาง'}</button>
  {open&&<>
   <div className="rounded-lg bg-accent p-3 space-y-1"><p className="text-sm font-medium">{policy?policy.routeId?'ตั้งค่าเฝ้าระวังไว้: '+(routes.find(r=>r.id===policy.routeId)?.name??'เส้นทางที่บันทึกไว้'):'ยังไม่ได้ตั้งเส้นทางเฝ้าระวัง':'กำลังตรวจสอบเส้นทาง'}</p><p className="text-xs text-muted-foreground">มีผลเมื่อผู้ขับยินยอมและเปิดแชร์รอบใหม่</p></div>
   <p className="text-sm font-medium">1. เลือกรอบเดินทางและบันทึกเส้นทาง</p>
   {!roundKey&&<p className="text-xs text-muted-foreground">เลือกรอบที่ปิดแชร์และมีพิกัดครบก่อน หรือใช้เส้นทางที่บันทึกไว้ด้านล่าง</p>}
   <p className="text-xs text-muted-foreground">เส้นทางที่บันทึกจะยังอยู่แม้ประวัติ GPS เก่าถูกล้าง</p>
   {msg&&<p role="status">{msg}</p>}
   {roundKey&&<button type="button" className={button} disabled={busy} onClick={()=>void run(async signal=>{setPreview(null);setMapReady(false);setMapError(false);const p=await call({action:'preview',roundKey},false,signal);if(!shape(p.alignment)||typeof p.shapeChecksum!=='string')throw Error('unavailable');if(!signal.aborted)setPreview(p);})}>บันทึกรอบนี้เป็นเส้นทางประจำ</button>}
   {preview&&<div className="space-y-2">
    <p className="text-sm">ตรวจสอบแนวเส้นทางจากพิกัดจริง {preview.pointCount} จุด</p>
    {import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapError&&<Suspense fallback={<p>กำลังเปิดแผนที่</p>}><MapView point={null} fresh={false} source="osm-standard" route={preview.alignment} fitRoute onReady={()=>setMapReady(true)} onUnavailable={()=>{setMapError(true);setMapReady(false);}}/></Suspense>}
    {mapError&&<p>เปิดแผนที่ไม่สำเร็จ กรุณาลองใหม่ก่อนบันทึก</p>}
    <label className="block text-sm">ชื่อเส้นทาง<input className={input} value={name} maxLength={80} onChange={e=>setName(e.target.value)} placeholder="เช่น เส้นทางส่งของประจำ"/></label>
    <button type="button" className={button} disabled={busy||!mapReady||!name.trim()} onClick={()=>void run(async signal=>{await call({action:'save',name:name.trim(),roundKey,shapeChecksum:preview.shapeChecksum},false,signal);if(!signal.aborted){setPreview(null);await refresh(signal);setMsg('บันทึกเส้นทางเรียบร้อยแล้ว');}})}>ยืนยันบันทึกเส้นทาง</button>
   </div>}
   {policy&&kind==="COMPANY"&&<CompanyRouteCopy token={token} scope={scope} onCopied={id=>void run(async signal=>{await refresh(signal);if(!signal.aborted){setPending(id);setMsg("บันทึกสำเนาแล้ว หากต้องการเฝ้าระวัง ให้บันทึกการเฝ้าระวังด้านล่าง");}})}/>}
   {policy&&<div className="space-y-2"><p className="text-sm font-medium">2. เลือกเส้นทางและเปิดการเฝ้าระวัง</p>
    <label className="block text-sm">เส้นทางที่เฝ้าระวัง<select className={input} value={pending} onChange={e=>setPending(e.target.value)}><option value="">ไม่เฝ้าระวังเส้นทาง</option>{routes.map(r=><option key={r.id} value={r.id}>{r.name}</option>)}</select></label>
    <label className="block text-sm">ระยะเบี่ยงเบนที่อนุญาต (เมตร)<input type="number" className={input} min={50} max={3000} step={50} value={tolerance} onChange={e=>setTolerance(Number(e.target.value))}/></label>
    <button type="button" className={button} disabled={busy||!Number.isInteger(tolerance)||tolerance<50||tolerance>3000} onClick={()=>void run(async signal=>{await call({action:'set',routeId:pending||null,toleranceMeters:tolerance},true,signal);await refresh(signal);if(!signal.aborted)setMsg(pending?'กำหนดเส้นทางแล้ว มีผลในการแชร์รอบใหม่':'ปิดการเฝ้าระวังแล้ว');})}>บันทึกการเฝ้าระวัง</button>
    <p className="text-xs text-muted-foreground">แจ้งเมื่อออกนอกระยะต่อเนื่อง ไม่แจ้งจากพิกัดคลาดเคลื่อนเพียงจุดเดียว</p>
    <RoutinePushToggle token={token}/>
    <h4 className="font-medium text-sm">ประวัติแจ้งเตือนออกนอกเส้นทาง</h4>
    {policy.notices.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีเหตุออกนอกเส้นทาง</p>:policy.notices.map(n=><div key={n.id} className="rounded-lg border border-border p-2 text-sm"><p>{n.routeName} · {fmt.format(new Date(n.observedAt))}</p><p>ห่างเส้นทางประมาณ {n.distanceMeters} ม. (กำหนด {n.toleranceMeters} ม.)</p>{n.acknowledgedAt?<p>รับทราบแล้ว</p>:<button className={button} disabled={busy} onClick={()=>void run(async signal=>{await call({action:'ack',noticeId:n.id},true,signal);await refresh(signal);})}>รับทราบ</button>}</div>)}
    <button className={button} disabled={busy} onClick={()=>void run(refresh)}>รีเฟรชสถานะ</button>
   </div>}
  </>}
 </section>;
}
