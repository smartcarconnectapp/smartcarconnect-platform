import {useEffect,useState,type FormEvent} from 'react';
import type {VehicleLocationScope} from './vehicle-location-model';
import {SpeedPushToggle} from './speed-push-toggle';
const enabled=import.meta.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED==='true';
const endpoint='/api/vehicles/owner-stationary-alerts';
type Pref={enabled:boolean;limitKmh:number};
const valid=(x:unknown):x is Pref=>!!x&&typeof x==='object'&&typeof (x as Pref).enabled==='boolean'&&Number.isInteger((x as Pref).limitKmh)&&(x as Pref).limitKmh>=20&&(x as Pref).limitKmh<=200;
async function call(token:string,scope:VehicleLocationScope,action:'speed-get'|'speed-set',value:Pref|undefined,signal:AbortSignal){
 const {kind,scopeId,vehicleId,periodId}=scope;
 const r=await fetch(endpoint,{method:'POST',cache:'no-store',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,kind,scopeId,vehicleId,periodId,...value}),signal});
 if(!r.ok)throw Error('Unavailable');
 const data=await r.json();if(data.status!=='ready'||!valid(data))throw Error('Invalid');
 return {enabled:data.enabled,limitKmh:data.limitKmh};
}
export function SpeedPreference({token,scope}:{token:string;scope:VehicleLocationScope}){
 const key=[scope.kind,scope.scopeId,scope.vehicleId,scope.periodId].join(':');
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const [record,setRecord]=useState<{token:string;key:string;value:Pref}|null>(null);
 const value=record?.token===token&&record.key===key?record.value:null;
 useEffect(()=>{
  if(!enabled||!open)return;
  const c=new AbortController();setMessage('');setBusy(false);
  void call(token,scope,'speed-get',undefined,AbortSignal.any([c.signal,AbortSignal.timeout(8000)]))
  .then(p=>{if(!c.signal.aborted)setRecord({token,key,value:p});}).catch(()=>{if(!c.signal.aborted)setMessage('ยังเปิดการตั้งค่าไม่ได้');});
  return()=>c.abort();
 },[token,key,open]);
 if(!enabled||(scope.kind==='COMPANY'&&scope.fleetUseId))return null;
 const change=(p:Pref)=>setRecord({token,key,value:p});
 const save=async(e:FormEvent)=>{e.preventDefault();if(!value||busy||!valid(value))return;setBusy(true);setMessage('');
  try{const saved=await call(token,scope,'speed-set',value,AbortSignal.timeout(8000));change(saved);setMessage('บันทึกแล้ว');}
  catch{setMessage('ยังบันทึกไม่ได้');}finally{setBusy(false);}
 };
 return <section className="space-y-2" aria-label="ตั้งค่าแจ้งเตือนความเร็ว">
  <button type="button" aria-expanded={open} className="min-h-11 rounded-lg border border-border px-3 text-sm" onClick={()=>{setOpen(x=>!x);setRecord(null);setMessage('');}}>ตั้งค่าแจ้งเตือนความเร็ว</button>
  {open&&(!value?<p role="status" className="text-sm">{message||'กำลังตรวจสิทธิ์…'}</p>:<form onSubmit={save} className="space-y-2 rounded-xl border border-border p-3">
   <fieldset disabled={busy} className="space-y-2">
    <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={value.enabled} onChange={e=>change({...value,enabled:e.target.checked})}/>ตรวจจับความเร็วเกินกำหนด</label>
    <label className="block text-sm">ความเร็วสูงสุด (กม./ชม.) <input className="min-h-10 w-24 rounded border border-border bg-surface px-2" type="number" min="20" max="200" step="1" required value={Number.isNaN(value.limitKmh)?'':value.limitKmh} onChange={e=>change({...value,limitKmh:e.target.valueAsNumber})}/></label>
    <p className="text-xs text-muted-foreground">บันทึกเหตุแจ้งเตือนใน SmartCarConnect เมื่อพิกัดที่เชื่อถือได้แสดงว่าเกินต่อเนื่องอย่างน้อย 30 วินาทีระหว่างแชร์แบบชุด</p>
    <button type="submit" className="min-h-11 rounded-lg border border-border px-3 text-sm">บันทึกการตั้งค่า</button>
   </fieldset>{message&&<p role="status" className="text-sm">{message}</p>}
  </form>)}
  {open&&value&&<SpeedPushToggle token={token}/>}
 </section>;
}
