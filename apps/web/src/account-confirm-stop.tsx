import {useEffect,useRef,useState} from 'react';
import {useNavigationGuard} from './navigation';

type Summary={challenge:string;vehicles:string[];drafts:string[]};
const labels=(x:unknown):x is string[]=>Array.isArray(x)&&x.length<=1000&&x.every(v=>typeof v==='string'&&v.length>0&&v.length<=180);
const count=(n:unknown):n is number=>typeof n==='number'&&Number.isInteger(n)&&n>=0&&n<=1000;

export function ConfirmRecordingStop({token,requestId,onStopped}:{token:string;requestId:string;onStopped:()=>void}){
 const [view,setView]=useState<Summary|null>(null);
 const [busy,setBusy]=useState(false),[message,setMessage]=useState(''),[done,setDone]=useState(false);
 const [agreed,setAgreed]=useState(false);
 const pending=useRef<AbortController|null>(null);
 useNavigationGuard(busy);
 function reset(){setView(null);setAgreed(false);}
 useEffect(()=>()=>{pending.current?.abort();pending.current=null;},[]);
 useEffect(()=>{
  if(!view)return;
  const timer=setTimeout(()=>{reset();setMessage('หมดเวลายืนยัน กรุณาตรวจรายการใหม่');},5*60*1000);
  return ()=>clearTimeout(timer);
 },[view]);
 async function send(confirm:boolean){
  if(pending.current||done||confirm&&(!agreed||!view))return;
  const c=new AbortController();pending.current=c;setBusy(true);setMessage('');
  try{
   const res=await fetch('/api/identity/requests/stop-recording',{
    method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    signal:AbortSignal.any([c.signal,AbortSignal.timeout(12000)]),
    body:JSON.stringify(confirm?{action:'confirm',requestId,confirmed:true,challenge:view!.challenge}:{action:'preview',requestId})
   });
   const r=await res.json();
   if(c.signal.aborted)return;
   reset();
   if(res.status===409){
    setMessage(r.status==='review_required'?'ยังยืนยันไม่ได้ กรุณาตรวจรถที่รอโอน รถองค์กร หรือรายการที่ค้างอยู่':'ข้อมูลเปลี่ยนหรือคำยืนยันหมดอายุ กรุณาตรวจรายการใหม่');
    return;
   }
   if(!res.ok||r.requestId!==requestId||r.completed!==false)throw Error();
   if(r.status==='stopped'&&count(r.vehicles)&&count(r.drafts)&&r.vehicles+r.drafts>0){
    setMessage('ยกเลิกการบันทึกแล้ว '+r.vehicles+' คัน · ยกเลิกรายการรอยืนยัน '+r.drafts+' รายการ ประวัติเดิมยังอยู่ บัญชียังไม่ถูกลบ');
    setDone(true);onStopped();return;
   }
   if(confirm||r.status!=='preview'||typeof r.challenge!=='string'||!/^[a-f0-9-]{36}$/.test(r.challenge)||
      !labels(r.vehicles)||!labels(r.drafts)||r.vehicles.length+r.drafts.length===0)throw Error();
   setView({challenge:r.challenge,vehicles:r.vehicles,drafts:r.drafts});
  }catch{
   if(!c.signal.aborted){reset();setMessage('ยังยืนยันผลไม่ได้ กรุณาตรวจสถานะใหม่ก่อนทำต่อ');}
  }finally{if(pending.current===c){pending.current=null;setBusy(false);}}
 }
 return <section aria-label="ยืนยันหยุดบันทึก" className="space-y-2 rounded-xl border border-border p-3">
  {message&&<p role="status">{message}</p>}
  {!done&&!view&&<button type="button" className="min-h-11 underline" disabled={busy} onClick={()=>void send(false)}>ตรวจรายการก่อนยืนยัน</button>}
  {view&&<>
   <h4 className="font-semibold">ตรวจรถที่จะหยุดบันทึก {view.vehicles.length} คัน</h4>
   <ul>{view.vehicles.map((v,i)=><li className="break-words" key={i}>{i+1}. {v}</li>)}</ul>
   {view.drafts.length>0&&<><p>รายการที่คุณสร้างและยังไม่มีเจ้าของยืนยัน {view.drafts.length} รายการ</p>
    <ul>{view.drafts.map((d,i)=><li className="break-words" key={i}>{i+1}. {d}</li>)}</ul></>}
   <p>เมื่อยืนยัน รถในรายการจะหยุดบันทึกทันที เก็บประวัติเดิมไว้ ยุติการแชร์และปิดลิงก์เชิญ การยกเลิกคำขอลบบัญชีภายหลังจะไม่คืนสิทธิ์แชร์ให้อัตโนมัติ</p>
   <p>ขั้นนี้ยังไม่ลบบัญชี และไม่กระทบรถที่โอนสำเร็จแล้ว</p>
   <label className="flex min-h-11 items-center gap-2"><input type="checkbox" disabled={busy} checked={agreed} onChange={e=>setAgreed(e.target.checked)}/>ฉันตรวจรายการและยืนยันสิทธิ์แล้ว</label>
   <button type="button" className="block min-h-11 underline" disabled={busy} onClick={reset}>กลับไปตรวจรายการ</button>
   <button type="button" className="min-h-11 w-full rounded-lg bg-red-700 px-2 text-white disabled:opacity-50" disabled={busy||!agreed} onClick={()=>void send(true)}>ยืนยันยกเลิกการบันทึก</button>
  </>}
 </section>;
}
