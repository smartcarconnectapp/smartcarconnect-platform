import {locationRequest} from './history-access';
import {lazy,Suspense,useEffect,useMemo,useRef,useState} from 'react';
import type {VehicleLocationScope} from './vehicle-location-model';
import type {HistoryPoint} from './owner-position-history';
import {confirmedRoundSummary} from './owner-trip-summary';
import {summarizeDisplaySpeed} from './gps-display-speed';
import {RoutineRoute} from './routine-route';
const Street=lazy(()=>import('./street-location-map').then(x=>({default:x.StreetLocationMap})));
type Round={roundKey:string;startedAt:string;endedAt:string|null;state:'active'|'stopped'|'ended_without_stop';edge:boolean;partial:boolean};
type Page={roundKey:string|null;snapshotAt:string;rounds:Round[];points:HistoryPoint[];hasMore:boolean;nextAfter:string|null};
const fmt=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Bangkok'});
const isIso=(v:unknown):v is string=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(v)&&Number.isFinite(Date.parse(v));
const isKey=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const num=(v:unknown,lo:number,hi:number):v is number=>typeof v==='number'&&Number.isFinite(v)&&v>=lo&&v<=hi;
const obj=(v:unknown)=>v!==null&&typeof v==='object'&&!Array.isArray(v)?v as Record<string,unknown>:null;
export function readEdgeHistoryPage(raw:unknown,s:VehicleLocationScope,key:string|null):Page|null{
 const r=obj(raw),actual=obj(r?.scope);
 if(r?.status!=='ready'||!actual||(['kind','vehicleId','periodId','scopeId'] as const).some(k=>actual[k]!==s[k])||r.roundKey!==key||
  !isIso(r.snapshotAt)||typeof r.hasMore!=='boolean'||(r.nextAfter!==null&&!isIso(r.nextAfter))||!Array.isArray(r.rounds)||r.rounds.length>100||
  !Array.isArray(r.points)||r.points.length>500)return null;
 const rounds:Round[]=[],points:HistoryPoint[]=[];
 for(const data of r.rounds){
  const q=obj(data);if(!q||!isKey(q.roundKey)||!isIso(q.startedAt)||typeof q.edge!=='boolean'||typeof q.partial!=='boolean'||
    (q.state!=='active'&&q.state!=='stopped'&&q.state!=='ended_without_stop')||
    (q.state==='active'?q.endedAt!==null:!isIso(q.endedAt)||q.endedAt<q.startedAt))return null;
  rounds.push(q as Round);
 }
 for(const data of r.points){const q=obj(data);if(!q||!isIso(q.occurredAt)||!isIso(q.receivedAt)||q.occurredAt>q.receivedAt||!num(q.latitude,-90,90)||
  !num(q.longitude,-180,180)||!num(q.accuracyMeters,0,10000)||typeof q.segmentStart!=='boolean'||
  (points.length&&points.at(-1)!.occurredAt>=q.occurredAt))return null;
  points.push({occurredAt:q.occurredAt,receivedAt:q.receivedAt,latitude:q.latitude,longitude:q.longitude,accuracyMeters:q.accuracyMeters,segmentStart:q.segmentStart});
 }
 if((key===null?points.length!==0:rounds.length!==0)||new Set(rounds.map(x=>x.roundKey)).size!==rounds.length||
  (r.hasMore&&r.nextAfter===null))return null;
 return {roundKey:key,snapshotAt:r.snapshotAt,rounds,points,hasMore:r.hasMore,nextAfter:r.nextAfter};
}
export function accurateEdgeTrace(points:readonly HistoryPoint[]){
 const lines:[number,number][][]=[];let current:[number,number][]=[],last:string|null=null;
 const flush=()=>{if(current.length>1)lines.push(current);current=[];last=null;};
 for(const p of points){if(p.accuracyMeters>30||p.accuracyMeters<=0){flush();continue;}
  if(p.segmentStart||(last&&Date.parse(p.occurredAt)-Date.parse(last)>180000))flush();
  current.push([p.latitude,p.longitude]);last=p.occurredAt;
 }
 flush();return lines;
}
export function EdgeRoundHistory({token,scope,onFallback}:{token:string;scope:VehicleLocationScope;onFallback:()=>void}){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const [catalog,setCatalog]=useState<Page|null>(null),[round,setRound]=useState<Round|null>(null);
 const [points,setPoints]=useState<HistoryPoint[]>([]),[page,setPage]=useState<Page|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[mapUnavailable,setMapUnavailable]=useState(false),[archiveBusy,setArchiveBusy]=useState(false);
 const request=useRef<AbortController|null>(null),archiveRequest=useRef<AbortController|null>(null);
 const identityKey=[kind,vehicleId,periodId,scopeId].join(':');
 const call=async(key:string|null,after:string|null,snapshotAt:string|null,c:AbortController)=>{
  const r=await locationRequest(scope,token,'/api/vehicles/owner-position-history-edge-page',{method:'POST',cache:'no-store',redirect:'error',
   headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({kind,vehicleId,periodId,scopeId,roundKey:key,after,snapshotAt}),
   signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)])});
  if(r.status===404)return 'closed' as const;
  return r.ok?readEdgeHistoryPage(await r.json(),{kind,vehicleId,periodId,scopeId},key):null;
 };
 const refresh=async()=>{
  request.current?.abort();const c=new AbortController();request.current=c;
  setBusy(true);setMessage('');setCatalog(null);setRound(null);setPoints([]);setPage(null);
  try{const p=await call(null,null,null,c);if(c.signal.aborted)return;
   if(p==='closed'){onFallback();return;}if(!p){setMessage('ยังโหลดประวัติไม่ได้');return;}setCatalog(p);
  }catch{if(!c.signal.aborted)setMessage('ยังโหลดประวัติไม่ได้');}finally{if(!c.signal.aborted)setBusy(false);}
 };
 useEffect(()=>{void refresh();return()=>{request.current?.abort();archiveRequest.current?.abort();};},[identityKey,token]);
 const loadRound=async(r:Round,more=false)=>{
  if(!catalog)return;
  request.current?.abort();const c=new AbortController();request.current=c;
  setBusy(true);setMessage('');setMapUnavailable(false);
  if(!more){setRound(r);setPoints([]);setPage(null);}
  try{const p=await call(r.roundKey,more?page?.nextAfter??null:null,catalog.snapshotAt,c);
   if(c.signal.aborted)return;if(!p||p==='closed'){setMessage('ยังโหลดรอบนี้ไม่ได้ กรุณาอัปเดตรายการ');return;}
   setPoints(old=>more?[...old,...p.points.map((x,i)=>i===0&&old.length?{...x,segmentStart:false}:x)]:p.points);setPage(p);
  }catch{if(!c.signal.aborted)setMessage('ยังโหลดรอบนี้ไม่ได้');}finally{if(!c.signal.aborted)setBusy(false);}
 };
 const moreRounds=async()=>{
  if(!catalog?.hasMore||!catalog.nextAfter)return;
  request.current?.abort();const c=new AbortController();request.current=c;setBusy(true);
  try{const p=await call(null,catalog.nextAfter,catalog.snapshotAt,c);if(!c.signal.aborted&&p&&p!=='closed')setCatalog({...p,rounds:[...catalog.rounds,...p.rounds]});}
  catch{if(!c.signal.aborted)setMessage('ยังโหลดรอบเพิ่มเติมไม่ได้');}finally{if(!c.signal.aborted)setBusy(false);}
 };
 const openArchive=async()=>{
  archiveRequest.current?.abort();const c=new AbortController();archiveRequest.current=c;setArchiveBusy(true);setMessage('');
  try{
   const r=await locationRequest(scope,token,'/api/vehicles/owner-edge-archive-issue',{method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({kind,vehicleId,periodId,scopeId,deviceId:null}),signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)])});
   if(!r.ok){setMessage('ไม่พบโทรศัพท์เจ้าของรถที่พร้อมเปิดประวัติ โปรดใช้เครื่องที่เชื่อมบัญชีไว้');return;}
   const b=obj(await r.json());if(b?.status!=='ready'||typeof b.requestId!=='string'||!/^[a-f0-9-]{36}$/.test(b.requestId)){setMessage('ยังเปิดประวัติบนเครื่องไม่ได้');return;}
   if(!c.signal.aborted)window.location.assign('https://smartcarconnect.vercel.app/gps/phone.html?historyRequest='+b.requestId);
  }catch{if(!c.signal.aborted)setMessage('ยังเปิดประวัติบนเครื่องไม่ได้');}finally{if(!c.signal.aborted)setArchiveBusy(false);}
 };
 const trace=useMemo(()=>accurateEdgeTrace(points),[points]),summary=round&&page&&!page.hasMore?confirmedRoundSummary(points.map(p=>({...p,accuracyMeters:p.accuracyMeters<=30?p.accuracyMeters:10000})),round.startedAt,round.endedAt):null;
 const speedSummary=useMemo(()=>import.meta.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED==='true'&&round&&page&&!page.hasMore?summarizeDisplaySpeed(points):null,[round,page,points]);
 const minutes=(seconds:number)=>Math.round(seconds/60);
 const last=points.filter(p=>p.accuracyMeters>0&&p.accuracyMeters<=30).at(-1);
 const btn='min-h-11 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink';
 return <div className="space-y-3 rounded-xl border border-border p-3">
  <div className="flex flex-wrap gap-2"><button type="button" className={btn} onClick={()=>void refresh()} disabled={busy}>อัปเดต</button>
   {/Android/i.test(navigator.userAgent)&&<button type="button" className={btn} onClick={()=>void openArchive()} disabled={archiveBusy}>ประวัติบนโทรศัพท์</button>}
  </div>
  <p className="text-xs text-muted-foreground">ประวัติบนระบบ: เก็บ 7 วันที่รถมีข้อมูลตำแหน่งล่าสุด (วันที่ไม่ได้ส่งตำแหน่งไม่นับ)</p>
  {message&&<p role="status" className="text-sm text-muted-foreground">{message}</p>}
  {busy&&<p role="status">กำลังโหลด</p>}
  {catalog&&catalog.rounds.length===0&&<p>ยังไม่มีรอบเดินทางในช่วงที่ดูได้</p>}
  {catalog&&<div className="space-y-1">
   <label htmlFor="edge-round-select" className="text-sm font-medium">เลือกรอบเดินทาง</label>
   <select id="edge-round-select" className="w-full min-h-11 rounded-lg border border-border bg-background p-2 text-sm" value={round?.roundKey??''} disabled={busy}
    onChange={e=>{const r=catalog.rounds.find(x=>x.roundKey===e.target.value);if(r)void loadRound(r);}}>
    <option value="">เลือกรอบ</option>{catalog.rounds.map(r=><option key={r.roundKey} value={r.roundKey}>{fmt.format(new Date(r.startedAt))} · {r.state==='stopped'?'ปิดแชร์แล้ว':r.state==='active'?'กำลังแชร์':'สิ้นสุด'}</option>)}
   </select>
   {catalog.hasMore&&<button type="button" className={btn} disabled={busy} onClick={()=>void moreRounds()}>โหลดรอบเพิ่มเติม</button>}
  </div>}
  {import.meta.env.VITE_SCC_GPS_ROUTINE_ROUTE_ENABLED==="true"&&<RoutineRoute token={token} scope={scope} roundKey={round?.edge&&round.state==="stopped"&&!round.partial?round.roundKey:null}/>}
  {round&&<section className="space-y-2">
   <p className="text-sm">{fmt.format(new Date(round.startedAt))}{round.endedAt?' – '+fmt.format(new Date(round.endedAt)):''}</p>
   <p className="text-sm">โหลดแล้ว {points.length} จุด{page?.hasMore?' (ยังไม่ครบรอบ)':''}</p>
   <p className="text-xs text-muted-foreground">จุดคลาดเคลื่อนเกิน 30 ม. ไม่ใช้ลากเส้นแม่นยำ: {points.filter(p=>p.accuracyMeters>30||p.accuracyMeters<=0).length} จุด</p>
   {round.partial&&<p className="text-sm">ข้อมูลรอบนี้เก็บได้บางส่วน</p>}
   {page?.hasMore&&<button type="button" className={btn} disabled={busy} onClick={()=>void loadRound(round,true)}>โหลดพิกัดถัดไป</button>}
   {summary&&<p className="text-sm">ระยะจากพิกัดที่ใช้ได้: {summary.distanceMeters===null?'ข้อมูลไม่พอ':(summary.distanceMeters/1000).toFixed(2)+' กม. (ประมาณ)'}</p>}
   {speedSummary&&<p className="text-sm text-muted-foreground">ความเร็วสูงสุดจากพิกัด {speedSummary.peakKmh===null?'ไม่ทราบ':'ประมาณ '+speedSummary.peakKmh+' กม./ชม.'} · เคลื่อนที่ {minutes(speedSummary.movingSeconds)} นาที · หยุดเคลื่อนที่ {minutes(speedSummary.stoppedSeconds)} นาที{speedSummary.unknownSeconds>0?' · ข้อมูลไม่พอ '+minutes(speedSummary.unknownSeconds)+' นาที':''}</p>}
   {last&&import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'&&!mapUnavailable&&<Suspense fallback={<p>กำลังเปิดแผนที่</p>}>
    <Street key={round.roundKey} point={last} fresh={false} source="osm-standard" historyTrace={trace} onUnavailable={()=>setMapUnavailable(true)}/>
   </Suspense>}
   {!last&&page&&<p className="text-sm">ยังไม่มีพิกัดที่แม่นยำพอสำหรับวาดเส้นทาง</p>}
  </section>}
 </div>;
}
