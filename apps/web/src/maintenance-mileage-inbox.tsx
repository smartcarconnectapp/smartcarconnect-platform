import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
type Notice={id:string;vehicleName:string;workName:string;dueKm:number;currentKm:number;approximate:boolean;observedAt:string;acknowledgedAt:string|null;resolvedAt:string|null};
const fmt=new Intl.NumberFormat('th-TH');
const date=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
const valid=(n:any):n is Notice=>!!n&&typeof n.id==='string'&&typeof n.vehicleName==='string'&&typeof n.workName==='string'&&Number.isSafeInteger(n.dueKm)&&Number.isSafeInteger(n.currentKm)&&typeof n.approximate==='boolean'&&Number.isFinite(Date.parse(n.observedAt));
export function MaintenanceMileageInbox({access}:{access:GarageAccess}){
 const [events,setEvents]=useState<Notice[]|null>(null),[message,setMessage]=useState(''),[busy,setBusy]=useState(false),[attempt,setAttempt]=useState(0);
 const generation=useRef(0),locked=useRef(false);
 const call=async(body:object,signal?:AbortSignal)=>{
  const r=await fetch('/api/vehicles/maintenance-mileage-push',{method:'POST',cache:'no-store',redirect:'error',signal:signal?AbortSignal.any([signal,AbortSignal.timeout(12000)]):AbortSignal.timeout(12000),headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(body)});
  if(!r.ok)throw Object.assign(Error('unavailable'),{status:r.status});
  const j=await r.json();if(j.status!=='ready')throw Error('invalid');return j;
 };
 useEffect(()=>{const g=++generation.current,c=new AbortController();locked.current=false;setBusy(false);setMessage('');setEvents(null);
  void call({action:'inbox'},c.signal).then(j=>{if(g===generation.current)setEvents(Array.isArray(j.events)?j.events.filter(valid):[]);}).catch(e=>{if(g===generation.current&&e?.status!==404)setMessage('ยังตรวจสอบแจ้งเตือนซ่อมบำรุงไม่ได้ กรุณาลองอีกครั้ง');});
  return()=>{generation.current++;c.abort();};
 },[access.accountId,access.token,attempt]);
 async function ack(id:string){if(locked.current)return;locked.current=true;setBusy(true);const g=generation.current;
  try{const j=await call({action:'ack',id});if(g===generation.current&&j.id===id&&j.acknowledgedAt)setEvents(old=>old?.map(x=>x.id===id?{...x,acknowledgedAt:j.acknowledgedAt}:x)??null);}
  catch{if(g===generation.current)setMessage('ยังบันทึกรับทราบไม่ได้ กรุณาลองอีกครั้ง');}
  finally{if(g===generation.current){setBusy(false);locked.current=false;}}
 }
 if(!events&&!message)return null;
 return <section aria-label="แจ้งเตือนครบระยะซ่อมบำรุง" className="space-y-3 rounded-xl border border-border bg-surface p-3">
  <h2 className="font-semibold">แจ้งเตือนครบระยะซ่อมบำรุง</h2>
  <p className="text-sm text-muted-foreground">เตือนเมื่อเหลือไม่เกิน 1,000 กม. ครั้งเดียวต่อรอบ พร้อมระบุเลขไมล์ ณ เวลาที่แจ้ง</p>
  <button className="underline text-action-ink text-sm" type="button" disabled={busy} onClick={()=>setAttempt(a=>a+1)}>ตรวจสอบแจ้งเตือนล่าสุด</button>
  {message&&<p role="status" className="text-sm">{message}</p>}
  {events?.length===0&&<p className="text-sm text-muted-foreground">ยังไม่มีแจ้งเตือนครบระยะ</p>}
  {events?.map(n=><article key={n.id} className="rounded-xl border border-border p-3 space-y-2 text-sm">
   <p className="font-semibold">{n.vehicleName} · {n.workName}</p>
   <p>{n.approximate?'ประมาณ ':''}{n.dueKm>n.currentKm?`เหลือ ${fmt.format(n.dueKm-n.currentKm)} กม.`:n.dueKm===n.currentKm?'ครบกำหนดแล้ว':`เกินกำหนด ${fmt.format(n.currentKm-n.dueKm)} กม.`} ณ เวลาที่แจ้ง</p>
   <p>ครบกำหนด {fmt.format(n.dueKm)} กม. · {n.approximate?'ตรวจเลขไมล์จริงก่อนดำเนินการ · ':''}{date.format(new Date(n.observedAt))}</p>
   {n.resolvedAt&&<p className="text-muted-foreground">รอบนี้ไม่อยู่ในสถานะที่ต้องแจ้งเตือนแล้ว</p>}
   {n.acknowledgedAt?<p className="text-action-ink">รับทราบแล้ว</p>:<Button type="button" disabled={busy} onClick={()=>void ack(n.id)}>รับทราบ</Button>}
  </article>)}
 </section>;
}
