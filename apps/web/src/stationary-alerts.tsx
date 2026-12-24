import {useEffect,useRef,useState,type FormEvent} from 'react';
import {createPortal} from 'react-dom';
import {StopPushToggle} from './stop-push-toggle';
import {RoutinePushToggle} from './routine-push-toggle';
import type {VehicleLocationScope} from './vehicle-location-model';

const endpoint='/api/vehicles/owner-stationary-alerts';
const enabled=import.meta.env.VITE_SCC_OWNER_STATIONARY_ALERTS_ENABLED==='true';
type BaseNotice={id:string;label:string;observedAt:string;acknowledgedAt?:string|null};
type Notice=BaseNotice&({kind:'stationary'|'signal_lost';observedMinutes:number;missionLabel?:string;missionThresholdMinutes?:number;missionOutside?:boolean}|{kind:'overspeed';limitKmh:number;peakKmh:number;observedSeconds:number}|{kind:'off_route';distanceMeters:number;toleranceMeters:number});
type Pref={enabled:boolean;thresholdMinutes:number};
const description=(e:Notice)=>e.kind==='off_route'?'ออกนอกเส้นทางประมาณ '+e.distanceMeters+' ม. (กำหนด '+e.toleranceMeters+' ม.)':e.kind==='overspeed'?'ความเร็วประมาณ '+e.peakKmh+' กม./ชม. เกินกำหนด '+e.limitKmh+' กม./ชม. ต่อเนื่อง '+e.observedSeconds+' วินาที':e.kind==='signal_lost'
 ? 'ยังไม่ได้รับตำแหน่งจากโทรศัพท์อย่างน้อย '+e.observedMinutes+' นาที'
 : e.missionLabel?'จอดที่ '+e.missionLabel+' '+e.observedMinutes+' นาที เกินเวลาภารกิจ '+e.missionThresholdMinutes+' นาที':(e.missionOutside?'จอดนอกจุดภารกิจอย่างน้อย ':'อยู่บริเวณเดิมอย่างน้อย ')+e.observedMinutes+' นาที';
