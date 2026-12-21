import {lazy,Suspense,useEffect,useMemo,useState} from 'react';
import {History,MapPin} from 'lucide-react';
import type {LocationPoint,VehicleLocationScope} from './vehicle-location-model';
const Street=lazy(()=>import('./street-location-map').then(x=>({default:x.StreetLocationMap})));
const thai=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'});
type Point=LocationPoint&{segmentStart:boolean};
type Road={lines:[number,number][][];partial:boolean};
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
function readRoadEstimate(raw:unknown,scope:VehicleLocationScope):Road|null{
 const data=obj(raw),actual=obj(data?.scope);
 if(data?.status!=='ready'||!actual||fields.some(k=>actual[k]!==scope[k])||typeof data.partial!=='boolean'||!Array.isArray(data.lines)||data.lines.length>3)return null;
 const valid=data.lines.every(line=>Array.isArray(line)&&line.length>=2&&line.length<=384&&line.every((p,i)=>Array.isArray(p)&&p.length===2&&num(p[0],-80,80)&&num(p[1],-180,180)&&(i===0||Math.abs(p[1]-line[i-1][1])<=180)));
 return valid?{lines:data.lines,partial:data.partial}:null;
}
export function historySegments(points:Point[]):[number,number][][]{
 const lines:[number,number][][]=[];
 let part:[number,number][]=[];
 const split=()=>{if(part.length>1)lines.push(part);part=[];};
 for(const p of points){
  const last=part.at(-1);
  if(p.segmentStart||Math.abs(p.latitude)>85.05112878||(last&&Math.abs(p.longitude-last[1])>180))split();
  if(Math.abs(p.latitude)>85.05112878)continue;
  if(part.at(-1)?.[0]!==p.latitude||part.at(-1)?.[1]!==p.longitude)part.push([p.latitude,p.longitude]);
 }
 split();
 return lines;
}

export const automaticRoadEnabled=import.meta.env.VITE_SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED==='true'&&
 import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED==='true'&&import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard';

