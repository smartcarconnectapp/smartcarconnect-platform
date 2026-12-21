import {lazy,Suspense,useEffect,useMemo,useRef,useState} from 'react';
import {OwnerRouteDraft} from './owner-route-draft';
import {personalRouteWatchStartLink} from './personal-phone-link';
import type {LocationPoint,VehicleLocationScope} from './vehicle-location-model';

type Coordinate=[number,number];
type Fix={lat:number;lng:number;at:string;accuracy:number};
type Trip={id:string;startedAt:string;endedAt:string|null};
type Watch={scope:{kind:string;vehicleId:string;periodId:string;scopeId:string};revision:number;mode:'routine'|'free';route:Coordinate[];activeRoute:Coordinate[];toleranceMeters:number;currentState:string;
 events:{id:string;openedAt:string;closedAt:string|null}[];trips:Trip[];history:Fix[];traceRoute:Coordinate[]};
const meters=(a:Fix,b:Fix)=>Math.hypot((b.lat-a.lat)*111195,(((b.lng-a.lng+540)%360)-180)*111195*Math.cos(a.lat*Math.PI/180));
const MAX_ROUTE_SHAPE_POINTS=384;
function lastLikelyStop(fixes:Fix[]){
 let stop:{from:string;to:string;lat:number;lng:number}|null=null;
 let first:Fix|null=null,last:Fix|null=null;
 for(const p of fixes){
  if(p.accuracy<=0||p.accuracy>30){last=null;first=null;continue;}
  const gap=last?Date.parse(p.at)-Date.parse(last.at):0;
  if(!last||!first||gap<180000||gap>420000||meters(first,p)>40){first=p;}
  if(first&&p!==first&&Date.parse(p.at)-Date.parse(first.at)>=480000)stop={from:first.at,to:p.at,lat:p.lat,lng:p.lng};
  last=p;
 }
 return stop;
}
const Street=lazy(()=>import('./street-location-map').then(m=>({default:m.StreetLocationMap})));
const labels:Record<string,string>={
 not_sharing:'ไม่ได้แชร์ตำแหน่งอยู่',waiting:'รอพิกัดแรก',stale:'ยังไม่ได้รับพิกัดใหม่',
 free:'บันทึกเที่ยวอิสระ ไม่ตรวจออกนอกเส้นทาง',within:'จุดล่าสุดอยู่ในแนวเส้นทาง',
 verify:'รอพิกัดยืนยันอีกครั้ง',insufficient:'ข้อมูลไม่พอประเมินแนวเส้นทาง',
 incident:'พบพิกัดนอกเส้นทางต่อเนื่อง',consent_required:'เที่ยวนี้ยังไม่ได้ยินยอมให้เฝ้าระวัง'
};
const tf=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
const ts=(value:string)=>{const d=new Date(value);return isNaN(d.valueOf())?'ไม่ทราบเวลา':tf.format(d);};
export function OwnerRouteWatch({scope,token,point,onOpenMap}:{scope:VehicleLocationScope;token:string;point:LocationPoint|null;onOpenMap:()=>void}){
 const [data,setData]=useState<Watch|null>(null),[settings,setSettings]=useState(false),[history,setHistory]=useState(false);
 const [trip,setTrip]=useState(''),[trajectory,setTrajectory]=useState<Watch|null>(null);
 const [draw,setDraw]=useState(false),[error,setError]=useState(''),[busy,setBusy]=useState(false);
 const [mode,setMode]=useState<'routine'|'free'>('free'),[route,setRoute]=useState<Coordinate[]>([]),[tolerance,setTolerance]=useState(120);
 const [lat,setLat]=useState(''),[lng,setLng]=useState('');
 const source=import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'?'osm-standard':null;
 const mixed=scope.kind==='COMPANY'&&!!scope.fleetUseId;
 const guided=import.meta.env.VITE_SCC_OWNER_ROUTE_SUGGEST_ENABLED==='true';
 const [editorRevision,setEditorRevision]=useState<number|null>(null);
 const alive=useRef<AbortController|null>(null);
 const sequence=useRef(0);
 const {kind,vehicleId,periodId,scopeId}=scope;
 async function request(details:Record<string,unknown>,signal:AbortSignal){
  const r=await fetch('/api/vehicles/owner-route-watch',{method:'POST',cache:'no-store',redirect:'error',signal:AbortSignal.any([signal,AbortSignal.timeout(7000)]),
   headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({scope:{kind,vehicleId,periodId,scopeId},details})});
  if(details.action==='suggest'&&r.status===404)throw new Error('ระบบเสนอเส้นทางยังไม่เปิดใช้งาน');
  if(details.action==='suggest'&&r.status===422){
   const failure=await r.json();
   throw new Error(failure.status==='trip_incomplete'?'พิกัดเที่ยวนี้ไม่พอสำหรับสร้างแนวที่เชื่อถือได้ ลองเลือกต้นทาง–ปลายทาง':'ยังหาเส้นตามถนนที่ตรวจสอบได้ ลองขยับจุดให้ใกล้ถนนหรือเพิ่มจุดผ่าน');
  }
  if(r.status===409)throw new Error('ข้อมูลเปลี่ยนไปแล้ว กรุณาปิดแล้วเปิดการตั้งค่าใหม่');
  if(!r.ok)throw new Error('ยังตรวจสถานะการเฝ้าระวังไม่ได้');
  const x=await r.json(),s=x?.scope;
  if(x?.status!=='ready'||s?.kind!==kind||s?.vehicleId!==vehicleId||s?.periodId!==periodId||s?.scopeId!==scopeId)throw new Error('สถานะไม่ตรงกับรถที่เลือก');
  return x as Watch;
 }
 useEffect(()=>{
  if(mixed)return;
  const c=new AbortController();alive.current=c;
  let timer:number|undefined;let fetching=false;
  async function refresh(){
   if(c.signal.aborted||fetching||document.visibilityState!=='visible')return;
   fetching=true;
   const n=++sequence.current;
   try{const x=await request({action:'read'},c.signal);if(!c.signal.aborted&&n===sequence.current)setData(x);}
   catch{if(!c.signal.aborted&&n===sequence.current)setData(null);}
   finally{fetching=false;if(!c.signal.aborted)timer=window.setTimeout(()=>void refresh(),15000);}
  }
  const refocus=()=>{if(timer!==undefined)window.clearTimeout(timer);void refresh();};
  document.addEventListener('visibilitychange',refocus);void refresh();
  return()=>{c.abort();if(timer!==undefined)window.clearTimeout(timer);document.removeEventListener('visibilitychange',refocus);};
 },[kind,vehicleId,periodId,scopeId,mixed,token]);
 useEffect(()=>{
  if(!history||!trip||mixed){setTrajectory(null);return;}
  const c=new AbortController();let timer:number|undefined;
  async function load(){
   if(c.signal.aborted||document.visibilityState!=='visible')return;
   try{const next=await request({action:'history',tripId:trip},c.signal);if(!c.signal.aborted)setTrajectory(next);}
   catch{if(!c.signal.aborted)setTrajectory(null);}
   if(!c.signal.aborted)timer=window.setTimeout(()=>void load(),15000);
  }
  const resume=()=>{if(timer!==undefined)window.clearTimeout(timer);void load();};
  document.addEventListener('visibilitychange',resume);setTrajectory(null);void load();
  return()=>{c.abort();if(timer!==undefined)window.clearTimeout(timer);document.removeEventListener('visibilitychange',resume);};
 },[history,trip,mixed,token,vehicleId,periodId,scopeId,kind]);
 const trace=useMemo(()=>{
  const groups:Coordinate[][]=[];
  let previous:number|null=null;
  for(const p of trajectory?.history??[]){
   const at=Date.parse(p.at);
   if(!Number.isFinite(at)||!Number.isFinite(p.lat)||!Number.isFinite(p.lng)||p.accuracy>100){previous=null;continue;}
   if(previous===null||at-previous>420000)groups.push([]);
   groups.at(-1)!.push([p.lat,p.lng]);previous=at;
  }
  return groups;
 },[trajectory?.history]);
 const last=trajectory?.history.at(-1), probableStop=lastLikelyStop(trajectory?.history??[]);
 if(mixed)return null;
 function append(p:Coordinate){
  if(route.length>=MAX_ROUTE_SHAPE_POINTS||Math.abs(p[0])>80||Math.abs(p[1])>180||!p.every(Number.isFinite)){setError('ตรวจพิกัดหรือจำนวนจุด');return;}
  const prev=route.at(-1);
  if(prev&&(Math.abs(p[0]-prev[0])>.1||Math.min(Math.abs(p[1]-prev[1]),360-Math.abs(p[1]-prev[1]))>.1)){setError('จุดห่างกันมาก กรุณาเพิ่มจุดระหว่างทาง');return;}
  setError('');setRoute(v=>[...v,p]);
 }
 async function save(){
  const c=alive.current;
  if(!c||!data||busy)return;
  if(mode==='routine'&&route.length<2){setError('เลือกจุดเส้นทางอย่างน้อย 2 จุด');return;}
  setBusy(true);setError('');
  const n=++sequence.current;
  try{
   const x=await request({action:'configure',revision:editorRevision??data.revision,mode,route:mode==='routine'?route:[],toleranceMeters:tolerance},c.signal);
   if(c.signal.aborted)return;
   if(n===sequence.current)setData(x);
   setSettings(false);setDraw(false);setError('บันทึกแล้ว จะใช้เมื่อเริ่มแชร์เที่ยวถัดไป');
  }catch(e){if(!c.signal.aborted)setError(e instanceof Error?e.message:'บันทึกไม่สำเร็จ');}
  finally{if(!c.signal.aborted)setBusy(false);}
 }
 const pilotStart=personalRouteWatchStartLink(scope,data,import.meta.env.VITE_SCC_ROUTE_WATCH_NATIVE_CONSENT==='true');
 const incident=data?.events.find(x=>x.closedAt===null);
 return <section className="space-y-2 rounded-lg border border-border p-3" aria-label="เฝ้าระวังเส้นทางรถ">
  <p role="status">{data?(labels[data.currentState]??'ยังประเมินไม่ได้'):'ยังตรวจสถานะการเฝ้าระวังไม่ได้'}</p>
  {pilotStart&&<a className="inline-block underline" href={pilotStart} rel="noreferrer" referrerPolicy="no-referrer">{'\u0e40\u0e23\u0e34\u0e48\u0e21\u0e40\u0e17\u0e35\u0e48\u0e22\u0e27\u0e40\u0e1d\u0e49\u0e32\u0e23\u0e30\u0e27\u0e31\u0e07\u0e43\u0e19\u0e41\u0e2d\u0e1b'}</a>}
  {incident&&<div role="alert" key={incident.id} className="rounded border border-red-300 p-2">
   <p>พบพิกัดนอกเส้นทาง ควรตรวจสอบกับคนขับ · {ts(incident.openedAt)}</p>
   <button type="button" className="underline" onClick={onOpenMap}>เปิดตำแหน่งล่าสุด</button>
  </div>}
  {data&&<button type="button" className="underline" aria-expanded={settings} onClick={()=>{
   if(!settings){setMode(data.mode);setRoute(data.route);setEditorRevision(data.revision);setTolerance(data.toleranceMeters);setError('');}
   setSettings(v=>!v);setDraw(false);
  }}>{settings?'ปิดการตั้งค่า':'ตั้งโหมดเที่ยวถัดไป'}</button>}
  {error&&<p role="status" className="text-sm">{error}</p>}
  {data&&settings&&<form className="space-y-2" onSubmit={e=>{e.preventDefault();void save();}}>
   <label>โหมด <select aria-label="โหมด" value={mode} onChange={e=>setMode(e.target.value==='routine'?'routine':'free')}><option value="free">บันทึกเที่ยวอิสระ</option><option value="routine">ตรวจเส้นทางประจำ</option></select></label>
   {mode==='routine'&&<>
    <label>ระยะเผื่อจากแนวเส้นทาง (เมตร) <input type="number" min={25} max={3000} required value={tolerance} onChange={e=>setTolerance(e.target.valueAsNumber)}/></label>
    {guided?<OwnerRouteDraft source={source} trips={data.trips} request={request} onDraft={(line,rev)=>{setRoute(line);if(rev!==null)setEditorRevision(rev);}}/>:<>
    {source&&<button type="button" className="underline" onClick={()=>setDraw(x=>!x)}>{draw?'ปิดแผนที่วาดเส้นทาง':'เปิดแผนที่วาดเส้นทาง'}</button>}
    {source&&draw&&<Suspense fallback={<p>กำลังเปิดแผนที่ถนน</p>}><Street point={point} fresh={false} source={source} route={route} onChoose={append} onUnavailable={()=>{setDraw(false);setError('แผนที่ไม่พร้อม ยังใส่พิกัดได้');}}/></Suspense>}
    <div className="flex flex-wrap gap-2">
     <label>ละติจูด <input inputMode="decimal" value={lat} onChange={e=>setLat(e.target.value)}/></label>
     <label>ลองจิจูด <input inputMode="decimal" value={lng} onChange={e=>setLng(e.target.value)}/></label>
     <button type="button" disabled={!lat.trim()||!lng.trim()} onClick={()=>{append([Number(lat),Number(lng)]);setLat('');setLng('');}}>เพิ่มจุด</button>
    </div>
    <p>เส้นทางที่เลือก {route.length} จุด</p>
    {route.length>0&&<button type="button" className="underline" onClick={()=>setRoute(v=>v.slice(0,-1))}>ลบจุดสุดท้าย</button>}
    </>}
   </>}
   <button className="rounded border px-3 py-2" type="submit" disabled={busy||(mode==='routine'&&route.length<2)}>บันทึกสำหรับเที่ยวถัดไป</button>
  </form>}
  {!!data?.trips?.length&&<button type="button" className="underline" aria-expanded={history} onClick={()=>{
   if(!history)setTrip(data.trips[0].id);setHistory(x=>!x);
  }}>{history?'ปิดประวัติเที่ยว':'เปิดประวัติการเดินทาง'}</button>}
  {history&&!!data?.trips?.length&&<>
   <label>เที่ยวที่ต้องการดู <select value={trip} onChange={e=>{setTrajectory(null);setTrip(e.target.value);}}>
    {data.trips.map(x=><option key={x.id} value={x.id}>{ts(x.startedAt)}{x.endedAt?' ถึง '+ts(x.endedAt):' · กำลังแชร์'}</option>)}
   </select></label>
   <p className="text-xs">เส้นเชื่อมเฉพาะจุดที่ได้รับ ไม่ระบุถนนที่วิ่งจริงในช่วงที่ไม่มีข้อมูล</p>
   {last?<><p className="text-sm">ตำแหน่งล่าสุดของเที่ยวนี้ · {ts(last.at)}</p>
    {probableStop?<p className="text-sm">จุดที่น่าจะหยุด · {ts(probableStop.from)} ถึง {ts(probableStop.to)} ({probableStop.lat.toFixed(5)}, {probableStop.lng.toFixed(5)})</p>:<p className="text-sm">ยังไม่มีข้อมูลต่อเนื่องพอที่จะบอกว่ารถจอดที่ใด</p>}
    {source&&<Suspense fallback={<p>กำลังเปิดแผนที่ถนน</p>}><Street point={{latitude:last.lat,longitude:last.lng,occurredAt:last.at,receivedAt:last.at,accuracyMeters:last.accuracy}} fresh={false} source={source} route={trajectory?.traceRoute} trace={trace} onUnavailable={()=>setError('แผนที่ถนนไม่พร้อม ใช้รายการเวลาด้านล่างได้')}/></Suspense>}
    <ol className="max-h-44 list-disc overflow-auto pl-5">{trajectory?.history.slice().reverse().map((p,i)=><li key={p.at+'-'+i}><time dateTime={p.at}>{ts(p.at)}</time> · คลาดเคลื่อนประมาณ {Math.ceil(p.accuracy)} ม.</li>)}</ol>
   </>:<p role="status">ไม่มีพิกัดที่เปิดดูได้ หรือเที่ยวนี้พ้นระยะเก็บข้อมูลแล้ว</p>}
  </>}
 </section>;
}
