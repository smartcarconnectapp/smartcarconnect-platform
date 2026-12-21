import {useEffect,useState,type FormEvent} from 'react';
import type {VehicleLocationScope} from './vehicle-location-model';

const endpoint='/api/vehicles/owner-stationary-alerts';
const enabled=import.meta.env.VITE_SCC_OWNER_STATIONARY_ALERTS_ENABLED==='true';
type Notice={id:string;kind:'stationary'|'signal_lost';label:string;observedAt:string;observedMinutes:number};
type Pref={enabled:boolean;thresholdMinutes:number};
const description=(e:Notice)=>e.kind==='signal_lost'
 ? 'ยังไม่ได้รับตำแหน่งจากโทรศัพท์อย่างน้อย '+e.observedMinutes+' นาที'
 : 'อยู่บริเวณเดิมอย่างน้อย '+e.observedMinutes+' นาที';
const format=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
async function call(token:string,input:Record<string,unknown>,signal:AbortSignal){
 const r=await fetch(endpoint,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(input),cache:'no-store',signal});
 if(!r.ok)throw Error('Unavailable');
 return await r.json();
}
export function StationaryInbox({token}:{token:string}){
 const [result,setResult]=useState<{token:string;events:Notice[]}|null>(null);
 useEffect(()=>{
  if(!enabled)return;
  let alive=true,timer:number|undefined,ctrl:AbortController|undefined;
  function stop(){if(timer!==undefined)window.clearTimeout(timer);timer=undefined;ctrl?.abort();ctrl=undefined;}
  async function load(){
   if(!alive||ctrl||document.visibilityState!=='visible')return;
   const c=new AbortController();ctrl=c;
   try{
    const r=await call(token,{action:'inbox'},AbortSignal.any([c.signal,AbortSignal.timeout(8000)]));
    if(alive&&!c.signal.aborted)setResult(r.status==='ready'&&Array.isArray(r.events)?{token,events:r.events}:null);
   }catch{if(alive&&!c.signal.aborted)setResult(null);}
   finally{if(ctrl===c){ctrl=undefined;if(alive&&document.visibilityState==='visible')timer=window.setTimeout(()=>{timer=undefined;void load();},30000);}}
  }
  function refresh(){stop();if(document.visibilityState==='visible')void load();else setResult(null);}
  document.addEventListener('visibilitychange',refresh);window.addEventListener('pageshow',refresh);void load();
  return()=>{alive=false;stop();document.removeEventListener('visibilitychange',refresh);window.removeEventListener('pageshow',refresh);};
 },[token]);
 const events=result?.token===token?result.events:[];
 if(!enabled||!events.length)return null;
 return <section aria-label="แจ้งเตือนตำแหน่งรถ" className="space-y-2 rounded-xl border border-border p-3">
  <p className="text-sm" role="status">{events[0]!.label}: {description(events[0]!)}</p>
  <details><summary className="cursor-pointer text-sm">ดูแจ้งเตือนย้อนหลัง</summary>
   <ol className="space-y-2 pt-2">{events.map(e=><li key={e.id} className="text-sm">{e.label}: {description(e)} · <time dateTime={e.observedAt}>{format.format(new Date(e.observedAt))}</time></li>)}</ol>
  </details>
 </section>;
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
    <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={value.enabled} onChange={e=>field({...value,enabled:e.target.checked})}/>แจ้งเมื่อรถอยู่บริเวณเดิม</label>
    <label className="block text-sm">แจ้งเมื่อผ่าน (นาที) <input name="stationary-minutes" className="min-h-10 w-24 rounded border border-border bg-surface px-2" type="number" min="5" max="120" step="1" required value={Number.isNaN(value.thresholdMinutes)?'':value.thresholdMinutes} onChange={e=>field({...value,thresholdMinutes:e.target.valueAsNumber})}/></label>
    <button type="submit" className="min-h-11 rounded-lg border border-border px-3 text-sm">บันทึกการตั้งค่า</button>
   </fieldset>
   {message&&<p role="status" className="text-sm">{message}</p>}
  </form>)}
 </section>;
}