// A new receipt at the same parked position does not require another route computation.
function roadKey(points:Point[]|null|undefined){
 if(!automaticRoadEnabled||!points)return '';
 const sections:[number,number][][]=[];
 let part:[number,number][]=[];
 const close=()=>{if(part.length>1)sections.push(part);part=[];};
 const distance=(a:[number,number],b:[number,number])=>111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
 for(let i=0;i<points.length;i++){
  const p=points[i]!,previous=points[i-1],a:[number,number]=[p.latitude,p.longitude];
  if(p.segmentStart||(previous&&Math.abs(previous.longitude-p.longitude)>180))close();
  if(Math.abs(p.latitude)>80||p.accuracyMeters>100){close();continue;}
  if(!part.length||distance(part.at(-1)!,a)>=20)part.push(a);
 }
 close();
 return sections.length?JSON.stringify([sections.length,sections.slice(-3)]):'';
}
export function useAutomaticRoadEstimate(token:string,scope:VehicleLocationScope,points:Point[]|null|undefined){
 const {kind,scopeId,periodId,vehicleId}=scope;
 const geometry=useMemo(()=>roadKey(points),[points]);
 const key=geometry?JSON.stringify([kind,scopeId,periodId,vehicleId,geometry]):'';
 const [road,setRoad]=useState<{token:string;key:string;result:Road|null}|null>(null);
 useEffect(()=>{
  if(!key||!token){setRoad(null);return;}
  const c=new AbortController(),s={kind,scopeId,periodId,vehicleId};
  void(async()=>{
   let result:Road|null=null;
   try{
    const r=await fetch('/api/vehicles/owner-position-history-road-estimate',{method:'POST',cache:'no-store',
     headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(s),
     signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
    if(r.ok)result=readRoadEstimate(await r.json(),s);
   }catch{/* Keep the raw map when the private router is unavailable. */}
   if(!c.signal.aborted)setRoad({token,key,result});
  })();
  return()=>c.abort();
 },[key,token,kind,scopeId,periodId,vehicleId]);
 return !key?undefined:road?.key===key&&road.token===token?road.result:undefined;
}
export function HistoryRoadDescription({result}:{result:Road|null|undefined}){
 if(result===undefined)return null;
 if(!result?.lines.length)return <p role="status" className="text-xs">คำนวณเส้นตามถนนไม่ได้ ยังแสดงพิกัด GPS จริง</p>;
 return <p className="text-xs text-violet-800">{'เส้นประสีม่วง: เส้นทางประมาณการ ไม่ได้ยืนยันว่ารถวิ่งผ่านจริง'}{result.partial?' แสดงเฉพาะบางช่วง':null}</p>;
}
export function useLiveHistory(token:string|undefined,scope:VehicleLocationScope,fix:string|undefined){
 const {kind,scopeId,periodId,vehicleId}=scope,key=JSON.stringify([kind,scopeId,periodId,vehicleId]);
 const [data,setData]=useState<{token:string;key:string;points:Point[]|null}|null>(null);
 useEffect(()=>{
  if(!automaticRoadEnabled||!token||!fix){setData(null);return;}
  const c=new AbortController(),s={kind,scopeId,periodId,vehicleId};
  void(async()=>{
   let points:Point[]|null=null;
   try{
    const r=await fetch('/api/vehicles/owner-position-history',{method:'POST',cache:'no-store',
     headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(s),
     signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
    if(r.ok)points=readPositionHistory(await r.json(),s);
   }catch{/* Hide the track when owner history is unavailable. */}
   if(!c.signal.aborted)setData({token,key,points});
  })();
  return()=>c.abort();
 },[token,fix,key,kind,scopeId,periodId,vehicleId]);
 return fix&&data&&data.token===token&&data.key===key?data.points:null;
}

export function OwnerPositionHistory({token,scope,showLatest=false}:{token:string;scope:VehicleLocationScope;showLatest?:boolean}){
 const [mode,setMode]=useState<'latest'|'history'|null>(null);
 const active=mode==='latest'&&!showLatest?null:mode;
 const button='inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink';
 if(import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true')return null;
 return <section className="space-y-2" aria-label="ประวัติตำแหน่งรถ">
  <div className="flex flex-wrap items-center gap-2">
   {showLatest&&<button className={button} type="button" aria-expanded={active==='latest'} onClick={()=>setMode(x=>x==='latest'?null:'latest')}><MapPin size={16} aria-hidden="true"/>ตำแหน่งรถ</button>}
   <button className={button} type="button" aria-expanded={active==='history'} onClick={()=>setMode(x=>x==='history'?null:'history')}><History size={16} aria-hidden="true"/>{active==='history'?'ปิดประวัติตำแหน่ง':'ดูประวัติตำแหน่ง'}</button>
  </div>
  {active&&<PositionHistoryBody key={active} token={token} scope={scope} latest={active==='latest'}/>}
 </section>;
}
export function OwnerSavedPosition({token,scope}:{token:string;scope:VehicleLocationScope}){
 return <PositionHistoryBody token={token} scope={scope} latest={true}/>;
}
function PositionHistoryBody({token,scope,latest}:{token:string;scope:VehicleLocationScope;latest:boolean}){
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
 const markers=useMemo(()=>latest?[]:(points??[]).map(p=>[p.latitude,p.longitude] as [number,number]),[latest,points]);
 const lines=useMemo(()=>latest?[]:historySegments(points??[]),[latest,points]);
 const selectedIndex=selected??((points?.length??0)-1),highlight=points?.[selectedIndex]??null;
 const roadResult=useAutomaticRoadEstimate(token,scope,!latest&&!mapUnavailable?points:null);
 if(latest)return <div className="space-y-2 rounded-xl border border-border p-3" role="region" aria-label="ตำแหน่งล่าสุดที่บันทึกไว้">
  <h3 className="text-sm font-medium">ตำแหน่งล่าสุดที่บันทึกไว้</h3>
  <p className="text-sm text-muted-foreground">ไม่ได้แชร์สด จุดนี้อาจไม่ใช่ตำแหน่งปัจจุบันของรถ</p>
  {!current?<p role="status">กำลังโหลดตำแหน่งล่าสุด</p>:points===null?<p role="status">ยังเปิดตำแหน่งล่าสุดไม่ได้</p>:!highlight?<p role="status">ยังไม่มีพิกัดที่บันทึกไว้ใน 24 ชั่วโมงล่าสุด</p>:null}
  {highlight&&<>
   <p className="text-sm">บันทึกเมื่อ <time dateTime={highlight.occurredAt}>{thai.format(new Date(highlight.occurredAt))}</time></p>
   <p className="text-xs text-muted-foreground">ระบบได้รับเมื่อ <time dateTime={highlight.receivedAt}>{thai.format(new Date(highlight.receivedAt))}</time> · คลาดเคลื่อนประมาณ {Math.ceil(highlight.accuracyMeters)} ม.</p>
   {import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapUnavailable?
     <Suspense fallback={<p role="status">กำลังเปิดแผนที่</p>}><Street point={highlight} fresh={false} source="osm-standard" onUnavailable={()=>setMapUnavailable(true)}/></Suspense>:
     <p role="status">แผนที่ถนนไม่พร้อม</p>}
  </>}
 </div>;
 return <div className="space-y-2 rounded-xl border border-border p-3">
  <p className="text-sm">แสดงพิกัดที่ได้รับจริงใน 24 ชั่วโมงล่าสุด สูงสุด 100 จุด</p>
  <button className="min-h-11 rounded-lg border border-border px-3 text-sm" type="button" disabled={!current} onClick={()=>setAttempt(x=>x+1)}>อัปเดตประวัติ</button>
  {!current?<p role="status">กำลังโหลดประวัติตำแหน่ง</p>:points===null?<p role="status">ยังเปิดประวัติตำแหน่งไม่ได้</p>:points?.length===0?<p role="status">ยังไม่มีพิกัดที่บันทึกไว้ในช่วงนี้</p>:null}
  {highlight&&points&&<>
   <HistoryRoadDescription result={roadResult}/>
   {lines.length>0&&<p className="flex items-center gap-2 text-xs text-muted-foreground"><span aria-hidden="true" className="w-6 shrink-0 border-t-2 border-dashed border-slate-700"/>เส้นประเชื่อมพิกัดตามเวลา ไม่ใช่เส้นทางที่ยืนยันว่ารถวิ่งผ่าน</p>}
   <p className="text-xs text-muted-foreground">หมุดสีเข้มคือจุดที่เลือก เลือกเวลาจากรายการเพื่อดูแต่ละจุด</p>
   {import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapUnavailable?
     <Suspense fallback={<p role="status">กำลังเปิดแผนที่ประวัติ</p>}><Street point={highlight} fresh={true} source="osm-standard" historyPoints={markers} historyTrace={lines} historyRoad={roadResult?.lines} onUnavailable={()=>setMapUnavailable(true)}/></Suspense>:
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
