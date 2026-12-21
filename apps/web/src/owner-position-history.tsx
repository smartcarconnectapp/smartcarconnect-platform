import {lazy,Suspense,useEffect,useMemo,useState} from 'react';
import {History} from 'lucide-react';
import type {LocationPoint,VehicleLocationScope} from './vehicle-location-model';
const Street=lazy(()=>import('./street-location-map').then(x=>({default:x.StreetLocationMap})));
const thai=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'});
type Point=LocationPoint&{segmentStart:boolean};
type Data={token:string;scopeKey:string;points:Point[]|null};
const fields=['kind','vehicleId','periodId','scopeId'] as const;
const obj=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Record<string,unknown>:null;
const num=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=min&&x<=max;
const iso=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
export function readPositionHistory(raw:unknown,scope:VehicleLocationScope):Point[]|null{
 const data=obj(raw),actual=obj(data?.scope);
 if(data?.status!=='ready'||!actual||fields.some(k=>actual[k]!==scope[k])||!Array.isArray(data.points)||data.points.length>100)return null;
 const points:Point[]=[];
 for(const row of data.points){
  const p=obj(row);
  if(!p||!iso(p.occurredAt)||!iso(p.receivedAt)||Date.parse(p.occurredAt)>Date.parse(p.receivedAt)||
   !num(p.latitude,-90,90)||!num(p.longitude,-180,180)||!num(p.accuracyMeters,0,10000)||typeof p.segmentStart!=='boolean')return null;
  const previous=points.at(-1);
  if(previous&&p.occurredAt<previous.occurredAt)return null;
  points.push({occurredAt:p.occurredAt,receivedAt:p.receivedAt,latitude:p.latitude,longitude:p.longitude,accuracyMeters:p.accuracyMeters,
   segmentStart:!previous||p.segmentStart||Date.parse(p.occurredAt)-Date.parse(previous.occurredAt)>420000});
 }
 return points;
}
export function OwnerPositionHistory({token,scope}:{token:string;scope:VehicleLocationScope}){
 const [open,setOpen]=useState(false);
 if(import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true')return null;
 return <section className="space-y-2" aria-label="ประวัติตำแหน่งรถ">
  <button className="inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink"
   type="button" aria-expanded={open} onClick={()=>setOpen(x=>!x)}><History size={16} aria-hidden="true"/>{open?'ปิดประวัติตำแหน่ง':'ดูประวัติตำแหน่ง'}</button>
  {open&&<PositionHistoryBody token={token} scope={scope}/>}
 </section>;
}
function PositionHistoryBody({token,scope}:{token:string;scope:VehicleLocationScope}){
 const {vehicleId,periodId,scopeId,kind}=scope,scopeKey=[kind,scopeId,vehicleId,periodId].join(':');
 const [value,setValue]=useState<Data|null>(null),[attempt,setAttempt]=useState(0);
 const [selected,setSelected]=useState<number|null>(null),[mapUnavailable,setMapUnavailable]=useState(false);
 useEffect(()=>{
  const c=new AbortController();
  setValue(null);setSelected(null);setMapUnavailable(false);
  const s={vehicleId,periodId,scopeId,kind};
  void(async()=>{let points:Point[]|null=null;
   try{
    const r=await fetch('/api/vehicles/owner-position-history',{method:'POST',cache:'no-store',
     headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(s),
     signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
    if(r.ok)points=readPositionHistory(await r.json(),s);
   }catch{/* Display an unavailable state rather than a misleading empty history. */}
   if(!c.signal.aborted)setValue({token,scopeKey,points});
  })();
  return()=>c.abort();
 },[token,scopeKey,vehicleId,periodId,scopeId,kind,attempt]);
 const current=value?.token===token&&value.scopeKey===scopeKey?value:null,points=current?.points;
 const markers=useMemo(()=>(points??[]).map(p=>[p.latitude,p.longitude] as [number,number]),[points]);
 const selectedIndex=selected??((points?.length??0)-1),highlight=points?.[selectedIndex]??null;
 return <div className="space-y-2 rounded-xl border border-border p-3">
  <p className="text-sm">แสดงเฉพาะจุดที่ระบบได้รับจริงใน 24 ชั่วโมงล่าสุด สูงสุด 100 จุด ไม่ใช่เส้นทางที่รถวิ่ง</p>
  <button className="min-h-11 rounded-lg border border-border px-3 text-sm" type="button" disabled={!current} onClick={()=>setAttempt(x=>x+1)}>อัปเดตประวัติ</button>
  {!current?<p role="status">กำลังโหลดประวัติตำแหน่ง</p>:points===null?<p role="status">ยังเปิดประวัติตำแหน่งไม่ได้</p>:points?.length===0?<p role="status">ยังไม่มีพิกัดที่บันทึกไว้ในช่วงนี้</p>:null}
  {highlight&&points&&<>
   <p className="text-xs text-muted-foreground">หมุดสีเข้มคือจุดที่เลือก เลือกเวลาจากรายการเพื่อดูแต่ละจุด</p>
   {import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapUnavailable?
     <Suspense fallback={<p role="status">กำลังเปิดแผนที่ประวัติ</p>}><Street point={highlight} fresh={true} source="osm-standard" historyPoints={markers} onUnavailable={()=>setMapUnavailable(true)}/></Suspense>:
     <p role="status">แผนที่ถนนไม่พร้อม ยังดูรายการพิกัดตามเวลาได้</p>}
   <ol className="max-h-64 space-y-1 overflow-y-auto" aria-label="รายการเวลาพิกัด">
    {points.map((_,j)=>{
     const i=points.length-1-j,p=points[i]!;
     return <li key={i} className="py-1">
       <button type="button" aria-pressed={i===selectedIndex} className={'min-h-11 w-full rounded-lg border border-border px-3 py-2 text-left text-sm'+(i===selectedIndex?' bg-accent':'')} onClick={()=>setSelected(i)}>
        <time dateTime={p.occurredAt}>{thai.format(new Date(p.occurredAt))}</time> · คลาดเคลื่อนประมาณ {Math.ceil(p.accuracyMeters)} ม.
       </button>
       {i>0&&p.segmentStart&&<p className="px-2 pt-1 text-xs text-muted-foreground">ช่วงขาดข้อมูลหรือคนละรอบแชร์ ไม่ทราบตำแหน่งระหว่างจุด</p>}
     </li>;
    })}
   </ol>
  </>}
 </div>;
}