const format=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
async function call(token:string,input:Record<string,unknown>,signal:AbortSignal){
 const r=await fetch(endpoint,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(input),cache:'no-store',signal});
 if(!r.ok)throw Error('Unavailable');
 return await r.json();
}
export function StationaryInbox({token,historyTarget,showLatest=true}:{token:string;historyTarget:HTMLElement|null;showLatest?:boolean}){
 const [result,setResult]=useState<{token:string;events:Notice[]}|null>(null);
 const [loadFailed,setLoadFailed]=useState(false);
 const [confirmed,setConfirmed]=useState<{token:string;keys:Record<string,string>}|null>(null);
 const [pending,setPending]=useState<string|null>(null),[ackError,setAckError]=useState(false);
 const ack=useRef<AbortController|null>(null);
 const noticeKey=(e:Notice)=>e.kind+':'+e.id;
 useEffect(()=>{setPending(null);setAckError(false);setConfirmed(null);return()=>{ack.current?.abort();ack.current=null;};},[token]);
 async function acknowledge(e:Notice){
  if(ack.current||e.acknowledgedAt!==null)return;
  const c=new AbortController();ack.current=c;setPending(noticeKey(e));setAckError(false);
  try{
   const r=await call(token,{action:'acknowledge',noticeId:e.id,noticeKind:e.kind},AbortSignal.any([c.signal,AbortSignal.timeout(8000)]));
   if(r.status!=='ready'||r.noticeId!==e.id||r.noticeKind!==e.kind||typeof r.acknowledgedAt!=='string'||!Number.isFinite(Date.parse(r.acknowledgedAt)))throw Error();
   if(!c.signal.aborted)setConfirmed(previous=>({token,keys:{...(previous?.token===token?previous.keys:{}),[noticeKey(e)]:r.acknowledgedAt}}));
  }catch{if(!c.signal.aborted)setAckError(true);}
  finally{if(ack.current===c){ack.current=null;setPending(null);}}
 }
 useEffect(()=>{
  if(!enabled)return;
  let alive=true,timer:number|undefined,ctrl:AbortController|undefined;
  function stop(){if(timer!==undefined)window.clearTimeout(timer);timer=undefined;ctrl?.abort();ctrl=undefined;}
  async function load(){
   if(!alive||ctrl||document.visibilityState!=='visible')return;
   const c=new AbortController();ctrl=c;
   try{
    const r=await call(token,{action:'inbox'},AbortSignal.any([c.signal,AbortSignal.timeout(8000)]));
    if(alive&&!c.signal.aborted){const ok=r.status==='ready'&&Array.isArray(r.events);setResult(ok?{token,events:r.events}:null);setLoadFailed(!ok);}
   }catch{if(alive&&!c.signal.aborted){setResult(null);setLoadFailed(true);}}
   finally{if(ctrl===c){ctrl=undefined;if(alive&&document.visibilityState==='visible')timer=window.setTimeout(()=>{timer=undefined;void load();},30000);}}
  }
  function refresh(){stop();if(document.visibilityState==='visible')void load();else setResult(null);}
  document.addEventListener('visibilitychange',refresh);window.addEventListener('pageshow',refresh);void load();
  return()=>{alive=false;stop();document.removeEventListener('visibilitychange',refresh);window.removeEventListener('pageshow',refresh);};
 },[token]);
 const events=result?.token===token?result.events.map(e=>({...e,acknowledgedAt:(confirmed?.token===token?confirmed.keys[noticeKey(e)]:undefined)??e.acknowledgedAt})):[];
 if((!enabled||!events.length)&&!historyTarget)return null;
 const latest=events.find(e=>!e.acknowledgedAt);
 return <>
 {enabled&&showLatest&&latest&&<section aria-label="แจ้งเตือนตำแหน่งรถ" className="space-y-2 rounded-xl border border-border p-3">
  {latest&&<div className="flex items-start justify-between gap-2">
   <p className="min-w-0 flex-1 text-sm" role="status">{latest.label}: {description(latest)}</p>
   {latest.acknowledgedAt===null&&<button type="button" onClick={()=>void acknowledge(latest)} disabled={pending!==null}
    className="min-h-11 shrink-0 rounded-lg border border-border bg-surface px-3 text-sm font-semibold text-action-ink disabled:opacity-60">{pending===noticeKey(latest)?'กำลังบันทึก':'รับทราบ'}</button>}
  </div>}
  {ackError&&<p role="alert" className="text-xs text-muted-foreground">ยังบันทึกรับทราบไม่ได้ ลองอีกครั้ง</p>} </section>}
 {historyTarget&&createPortal(<section aria-label="ประวัติแจ้งเตือน" className="space-y-3 rounded-xl border border-border bg-surface p-3"><h2 className="font-semibold">ประวัติแจ้งเตือน</h2>
   {!enabled?<p className="text-sm text-muted-foreground">ยังไม่เปิดประวัติแจ้งเตือนประเภทนี้</p>:loadFailed?<p role="status" className="text-sm text-muted-foreground">ยังโหลดรายการแจ้งเตือนไม่ได้ กรุณาลองใหม่</p>:!result||result.token!==token?<p role="status" className="text-sm text-muted-foreground">กำลังตรวจสอบรายการ…</p>:events.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีประวัติแจ้งเตือน</p>:<ol className="space-y-2">{events.map(e=><li key={noticeKey(e)} className="text-sm">{e.label}: {description(e)} · <time dateTime={e.observedAt}>{format.format(new Date(e.observedAt))}</time>{e.acknowledgedAt&&<span className="text-xs text-muted-foreground"> · รับทราบแล้ว</span>}</li>)}</ol>}
  </section>,historyTarget)}
 </>;
}
export function StationaryPreference({token,scope}:{token:string;scope:VehicleLocationScope}){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const scopeKey=[kind,vehicleId,periodId,scopeId].join(':');
 const [pref,setPref]=useState<{key:string;token:string;value:Pref}|null>(null);
 const [open,setOpen]=useState(false),[saving,setSaving]=useState(false),[message,setMessage]=useState('');
 const value=pref?.key===scopeKey&&pref.token===token?pref.value:null;
 useEffect(()=>{
  if(!enabled||!open)return;
  const c=new AbortController();setMessage('');setSaving(false);
  void call(token,{action:'get',kind,vehicleId,periodId,scopeId},AbortSignal.any([c.signal,AbortSignal.timeout(8000)]))
   .then(r=>{if(!c.signal.aborted&&r.status==='ready')setPref({key:scopeKey,token,value:{enabled:r.enabled,thresholdMinutes:r.thresholdMinutes}});})
   .catch(()=>{if(!c.signal.aborted)setMessage('ยังเปิดการตั้งค่าไม่ได้');});
  return()=>c.abort();
 },[open,scopeKey,kind,vehicleId,periodId,scopeId,token]);
 if(!enabled)return null;
 const field=(value:Pref)=>setPref({key:scopeKey,token,value});
 const save=async(e:FormEvent)=>{
  e.preventDefault();if(!value||saving)return;
  setSaving(true);setMessage('');
  try{
   const r=await call(token,{action:'set',kind,vehicleId,periodId,scopeId,...value},AbortSignal.timeout(8000));
   if(r.status!=='ready')throw Error();
   setMessage('บันทึกแล้ว');
  }catch{setMessage('ยังบันทึกไม่ได้');}
  finally{setSaving(false);}
 };
 return <section className="space-y-2" aria-label="ตั้งค่าแจ้งเตือนรถอยู่บริเวณเดิม">
  <button type="button" aria-expanded={open} className="min-h-11 rounded-lg border border-border px-3 text-sm" onClick={()=>{setOpen(x=>!x);setPref(null);setMessage('');}}>ตั้งค่าแจ้งเตือนจอดนาน</button>
  {open&&(!value?<p role="status" className="text-sm">{message||'กำลังตรวจสิทธิ์…'}</p>:<form onSubmit={save} className="space-y-2 rounded-xl border border-border p-3">
   <fieldset disabled={saving} className="space-y-2">
    <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={value.enabled} onChange={e=>field({...value,enabled:e.target.checked})}/>{import.meta.env.VITE_SCC_OWNER_MISSION_STOPS_ENABLED==='true'?'แจ้งเมื่อรถจอดนานนอกจุดภารกิจ':'แจ้งเมื่อรถอยู่บริเวณเดิม'}</label>
    <label className="block text-sm">แจ้งเมื่อผ่าน (นาที) <input name="stationary-minutes" className="min-h-10 w-24 rounded border border-border bg-surface px-2" type="number" min="5" max="120" step="1" required value={Number.isNaN(value.thresholdMinutes)?'':value.thresholdMinutes} onChange={e=>field({...value,thresholdMinutes:e.target.valueAsNumber})}/></label>
    <button type="submit" className="min-h-11 rounded-lg border border-border px-3 text-sm">บันทึกการตั้งค่า</button>
   </fieldset>
   {message&&<p role="status" className="text-sm">{message}</p>}
  </form>)}
  {open&&<StopPushToggle token={token}/>}
  {open&&<RoutinePushToggle token={token}/>}
 </section>;
}
