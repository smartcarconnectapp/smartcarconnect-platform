import {locationRequest,onHistoryDenied} from './history-access';
import {lazy,Suspense,useEffect,useMemo,useRef,useState} from 'react';
import {History,MapPin} from 'lucide-react';
import type {LocationPoint,VehicleLocationScope} from './vehicle-location-model';
import type {HistoryMapSample} from './street-location-map';
import {confirmedRoundSummary,recordingWindows,selectTripPoint,summarizeTrip,type TripLeg} from './owner-trip-summary';
const EdgeRoundHistory=lazy(()=>import('./edge-round-history').then(x=>({default:x.EdgeRoundHistory})));
const Street=lazy(()=>import('./street-location-map').then(x=>({default:x.StreetLocationMap})));
const thai=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'});
export type HistoryPoint=LocationPoint&{segmentStart:boolean;round?:number};
type Point=HistoryPoint;
type Data={token:string;scopeKey:string;points:Point[]|null;rounds?:ShareRound[]};
const emptyPoints:Point[]=[];
const HISTORY_DETAIL_PAGE_SIZE=50;
const fields=['kind','vehicleId','periodId','scopeId'] as const;
const obj=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Record<string,unknown>:null;
const num=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=min&&x<=max;
const iso=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
type ShareRound={number:number;startedAt:string;endedAt:string|null;state:'active'|'stopped'|'ended_without_stop';partial:boolean};
const ordinal=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>0&&x<=3000;
function readShareRounds(raw:unknown,points:readonly Point[]|null):ShareRound[]|undefined{
 const rows=obj(raw)?.rounds;
 if(!points||!Array.isArray(rows)||rows.length>3000)return undefined;
 const rounds:ShareRound[]=[],seen=new Set<number>();
 for(const a of rows){
  const r=obj(a);
  if(!r||!ordinal(r.number)||seen.has(r.number)||!iso(r.startedAt)||typeof r.partial!=='boolean')return undefined;
  if(r.state==='active'&&r.endedAt===null)rounds.push({number:r.number,startedAt:r.startedAt,endedAt:null,state:r.state,partial:r.partial});
  else if((r.state==='stopped'||r.state==='ended_without_stop')&&iso(r.endedAt)&&r.endedAt>=r.startedAt)
   rounds.push({number:r.number,startedAt:r.startedAt,endedAt:r.endedAt,state:r.state,partial:r.partial});
  else return undefined;
  seen.add(r.number);
 }
 if(points.some(p=>p.round===undefined||!seen.has(p.round)))return undefined;
 return rounds;
}
const roundStatus=(s:ShareRound['state'])=>s==='stopped'?'ปิดแชร์แล้ว':s==='active'?'กำลังแชร์':'สิ้นสุดโดยไม่พบการยืนยันหยุดแชร์';
export function readPositionHistory(raw:unknown,scope:VehicleLocationScope):Point[]|null{
 const data=obj(raw),actual=obj(data?.scope);
 if(data?.status!=='ready'||!actual||fields.some(k=>actual[k]!==scope[k])||!Array.isArray(data.points)||data.points.length>1500)return null;
 const points:Point[]=[];
 for(const row of data.points){
  const p=obj(row);
  if(!p||!iso(p.occurredAt)||!iso(p.receivedAt)||Date.parse(p.occurredAt)>Date.parse(p.receivedAt)||
   !num(p.latitude,-90,90)||!num(p.longitude,-180,180)||!num(p.accuracyMeters,0,10000)||typeof p.segmentStart!=='boolean')return null;
  const previous=points.at(-1);
  if(previous&&p.occurredAt<previous.occurredAt)return null;
  points.push({occurredAt:p.occurredAt,receivedAt:p.receivedAt,latitude:p.latitude,longitude:p.longitude,accuracyMeters:p.accuracyMeters,
   ...(ordinal(p.round)?{round:p.round}:{}),segmentStart:!previous||p.segmentStart||Date.parse(p.occurredAt)-Date.parse(previous.occurredAt)>420000});
 }
 return points;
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
type SavedRoutine={id:string;name:string;alignment:[number,number][];estimatedGapCount:number};
const routeAlignment=(line:unknown):line is [number,number][]=>Array.isArray(line)&&line.length>=2&&line.length<=384&&line.every(p=>Array.isArray(p)&&p.length===2&&num(p[0],-80,80)&&num(p[1],-180,180));
function readSavedRoutine(raw:unknown):SavedRoutine|null{
 const d=obj(raw);return d&&typeof d.id==='string'&&typeof d.name==='string'&&routeAlignment(d.alignment)&&num(d.estimatedGapCount,0,12)?{id:d.id,name:d.name,alignment:d.alignment,estimatedGapCount:d.estimatedGapCount}:null;
}
type DraftView={usableFixCount:number|null;excludedFixCount:number|null;alignment:[number,number][]|null;sampled:[number,number][][];inferred:[number,number][][];gaps:{from:string;to:string;routed:boolean;kind:'low_accuracy'|'missing_fix'}[];incomplete:boolean};
function readDraftView(raw:unknown,scope:VehicleLocationScope,roundKey:string):DraftView|null{
 const r=obj(raw),s=obj(r?.scope),round=obj(r?.round),d=obj(r?.draft),segments=d?.segments;
 if(r?.status!=='ready'||!s||fields.some(k=>s[k]!==scope[k])||!round||`${round.number}:${round.startedAt}`!==roundKey||
  d?.requiresReview!==true||typeof d.incomplete!=='boolean'||!Array.isArray(segments)||segments.length>48)return null;
 const result:DraftView={usableFixCount:num(d.usableFixCount,0,1500)?d.usableFixCount:null,excludedFixCount:num(d.excludedFixCount,0,1500)?d.excludedFixCount:null,alignment:routeAlignment(d.alignment)?d.alignment:null,sampled:[],inferred:[],gaps:[],incomplete:d.incomplete};
 for(const entry of segments){
  const x=obj(entry),line=x?.road;
  if(!x||(x.kind!=='sampled'&&x.kind!=='signal_gap')||!iso(x.from)||!iso(x.to)||x.to<x.from)return null;
  if(x.kind==='signal_gap')result.gaps.push({from:x.from,to:x.to,routed:line!==null,kind:x.reason==='low_accuracy'?'low_accuracy':'missing_fix'});
  if(line===null)continue;
  if(!Array.isArray(line)||line.length<2||line.length>384||
   !line.every(p=>Array.isArray(p)&&p.length===2&&num(p[0],-80,80)&&num(p[1],-180,180)))return null;
  (x.kind==='sampled'?result.sampled:result.inferred).push(line as [number,number][]);
 }
 return result;
}
type Road={lines:[number,number][][];partial:boolean};
function readRoadEstimate(raw:unknown,scope:VehicleLocationScope,through:string,roundKey:string):Road|null{
 const r=obj(raw),s=obj(r?.scope),lines=r?.lines;
 const round=obj(r?.round),key=round?`${round.number}:${round.startedAt}`:'';
 if(r?.status!=='ready'||key!==roundKey||r.through!==through||!s||fields.some(k=>s[k]!==scope[k])||typeof r.partial!=='boolean'||
    !Array.isArray(lines)||lines.length>18||!lines.every(line=>Array.isArray(line)&&line.length>=2&&line.length<=384&&
     line.every(p=>Array.isArray(p)&&p.length===2&&num(p[0],-80,80)&&num(p[1],-180,180))))return null;
 return {lines,partial:r.partial};
}
export function OwnerPositionHistory({token,scope,showLatest=false}:{token:string;scope:VehicleLocationScope;showLatest?:boolean}){
 const [mode,setMode]=useState<'latest'|'history'|null>(null);
 const [edgeFallback,setEdgeFallback]=useState(false),[legacyTools,setLegacyTools]=useState(false);
 useEffect(()=>{setEdgeFallback(false);setLegacyTools(false);setMode(null);setExpired(false);},[scope.vehicleId,scope.periodId,scope.scopeId,scope.kind,token]);
 const [expired,setExpired]=useState(false);
 useEffect(()=>{
  if(!mode)return;
  const clear=()=>{setMode(null);setLegacyTools(false);setEdgeFallback(false);setExpired(true);};
  const visibility=()=>{if(document.hidden)clear();};
  const unsubscribe=onHistoryDenied(scope,token,clear);
  window.addEventListener('pagehide',clear);
  document.addEventListener('visibilitychange',visibility);
  visibility();
  return ()=>{
   unsubscribe();
   window.removeEventListener('pagehide',clear);
   document.removeEventListener('visibilitychange',visibility);
  };
 },[mode,scope.kind,scope.scopeId,scope.vehicleId,scope.periodId,token]);
 const active=mode==='latest'&&!showLatest?null:mode;
 const button='inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink';
 if(import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true')return null;
 return <section className="space-y-2" aria-label="ประวัติตำแหน่งรถ">
  <div className="flex flex-wrap items-center gap-2">
   {showLatest&&<button className={button} type="button" aria-expanded={active==='latest'} onClick={()=>{setExpired(false);setMode(x=>x==='latest'?null:'latest');}}><MapPin size={16} aria-hidden="true"/>ตำแหน่งรถ</button>}
   <button className={button} type="button" aria-expanded={active==='history'} onClick={()=>{setExpired(false);setMode(x=>x==='history'?null:'history');}}><History size={16} aria-hidden="true"/>{active==='history'?'ปิดประวัติตำแหน่ง':'ดูประวัติตำแหน่ง'}</button>
  </div>
  {expired&&!active&&<p role="status">ซ่อนข้อมูลตำแหน่งแล้ว เปิดอีกครั้งเพื่อตรวจสิทธิ์</p>}
  {active==='history'&&import.meta.env.VITE_SCC_GPS_EDGE_HISTORY_ENABLED==='true'&&!edgeFallback?<><Suspense fallback={<p role="status">กำลังเปิดประวัติ</p>}><EdgeRoundHistory token={token} scope={scope} onFallback={()=>setEdgeFallback(true)}/></Suspense><button type='button' className='text-sm text-muted-foreground' onClick={()=>setLegacyTools(x=>!x)}>เครื่องมือเส้นทางเดิม</button>{legacyTools&&<PositionHistoryBody key='legacy' token={token} scope={scope} latest={false}/>}</>:active&&<PositionHistoryBody key={active} token={token} scope={scope} latest={active==='latest'}/>}
 </section>;
}
export function OwnerSavedPosition({token,scope}:{token:string;scope:VehicleLocationScope}){
 return <PositionHistoryBody token={token} scope={scope} latest={true}/>;
}
const legLabels=['เริ่มขาไป','ปลายทางขาไป','สิ้นสุดขากลับ'] as const;
const roundClock=new Intl.DateTimeFormat('th-TH',{timeStyle:'medium',timeZone:'Asia/Bangkok'});
const thaiDay=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeZone:'Asia/Bangkok'});
const thaiClock=new Intl.DateTimeFormat('th-TH',{timeStyle:'short',timeZone:'Asia/Bangkok'});
const km=new Intl.NumberFormat('th-TH',{maximumFractionDigits:2});
function elapsed(seconds:number){
 const minutes=Math.floor(seconds/60),hours=Math.floor(minutes/60);
 return hours?hours+' ชม. '+minutes%60+' นาที':minutes?minutes+' นาที':'น้อยกว่า 1 นาที';
}
function TripLegCard({title,leg}:{title:string;leg:TripLeg}){
 return <div className="rounded-lg border border-border p-3 text-sm">
  <h4 className="font-medium">{title}</h4>
  <p>เวลาที่ใช้: {elapsed(leg.elapsedSeconds)}</p>
  <p>{leg.missingIntervals?'ระยะทางช่วงที่มีข้อมูล':'ระยะทางประมาณการ'}: {leg.distanceMeters===null?'ข้อมูลไม่พอ':leg.distanceMeters===0?'ไม่พบการเคลื่อนที่ชัดเจน':'ประมาณ '+km.format(leg.distanceMeters/1000)+' กม.'}</p>
  {leg.missingIntervals>0&&<p className="text-xs text-muted-foreground">ไม่รวม {leg.missingIntervals} ช่วงที่พิกัดขาดหรือไม่แม่นพอ</p>}
 </div>;
}
function PositionHistoryBody({token,scope,latest}:{token:string;scope:VehicleLocationScope;latest:boolean}){
 const {vehicleId,periodId,scopeId,kind}=scope,scopeKey=[kind,scopeId,vehicleId,periodId].join(':');
 const [value,setValue]=useState<Data|null>(null),[attempt,setAttempt]=useState(0);
 const [selected,setSelected]=useState<number|null>(null),[mapUnavailable,setMapUnavailable]=useState(false);
 const [tripOpen,setTripOpen]=useState(false),[tripPoints,setTripPoints]=useState<number[]>([]);
 const [detailsOpen,setDetailsOpen]=useState(false),[detailPage,setDetailPage]=useState(0);
 const [windowStart,setWindowStart]=useState<number|null>(null);
 const [selectedRound,setSelectedRound]=useState<number|null>(null);
 const [tripHint,setTripHint]=useState('');
 const [draft,setDraft]=useState<{key:string;status:'loading'|'ready'|'unavailable';view?:DraftView}|null>(null);
 const draftRequest=useRef<AbortController|null>(null);
 const [waypoints,setWaypoints]=useState<Record<number,[number,number][]>>({});
 const [pickingGap,setPickingGap]=useState<number|null>(null);
 const [changedVia,setChangedVia]=useState(false);
 const [name,setName]=useState(''),[reviewed,setReviewed]=useState(false),[saving,setSaving]=useState(false);
 const [savedMessage,setSavedMessage]=useState('');
 const [savedList,setSavedList]=useState<SavedRoutine[]|null>(null),[openedDraft,setOpenedDraft]=useState<SavedRoutine|null>(null);
 const [listBusy,setListBusy]=useState(false),[listOpen,setListOpen]=useState(false);
 const savedRequest=useRef<AbortController|null>(null),listRequest=useRef<AbortController|null>(null);
 useEffect(()=>()=>{savedRequest.current?.abort();listRequest.current?.abort();},[scopeKey,token,attempt]);
 useEffect(()=>()=>draftRequest.current?.abort(),[scopeKey,token,attempt]);
 useEffect(()=>{
  const c=new AbortController();
  setValue(null);setSelected(null);setMapUnavailable(false);setDetailsOpen(false);setDetailPage(0);setTripOpen(false);setTripPoints([]);setTripHint('');setWindowStart(null);setSelectedRound(null);setDraft(null);setWaypoints({});setPickingGap(null);setChangedVia(false);setName('');setReviewed(false);setSaving(false);setSavedMessage('');setSavedList(null);setOpenedDraft(null);setListOpen(false);setListBusy(false);
  const s={vehicleId,periodId,scopeId,kind};
  void(async()=>{let points:Point[]|null=null;
   let rounds:ShareRound[]|undefined;
   try{
    const r=await locationRequest(scope,token,'/api/vehicles/owner-position-history',{method:'POST',cache:'no-store',
     headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(s),
     signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
    if(r.ok){const data:unknown=await r.json();points=readPositionHistory(data,s);rounds=readShareRounds(data,points);}
   }catch{/* Display an unavailable state rather than a misleading empty history. */}
   if(!c.signal.aborted)setValue({token,scopeKey,points,rounds});
  })();
  return()=>c.abort();
 },[token,scopeKey,vehicleId,periodId,scopeId,kind,attempt]);
 const current=value?.token===token&&value.scopeKey===scopeKey?value:null,points=current?.points;
 const roundRows=useMemo(()=>{
  if(latest||!current?.rounds)return [];
  const byRound=new Map<number,Point[]>();
  for(const point of points??[]){
   if(point.round===undefined)continue;
   const existing=byRound.get(point.round);
   if(existing)existing.push(point);else byRound.set(point.round,[point]);
  }
  return [...current.rounds].reverse().map(round=>{
   const roundPoints=byRound.get(round.number)??[];
   return {round,roundPoints,stats:confirmedRoundSummary(roundPoints,round.startedAt,round.endedAt)};
  });
 },[latest,current?.rounds,points]);
 const isMainRound=({round,stats}:typeof roundRows[number])=>round.state==='active'||((stats.elapsedSeconds??0)>=300&&(stats.distanceMeters??0)>0);
 const visibleRounds=roundRows.filter(isMainRound);
 const otherRounds=roundRows.filter(row=>!isMainRound(row));
 const selection=roundRows.find(({round})=>round.number===selectedRound)??visibleRounds[0]??otherRounds[0];
 const selectedShare=selection?.round, roundPoints=selection?.roundPoints??[], shareStats=selection?.stats;
 const mapPoints=selectedShare?roundPoints:points??emptyPoints;
 const detailPageCount=Math.max(1,Math.ceil(mapPoints.length/HISTORY_DETAIL_PAGE_SIZE));
 const shownDetailPage=Math.min(detailPage,detailPageCount-1);
 const detailEnd=mapPoints.length-shownDetailPage*HISTORY_DETAIL_PAGE_SIZE;
 const detailStart=Math.max(0,detailEnd-HISTORY_DETAIL_PAGE_SIZE);
 const detailRows=detailsOpen?mapPoints.slice(detailStart,detailEnd).reverse():[];
 const roundNumber=selectedShare?.number,roundStart=selectedShare?.startedAt;
 const roundKey=roundNumber&&roundStart?`${roundNumber}:${roundStart}`:'';
 const draftKey=[scopeKey,roundKey].join('|');
 const shownDraft=draft?.key===draftKey?draft:null;
 const showDraftButton=selectedShare?.state==='stopped'&&mapPoints.length>=3&&
  import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&import.meta.env.VITE_SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED==='true';
 function clearDraft(){
  draftRequest.current?.abort();draftRequest.current=null;setDraft(null);setWaypoints({});setPickingGap(null);setChangedVia(false);setReviewed(false);setName('');setSavedMessage('');
 }
 async function previewRoutine(){
  if(!showDraftButton||!roundNumber||!roundStart)return;
  draftRequest.current?.abort();setReviewed(false);setSavedMessage('');
  const c=new AbortController();draftRequest.current=c;setPickingGap(null);
  const via=Object.entries(waypoints).flatMap(([gap,points])=>points.length?[{gap:Number(gap),points}]:[]);
  setDraft({key:draftKey,status:'loading',view:shownDraft?.view});
  const s={vehicleId,periodId,scopeId,kind};
  try{
   const r=await locationRequest(scope,token,'/api/vehicles/owner-position-history-routine-draft',{method:'POST',cache:'no-store',redirect:'error',
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({...s,round:{number:roundNumber,startedAt:roundStart},...(via.length?{via}:{})}),
    signal:AbortSignal.any([c.signal,AbortSignal.timeout(12000)])});
   const view=r.ok?readDraftView(await r.json(),s,roundKey):null;
   if(!c.signal.aborted){
    setDraft(view?{key:draftKey,status:'ready',view}:{key:draftKey,status:'unavailable',view:shownDraft?.view});
    if(view)setChangedVia(false);
   }
  }catch{if(!c.signal.aborted)setDraft({key:draftKey,status:'unavailable',view:shownDraft?.view});}
 }
 async function draftFetch(path:string,body:Record<string,unknown>,signal:AbortSignal){
  const s={vehicleId,periodId,scopeId,kind};
  const res=await locationRequest(scope,token,'/api/vehicles/owner-position-history'+path,{method:'POST',cache:'no-store',redirect:'error',
   headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({...s,...body}),
   signal:AbortSignal.any([signal,AbortSignal.timeout(15000)])});
  const value=obj(await res.json()),returned=obj(value?.scope);
  return {status:res.status,reason:value?.status,result:res.ok&&value?.status==='ready'&&returned&&fields.every(k=>returned[k]===s[k])?value:null};
 }
 async function loadSavedDrafts(){
  listRequest.current?.abort();const c=new AbortController();listRequest.current=c;
  setListOpen(true);setListBusy(true);setSavedList(null);
  try{
   const {result}=await draftFetch('-routine-drafts',{},c.signal);
   const values=Array.isArray(result?.drafts)&&result.drafts.length<=20?result.drafts.map(readSavedRoutine):null;
   if(!c.signal.aborted)setSavedList(values&&values.every((x):x is SavedRoutine=>x!==null)?values:null);
  }catch{if(!c.signal.aborted)setSavedList(null);}
  finally{if(!c.signal.aborted)setListBusy(false);}
 }
 async function saveReviewedDraft(){
  if(saving||!reviewed||changedVia||shownDraft?.status!=='ready'||!shownDraft.view?.alignment||shownDraft.view.incomplete||!roundNumber||!roundStart||!name.trim())return;
  const via=Object.entries(waypoints).flatMap(([gap,points])=>points.length?[{gap:Number(gap),points}]:[]);
  savedRequest.current?.abort();const c=new AbortController();savedRequest.current=c;setSaving(true);setSavedMessage('');
  try{
   const {reason,result}=await draftFetch('-routine-draft',{round:{number:roundNumber,startedAt:roundStart},...(via.length?{via}:{}),save:{name:name.trim(),alignment:shownDraft.view.alignment}},c.signal);
   if(c.signal.aborted)return;
   const saved=readSavedRoutine(result?.savedDraft);
   if(saved){setSavedMessage('บันทึกร่างแล้ว ยังไม่ได้เปิดเฝ้าระวัง');setReviewed(false);setName('');if(listOpen)void loadSavedDrafts();}
   else if(reason==='name_exists')setSavedMessage('รถคันนี้มีร่างชื่อนี้แล้ว กรุณาใช้ชื่ออื่น');
   else if(reason==='review_changed'){setReviewed(false);setChangedVia(true);setSavedMessage('แนวเส้นเปลี่ยนแล้ว กรุณาคำนวณและตรวจอีกครั้ง');}
   else setSavedMessage('ยังบันทึกร่างไม่ได้');
  }catch{if(!c.signal.aborted)setSavedMessage('ยังยืนยันการบันทึกไม่ได้ กรุณาเปิดรายการร่างเพื่อตรวจ');}
  finally{if(!c.signal.aborted)setSaving(false);}
 }
 const manualPoints=Object.values(waypoints).flat();
 function pickWaypoint(point:[number,number]){
  if(pickingGap===null||shownDraft?.status==='loading'||manualPoints.length>=12)return;
  const picked=pickingGap;
  setWaypoints(old=>(old[picked]?.length??0)>=3?old:{...old,[picked]:[...(old[picked]??[]),point]});
  setPickingGap(null);setChangedVia(true);setReviewed(false);
 }
 // Preserve original chronological sequence numbers, including the gaps from hidden low-accuracy samples.
 const historySamples=useMemo<HistoryMapSample[]>(()=>latest?[]:mapPoints.flatMap((p,i)=>p.accuracyMeters<=100?[{...p,sequence:i+1}]:[]),[latest,mapPoints]);
 const lowAccuracyCount=latest?0:mapPoints.length-historySamples.length;
 const lines=useMemo(()=>latest?[]:historySegments(mapPoints),[latest,mapPoints]);
 const [road,setRoad]=useState<{token:string;scopeKey:string;attempt:number;through:string;roundKey:string;data:Road|null}|null>(null);
 const useRoad=!latest&&!mapUnavailable&&import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&
  import.meta.env.VITE_SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED==='true';
 const through=useRoad&&lines.length?mapPoints.at(-1)?.occurredAt:undefined;
 useEffect(()=>{
  if(!through)return;
  const c=new AbortController(),s={vehicleId,periodId,scopeId,kind};
  const load=async()=>{
   let data:Road|null=null;
   try{
    const r=await locationRequest(scope,token,'/api/vehicles/owner-position-history-road-estimate',{method:'POST',cache:'no-store',
     headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify({...s,through,...(roundNumber&&roundStart?{round:{number:roundNumber,startedAt:roundStart}}:{})}),
     signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)])});
    if(r.ok)data=readRoadEstimate(await r.json(),s,through,roundKey);
   }catch{/* The measured history remains visible if routing fails. */}
   if(!c.signal.aborted)setRoad({token,scopeKey,attempt,through,roundKey,data});
  };
  if(document.visibilityState==='visible')void load();
  else document.addEventListener('visibilitychange',load,{once:true});
  return()=>{c.abort();document.removeEventListener('visibilitychange',load);};
 },[through,roundKey,roundNumber,roundStart,token,scopeKey,attempt,vehicleId,periodId,scopeId,kind]);
 const shownRoad=through&&road?.token===token&&road.scopeKey===scopeKey&&road.attempt===attempt&&road.through===through&&road.roundKey===roundKey?road:null;
 const selectedIndex=selected??(mapPoints.length-1),highlight=mapPoints[selectedIndex]??null;
 const mapHighlight=highlight&&highlight.accuracyMeters<=100?highlight:null;
 const tripRows=(entries:typeof roundRows)=><ol className="space-y-2">
  {entries.map(({round,stats})=>{
   const sameDay=thaiDay.format(new Date(round.startedAt))===thaiDay.format(new Date(round.endedAt??round.startedAt));
   const distance=stats.distanceMeters===null?'ข้อมูลไม่พอคำนวณระยะทาง':stats.distanceMeters===0?'ไม่พบการเคลื่อนที่ชัดเจน':(stats.missingIntervals||round.partial?'ระยะทางเท่าที่มีข้อมูล ≈ ':'ระยะทาง ≈ ')+km.format(stats.distanceMeters/1000)+' กม.';
   return <li key={round.number}><button type="button" aria-pressed={selectedShare?.number===round.number}
    className={'w-full rounded-lg border border-border px-3 py-2 text-left text-sm'+(selectedShare?.number===round.number?' bg-accent':'')}
    disabled={saving} onClick={()=>{clearDraft();setSelectedRound(round.number);setSelected(null);setDetailsOpen(false);setDetailPage(0);setTripOpen(false);setTripPoints([]);setTripHint('');}}>
    <span className="block font-medium">รอบที่ {round.number} · {thaiDay.format(new Date(round.startedAt))}</span>
    <span className="block">{roundClock.format(new Date(round.startedAt))} ถึง {round.endedAt?(sameDay?roundClock:thai).format(new Date(round.endedAt)):'กำลังแชร์'}</span>
    <span className="block text-muted-foreground">{stats.elapsedSeconds!==null?`รวม ${elapsed(stats.elapsedSeconds)} · `:''}{distance}</span>
    {round.state==='ended_without_stop'&&<span className="block text-xs text-muted-foreground">{roundStatus(round.state)}</span>}
   </button></li>;
  })}
 </ol>;
 const windows=useMemo(()=>latest?[]:recordingWindows(points??[]),[latest,points]);
 const selectedWindow=windows.find(w=>w.start===windowStart)??windows.find(w=>(w.totals.distanceMeters??0)>0)??windows[0];
 const trip=tripOpen?summarizeTrip(mapPoints,tripPoints):null;
 const chooseHistoryPoint=(index:number)=>{
  setSelected(index);
  if(!tripOpen||tripPoints.length===3||!mapPoints.length)return;
  const next=selectTripPoint(mapPoints,tripPoints,index);
  if(next===tripPoints){setTripHint('เลือกเวลาตามลำดับจากเริ่มขาไป → ปลายทาง → สิ้นสุดขากลับ');return;}
  setTripPoints(next);setTripHint('');
 };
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
  <p className="text-sm">แสดงพิกัดที่ได้รับจริงใน 24 ชั่วโมงล่าสุด สูงสุด 1,500 จุด</p>
  <button className="min-h-11 rounded-lg border border-border px-3 text-sm" type="button" disabled={!current} onClick={()=>setAttempt(x=>x+1)}>อัปเดตประวัติ</button>
  {current&&<div className="space-y-2">
   <button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm" aria-expanded={listOpen}
    onClick={()=>{if(listOpen){listRequest.current?.abort();setListOpen(false);setOpenedDraft(null);}else void loadSavedDrafts();}}>
    {listOpen?'ปิดร่างที่บันทึกไว้':'ดูร่างเส้นทางที่บันทึกไว้'}
   </button>
   {listOpen&&(listBusy?<p role="status">กำลังโหลดร่าง</p>:savedList===null?<p role="status">ยังเปิดรายการร่างไม่ได้</p>:savedList.length===0?<p>ยังไม่มีร่างที่บันทึกไว้</p>:
    <ul className="space-y-1">{savedList.map(d=><li key={d.id}><button className="min-h-11 underline" type="button" onClick={()=>setOpenedDraft(d)}>{d.name}</button></li>)}</ul>)}
   {listOpen&&openedDraft&&import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&<div className="space-y-1">
    <p className="text-sm">{openedDraft.name} · ร่างที่บันทึกไว้ ยังไม่ได้เปิดเฝ้าระวัง</p>
    <Suspense fallback={<p>กำลังเปิดแผนที่</p>}><Street key={openedDraft.id} point={null} fresh={false} source="osm-standard" route={openedDraft.alignment} fitRoute onUnavailable={()=>setOpenedDraft(null)}/></Suspense>
   </div>}
  </div>}
  {!current?<p role="status">กำลังโหลดประวัติตำแหน่ง</p>:points===null?<p role="status">ยังเปิดประวัติตำแหน่งไม่ได้</p>:points?.length===0?<p role="status">ยังไม่มีพิกัดที่บันทึกไว้ในช่วงนี้</p>:null}
  {current?.rounds!==undefined&&(selectedShare?<section className="space-y-2 rounded-lg border border-border p-3" aria-label="รอบการเดินทาง">
   <h3 className="font-medium">รอบการเดินทาง</h3>
   <p className="text-xs text-muted-foreground">{roundRows.length} รอบแชร์ใน 24 ชั่วโมงล่าสุด · แสดงรอบที่กำลังแชร์ หรือรอบตั้งแต่ 5 นาทีที่พบการเคลื่อนที่ก่อน</p>
   {visibleRounds.length>0?<><h4 className="text-sm font-medium">รอบเดินทางหลัก</h4>{tripRows(visibleRounds)}</>:<p className="text-sm">ไม่มีรอบเดินทางหลักในช่วงนี้</p>}
   {otherRounds.length>0&&<details open={visibleRounds.length===0}>
    <summary className="cursor-pointer py-2 text-sm">รอบสั้นหรือข้อมูลไม่พอ ({otherRounds.length})</summary>
    {tripRows(otherRounds)}
   </details>}
   <h4 className="pt-1 text-sm font-medium">รายละเอียดรอบที่ {selectedShare.number}</h4>
   {showDraftButton&&<div className="space-y-1">
    {!shownDraft?.view?<button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm" disabled={shownDraft?.status==='loading'} onClick={()=>void previewRoutine()}>{shownDraft?.status==='loading'?'กำลังสร้างร่าง…':'ดูร่างเส้นทางประจำจากรอบนี้'}</button>:
    <button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm" onClick={clearDraft}>ปิดร่างเส้นทาง</button>}
    {shownDraft?.status==='unavailable'&&<p role="status" className="text-sm">ยังคำนวณร่างจากจุดที่เลือกล่าสุดไม่ได้{shownDraft.view?' แผนที่ยังแสดงร่างก่อนแก้':''}</p>}
    {shownDraft?.view&&<p role="status" className="text-sm">ร่างให้ตรวจเท่านั้น ยังไม่ได้บันทึกหรือเปิดเฝ้าระวัง{shownDraft.view.incomplete?' · ข้อมูลยังไม่ครบ':''}</p>}
    {shownDraft?.view?.usableFixCount!=null&&<p className="text-xs text-muted-foreground">ใช้หมุดจริง {shownDraft.view.usableFixCount} จุดเป็นข้อมูลอ้างอิง{shownDraft.view.excludedFixCount?' · ไม่ใช้ '+shownDraft.view.excludedFixCount+' จุดที่ความแม่นยำไม่พอ':''}</p>}
    {!!shownDraft?.view?.gaps.length&&<details>
     <summary className="cursor-pointer text-sm">ตรวจหรือปรับช่วงที่ต้องประมาณ ({shownDraft.view.gaps.length})</summary>
     <ol className="space-y-1">
      {shownDraft.view.gaps.map((gap,i)=><li key={gap.from+':'+gap.to} className="rounded border border-border p-2 text-sm">
       <p>ช่วง {i+1}: {roundClock.format(new Date(gap.from))} ถึง {roundClock.format(new Date(gap.to))}{gap.kind==='low_accuracy'?' · พิกัดไม่แม่นพอ':' · ช่วงขาดพิกัด'}{gap.routed?'':' · ยังหาเส้นทางไม่ได้'}</p>
       <button type="button" className="min-h-11 px-2 underline" aria-pressed={pickingGap===i} disabled={mapUnavailable||shownDraft.status==='loading'||(waypoints[i]?.length??0)>=3||manualPoints.length>=12}
        onClick={()=>setPickingGap(v=>v===i?null:i)}>{pickingGap===i?'ยกเลิกเลือกบนแผนที่':'เพิ่มจุดผ่านบนแผนที่'}</button>
       {!!waypoints[i]?.length&&<button type="button" className="min-h-11 px-2 underline" disabled={shownDraft.status==='loading'}
        onClick={()=>{setWaypoints(v=>({...v,[i]:v[i].slice(0,-1)}));setChangedVia(true);}}>เอาจุดล่าสุดออก ({waypoints[i].length})</button>}
      </li>)}
     </ol>
    </details>}
    {pickingGap!==null&&<p className="text-sm" role="status">แตะถนนที่ต้องการให้ผ่านบนแผนที่ ช่วงที่ {pickingGap+1}</p>}
    {changedVia&&<button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm" disabled={shownDraft?.status==='loading'}
     onClick={()=>void previewRoutine()}>{shownDraft?.status==='loading'?'กำลังคำนวณ…':'คำนวณร่างใหม่ตามจุดที่เลือก'}</button>}
    {shownDraft?.view?.alignment&&shownDraft.status==='ready'&&!shownDraft.view.incomplete&&!changedVia&&<div className="space-y-2 rounded border border-border p-2">
     <label className="block text-sm">ชื่อร่างเส้นทาง <input maxLength={80} value={name} disabled={saving} onChange={e=>setName(e.target.value)} className="block min-h-11 w-full rounded border px-2"/></label>
     <label className="block text-sm"><input type="checkbox" checked={reviewed} disabled={saving} onChange={e=>setReviewed(e.target.checked)}/> ตรวจแนวเส้นทางแล้ว รวมถึงช่วงเส้นประ</label>
     <button type="button" className="min-h-11 rounded border px-3 text-sm" disabled={saving||!reviewed||!name.trim()} onClick={()=>void saveReviewedDraft()}>{saving?'กำลังบันทึก…':'บันทึกเป็นร่าง'}</button>
    </div>}
    {savedMessage&&<p role="status" className="text-sm">{savedMessage}</p>}
   </div>}
   <p className="text-sm"><strong>{roundStatus(selectedShare.state)}</strong> · {roundPoints.length} จุด</p>
   <p className="text-sm">เริ่มแชร์ {thai.format(new Date(selectedShare.startedAt))}{selectedShare.endedAt?' · สิ้นสุด '+thai.format(new Date(selectedShare.endedAt)):''}</p>
   {shareStats&&<div className="space-y-1 text-sm">
    <p>ระยะเวลารอบแชร์: {shareStats.elapsedSeconds===null?'ยังไม่จบรอบ':elapsed(shareStats.elapsedSeconds)}</p>
    <p>{shareStats.missingIntervals||selectedShare.partial?'ระยะทางเฉพาะช่วงที่มีข้อมูล':'ระยะทางประมาณการ'}: {shareStats.distanceMeters===null?'ข้อมูลไม่พอ':shareStats.distanceMeters===0?'ไม่พบการเคลื่อนที่ชัดเจน':'ประมาณ '+km.format(shareStats.distanceMeters/1000)+' กม.'}</p>
    {shareStats.missingIntervals>0&&<p className="text-xs text-muted-foreground">ไม่รวม {shareStats.missingIntervals} ช่วงที่พิกัดขาดหรือไม่แม่นพอ แต่ยังนับเป็นรอบเดียวกัน</p>}
    {selectedShare.partial&&<p className="text-xs text-muted-foreground">มีพิกัดให้ดูเพียงบางส่วนของรอบนี้</p>}
    {selectedShare.state==='stopped'&&!selectedShare.partial&&shareStats.roundTrip&&<div className="grid gap-2 sm:grid-cols-2"><TripLegCard title="ขาไป (ประมาณการ)" leg={shareStats.roundTrip.outbound}/><TripLegCard title="ขากลับ (ประมาณการ)" leg={shareStats.roundTrip.returning}/></div>}
   </div>}
  </section>:<p className="text-sm">ไม่มีรอบแชร์ที่ดูได้ในช่วงนี้</p>)}
  {selectedShare&&!highlight&&<p className="text-sm" role="status">รอบที่เลือกไม่มีพิกัดให้แสดง</p>}
  {highlight&&points&&<>
   {current?.rounds===undefined&&selectedWindow&&<section className="space-y-2 rounded-lg border border-border p-3" aria-label="สรุปช่วงการเดินทาง">
    <h3 className="font-medium">สรุปช่วงการเดินทาง</h3>
    {windows.length>1&&<label className="block text-sm">เลือกช่วงที่บันทึก
     <select className="mt-1 block min-h-11 w-full rounded-lg border border-border bg-background px-2 text-sm" value={selectedWindow.start} onChange={e=>setWindowStart(Number(e.target.value))}>
      {windows.map(w=><option key={w.start} value={w.start}>{thai.format(new Date(points[w.start].occurredAt))} ถึง {thaiClock.format(new Date(points[w.end].occurredAt))}{w.totals.distanceMeters===0?' · ไม่พบการเคลื่อนที่ชัดเจน':''}</option>)}
     </select>
    </label>}
    <p className="text-sm">{thai.format(new Date(points[selectedWindow.start].occurredAt))} ถึง {thaiClock.format(new Date(points[selectedWindow.end].occurredAt))} · {selectedWindow.end-selectedWindow.start+1} จุด</p>
    {selectedWindow.end===selectedWindow.start?<p className="text-sm">ช่วงนี้มีพิกัดเดียว ยังสรุปเวลาและระยะทางไม่ได้</p>:
     selectedWindow.roundTrip?<><p className="text-xs text-muted-foreground">ประมาณการขาไป–ขากลับจากพิกัดที่กลับมาใกล้จุดเริ่มต้น</p><div className="grid gap-2 sm:grid-cols-2"><TripLegCard title="ขาไป (ประมาณการ)" leg={selectedWindow.roundTrip.outbound}/><TripLegCard title="ขากลับ (ประมาณการ)" leg={selectedWindow.roundTrip.returning}/></div></>:
     <><TripLegCard title="รวมช่วงที่เลือก" leg={selectedWindow.totals}/><p className="text-xs text-muted-foreground">ช่วงนี้ยังแยกขาไป–ขากลับจากพิกัดไม่ได้ชัดเจน</p></>}
    <p className="text-xs text-muted-foreground">เวลารวมการจอด ระยะทางประมาณจากหมุด GPS ไม่ใช่ระยะตามถนน แต่ละช่วงแยกเมื่อเริ่มแชร์ใหม่หรือมีพิกัดขาด</p>
   </section>}
   {!shownDraft?.view&&through&&(!shownRoad?<p role="status" className="text-xs text-muted-foreground">กำลังคำนวณเส้นตามถนน…</p>:
    (shownRoad.data?.lines.length??0)>0?<p className="text-xs text-violet-800">เส้นสีม่วงคือเส้นทางประมาณการตามถนน{shownRoad.data?.partial?' · แสดงเฉพาะช่วงที่คำนวณได้':''}</p>:
    <p className="text-xs text-muted-foreground">ยังแสดงเส้นตามถนนไม่ได้ ยังดูหมุดพิกัดจริงได้ตามเดิม</p>)}
   {shownDraft?.view&&<p className="text-xs text-muted-foreground">หมุดคือพิกัดจริง · เส้นสีม่วงคือแนวประมาณจากช่วงที่มีพิกัด · เส้นประสีส้มคือช่วงที่ต้องประมาณ ({shownDraft.view.gaps.length} ช่วง) ไม่ได้แปลว่าสัญญาณหายทุกช่วง</p>}
   <p className="text-xs text-muted-foreground">{selectedShare?`แผนที่แสดงเฉพาะพิกัดของรอบที่ ${selectedShare.number}`:'แผนที่ประวัติใน 24 ชั่วโมงล่าสุด'} · แตะหมุดเพื่อดูเลขลำดับและเวลาที่บันทึกจริง</p>
   {lowAccuracyCount>0&&<p className="text-xs text-muted-foreground">มี {lowAccuracyCount} จุดที่คลาดเคลื่อนเกิน 100 ม. ไม่แสดงบนแผนที่ แต่ยังอยู่ในรายละเอียด</p>}
   {highlight&&!mapHighlight&&<p className="text-xs text-muted-foreground">จุดที่ {selectedIndex+1} คลาดเคลื่อนสูง ไม่แสดงตำแหน่งบนแผนที่</p>}
   {historySamples.length===0?<p role="status">ยังไม่มีพิกัดที่แม่นพอสำหรับแผนที่</p>:import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapUnavailable?
     <Suspense fallback={<p role="status">กำลังเปิดแผนที่ประวัติ</p>}><Street key={scopeKey+':'+roundKey} point={mapHighlight} fresh={true} source="osm-standard" historySamples={historySamples} historyRoad={shownDraft?.view?.sampled??shownRoad?.data?.lines} routineGapRoad={shownDraft?.view?.inferred} anchors={manualPoints} onChoose={pickingGap!==null?pickWaypoint:undefined} onUnavailable={()=>setMapUnavailable(true)}/></Suspense>:
     <p role="status">แผนที่ถนนไม่พร้อม ยังดูรายการพิกัดตามเวลาได้</p>}
   <details open={detailsOpen} onToggle={e=>setDetailsOpen(e.currentTarget.open)} className="space-y-2">
    <summary className="cursor-pointer py-2 text-sm font-medium">ดูรายละเอียดจุดพิกัด</summary>
   {detailsOpen&&<>
   {mapPoints.length>=3&&<section className="space-y-2 rounded-lg border border-border p-3" aria-label="สรุปเที่ยวไป–กลับ">
    <button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm" aria-expanded={tripOpen} onClick={()=>{setTripOpen(!tripOpen);setTripPoints([]);setTripHint('');}}>{tripOpen?'ปิดการเลือกเวลา':'เลือกเวลาแบ่งขาเอง'}</button>
    {tripOpen&&<>
     {!trip&&<p className="text-sm" role="status">เลือกเวลา «{legLabels[tripPoints.length]}» จากรายการด้านล่าง</p>}
     {tripHint&&<p className="text-sm text-muted-foreground" role="status">{tripHint}</p>}
     {tripPoints.length>0&&<div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
      {tripPoints.map((i,j)=><span key={j}>{legLabels[j]}: {thai.format(new Date(mapPoints[i].occurredAt))}</span>)}
      <button type="button" className="min-h-11 rounded-lg border border-border px-3 text-sm" onClick={()=>{setTripPoints([]);setTripHint('');}}>เลือกเวลาใหม่</button>
     </div>}
     {trip&&<div className="grid gap-2 sm:grid-cols-2"><TripLegCard title="ขาไป" leg={trip.outbound}/><TripLegCard title="ขากลับ" leg={trip.returning}/></div>}
     <p className="text-xs text-muted-foreground">เวลานับระหว่างพิกัดที่เลือก รวมเวลาจอด ระยะทางรวมเส้นตรงระหว่างหมุด GPS ที่ใช้ได้ ไม่ใช่ระยะตามเส้นสีม่วงหรือเลขไมล์รถ</p>
    </>}
   </section>}
   <ol className="max-h-64 space-y-1 overflow-y-auto" aria-label="รายการเวลาพิกัด">
    {detailRows.map((p,j)=>{
     const i=detailEnd-1-j;
     return <li key={i} className="py-1">
       <button type="button" aria-pressed={i===selectedIndex} className={'min-h-11 w-full rounded-lg border border-border px-3 py-2 text-left text-sm'+(i===selectedIndex?' bg-accent':'')} onClick={()=>chooseHistoryPoint(i)}>
        จุดที่ {i+1} · <time dateTime={p.occurredAt}>{thai.format(new Date(p.occurredAt))}</time> · คลาดเคลื่อนประมาณ {Math.ceil(p.accuracyMeters)} ม.{p.accuracyMeters>100&&" · ไม่แสดงบนแผนที่"}
       </button>
       {i>0&&p.segmentStart&&<p className="px-2 pt-1 text-xs text-muted-foreground">ช่วงขาดข้อมูลหรือคนละรอบแชร์ ไม่ทราบตำแหน่งระหว่างจุด</p>}
     </li>;
    })}
   </ol>
   {detailPageCount>1&&<nav aria-label="หน้ารายการพิกัด" className="flex flex-wrap items-center justify-between gap-2 text-sm">
    <button type="button" className="min-h-11 rounded-lg border border-border px-3 disabled:opacity-50" disabled={shownDetailPage===0} onClick={()=>setDetailPage(p=>Math.max(0,p-1))}>ใหม่กว่า</button>
    <span role="status">หน้า {shownDetailPage+1} / {detailPageCount} · {detailStart+1}–{detailEnd} จาก {mapPoints.length} จุด</span>
    <button type="button" className="min-h-11 rounded-lg border border-border px-3 disabled:opacity-50" disabled={shownDetailPage+1>=detailPageCount} onClick={()=>setDetailPage(p=>Math.min(detailPageCount-1,p+1))}>เก่ากว่า</button>
   </nav>}
   </>}
   </details>
  </>}
 </div>;
}
