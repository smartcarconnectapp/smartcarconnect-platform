import {useEffect,useRef,useState} from 'react';
type Item={vehicleId:string;label:string|null;assignmentState:'none'|'one'|'ambiguous';operational:string;reviewCount:number;pendingRoute:boolean;validForMs:number};
const labels:Record<string,string>={attention:'มีเรื่องที่ควรตรวจสอบ',unknown:'ข้อมูลยังไม่พอสรุป',
 recent_operational_evidence:'มีข้อมูลล่าสุดตามเงื่อนไขที่ตรวจได้',intentionally_inactive:'ผู้ขับกดหยุดติดตามแล้ว'};
export function B07FleetOverview({token,organizationId,onSelectVehicle}:{token:string;organizationId:string;onSelectVehicle:(vehicleId:string)=>boolean}){
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[items,setItems]=useState<Item[]|null>(null),[note,setNote]=useState('');
 const [after,setAfter]=useState<string|null>(null),[next,setNext]=useState<string|null>(null);
 const req=useRef<AbortController|null>(null),expiry=useRef<ReturnType<typeof setTimeout>|null>(null);
 function clear(){
  req.current?.abort();req.current=null;
  if(expiry.current){clearTimeout(expiry.current);expiry.current=null;}
 }
 useEffect(()=>{
  const hide=()=>{if(document.hidden){clear();setItems(null);setBusy(false);}};
  document.addEventListener('visibilitychange',hide);
  return ()=>{clear();document.removeEventListener('visibilitychange',hide);};
 },[token,organizationId]);
 async function load(cursor:string|null){
  clear();setItems(null);setBusy(true);setNote('');
  const c=new AbortController(),start=performance.now();req.current=c;
  const timeout=setTimeout(()=>c.abort(),8000);
  try{
   const r=await fetch('/api/b07/owner-fleet-answer',{method:'POST',cache:'no-store',redirect:'error',signal:c.signal,
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({organizationId,after:cursor})});
   if(!r.ok)throw new Error();
   const res=await r.json() as {status:string;items:Item[];next:string|null};
   if(req.current!==c||document.hidden)return;
   if(res.status!=='ready'||!Array.isArray(res.items))throw new Error();
   const ms=Math.min(30000,...res.items.map(x=>x.validForMs))-(performance.now()-start);
   if(!(ms>0)){setNote('ข้อมูลหมดอายุ กรุณาโหลดใหม่');return;}
   setItems(res.items);setAfter(cursor);setNext(res.next);
   expiry.current=setTimeout(()=>{setItems(null);setNext(null);setNote('กรุณาโหลดใหม่เพื่อดูสถานะล่าสุด');},ms);
  }catch{if(req.current===c){setNext(null);setNote('ยังเปิดภาพรวมไม่ได้ กรุณาลองใหม่');}}
  finally{clearTimeout(timeout);if(req.current===c){req.current=null;setBusy(false);}}
 }
 return <section className="rounded-lg border p-3 space-y-2">
  <button type="button" className="text-sm font-medium underline" aria-expanded={open} onClick={()=>{
   if(open){clear();setOpen(false);setBusy(false);setItems(null);setNote('');}
   else{setOpen(true);void load(null);}
  }}>{open?'ซ่อนภาพรวมรถบริษัท':'ดูภาพรวมรถบริษัท'}</button>
  {open&&<>
   <p className="text-xs">เฉพาะรถที่บริษัทเป็นเจ้าของ จัดลำดับเรื่องที่ควรตรวจสอบในหน้าที่เปิดอยู่</p>
   {(busy||note)&&<p className="text-sm" role="status">{busy?'กำลังโหลดภาพรวม':note}</p>}
   {items&&<ul className="divide-y text-sm">{items.length?items.map(v=><li key={v.vehicleId} className="py-2">
    <button type="button" className="underline font-medium" onClick={()=>{
     if(!onSelectVehicle(v.vehicleId))setNote('รถคันนี้ยังไม่อยู่ในรายการรถที่เปิดไว้ กรุณาเปิดหน้ารายการรถแล้วเลือกรถคันนี้');
    }}>{v.label||'รถบริษัท '+v.vehicleId.slice(-6)}</button>
    <p>{v.assignmentState==='ambiguous'?'มีมากกว่าหนึ่งการมอบหมาย ยังสรุปไม่ได้':
      v.assignmentState==='none'?'ยังไม่มีการมอบหมายที่ใช้งาน':labels[v.operational]??labels.unknown}
     {v.reviewCount>0?' · '+v.reviewCount+' เรื่อง':''}</p>
   </li>):<li>ไม่มีรถในหน้านี้</li>}</ul>}
   <div className="flex gap-3 text-xs">
    <button type="button" className="underline" disabled={busy} onClick={()=>void load(after)}>โหลดล่าสุด</button>
    {after&&<button type="button" className="underline" disabled={busy} onClick={()=>void load(null)}>หน้าแรก</button>}
    {next&&<button type="button" className="underline" disabled={busy} onClick={()=>void load(next)}>รถถัดไป</button>}
   </div>
  </>}
 </section>;
}
