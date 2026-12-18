import {useRef,useState} from 'react';
import {Button} from './components/ui/button';

/** The window defines permission only. The Android driver still has to explicitly start. */
export function B09OwnerWorkWindow({assignmentId,token,disabled}:{assignmentId:string;token:string;disabled:boolean}){
 const [from,setFrom]=useState(''),[to,setTo]=useState(''),[busy,setBusy]=useState(false),[note,setNote]=useState('');
 const retry=useRef<{key:string;windowId:string;startsAt:string;endsAt:string}|null>(null);
 const thai=(s:string)=>new Date(s+':00+07:00');
 async function save(e:React.FormEvent){
  e.preventDefault();if(busy||disabled||!to)return;
  const key=from+'|'+to;
  if(retry.current?.key!==key){
   const start=from?thai(from):new Date(),end=thai(to);
   if(!Number.isFinite(start.getTime())||!Number.isFinite(end.getTime())||end.getTime()<=start.getTime()||
    end.getTime()-start.getTime()>43200000){setNote('เลือกช่วงเวลาที่ถูกต้อง ไม่เกิน 12 ชั่วโมง');return;}
   retry.current={key,windowId:crypto.randomUUID(),startsAt:start.toISOString(),endsAt:end.toISOString()};
  }
  const {windowId,startsAt,endsAt}=retry.current;
  setBusy(true);setNote('');
  try{
   const r=await fetch('/api/b09/account-phone/schedule',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({assignmentId,windowId,startsAt,endsAt}),cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
   const x=await r.json();
   if(x.reason==='policy_missing'){setNote('กิจการยังไม่มีนโยบาย GPS ที่ครอบคลุมช่วงเวลานี้');return;}
   if(r.status===409){setNote('ช่วงเวลานี้ซ้อนกับช่วงที่อนุญาตไว้');return;}
   if(r.status===400){setNote('ช่วงเวลานี้ไม่อยู่ในสิทธิ์การใช้รถ กรุณาเลือกใหม่');return;}
   if(!r.ok||x.status!=='ready'||x.windowId!==windowId)throw Error();
   setNote('อนุญาตช่วงงานแล้ว GPS จะเริ่มเมื่อคนขับกดเริ่มงานเท่านั้น');
  }catch{setNote('ยังยืนยันช่วงงานไม่ได้ ลองกดบันทึกอีกครั้ง');}finally{setBusy(false);}
 }
 return <details><summary>กำหนดช่วงเวลาทำงานสำหรับ GPS</summary>
  <form className="space-y-2 py-2" onSubmit={save}>
   <p className="text-sm">อนุญาตเฉพาะช่วงเวลานี้ (เวลาไทย) ไม่ได้สั่งเริ่มติดตามโทรศัพท์</p>
   <label className="block text-sm">เริ่มช่วงงาน (เว้นว่างถ้าเริ่มตอนนี้)<input type="datetime-local" className="block" disabled={busy||disabled} value={from} onChange={e=>setFrom(e.target.value)}/></label>
   <label className="block text-sm">สิ้นสุดช่วงงาน<input type="datetime-local" className="block" required disabled={busy||disabled} value={to} onChange={e=>setTo(e.target.value)}/></label>
   <Button type="submit" disabled={busy||disabled||!to}>อนุญาตช่วงงาน</Button>
   {note&&<p role="status">{note}</p>}
  </form>
 </details>;
}
