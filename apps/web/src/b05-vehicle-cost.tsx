import {useEffect,useRef,useState} from 'react';
type Cash={currency:string;minorUnits:number;entryCount:number;kind?:string};
type View={status:string;cash:Cash[];currencyBreakdown:Cash[];observed:{meters:number}|null;
 estimate:{meters:number;coveredMs:number}|null;costPerKm:{currency:string;minorUnitsPerKm:number;basis:string}[]};
const labels:Record<string,string>={GENERAL:'ทั่วไป',FUEL:'น้ำมัน',CHARGING:'ชาร์จไฟ',SERVICE:'บริการและซ่อมบำรุง',COMPLIANCE:'ทะเบียนและประกัน'};
const format=(n:number)=>n.toLocaleString('th-TH',{maximumFractionDigits:2});
const local=(d:Date)=>new Date(d.valueOf()-d.getTimezoneOffset()*60000).toISOString().slice(0,19);
export function B05VehicleCost({assignmentId,token}:{assignmentId:string;token:string}){
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[report,setReport]=useState<View|null>(null),[note,setNote]=useState('');
 const [from,setFrom]=useState(()=>{const d=new Date();d.setHours(0,0,0,0);return local(d);});
 const [to,setTo]=useState(()=>local(new Date()));
 const pending=useRef<AbortController|null>(null);
 function clear(){pending.current?.abort();pending.current=null;}
 useEffect(()=>{const hide=()=>{if(document.hidden){clear();setReport(null);setBusy(false);}};document.addEventListener('visibilitychange',hide);
  return ()=>{clear();document.removeEventListener('visibilitychange',hide);};},[token,assignmentId]);
 async function run(){
  const a=new Date(from),b=new Date(to),duration=b.valueOf()-a.valueOf();
  clear();setReport(null);setNote('');
  if(!(duration>0&&duration<=86400000)||b.valueOf()>Date.now()){setNote('เลือกช่วงเวลาย้อนหลัง ไม่เกิน 24 ชั่วโมง');return;}
  const c=new AbortController();pending.current=c;setBusy(true);const timeout=setTimeout(()=>c.abort(),10000);
  try{
   const res=await fetch('/api/b05/vehicle-cost',{method:'POST',cache:'no-store',redirect:'error',signal:c.signal,
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({assignmentId,from:a.toISOString(),to:b.toISOString()})});
   if(!res.ok)throw new Error();
   const r=await res.json() as View;
   if(c.signal.aborted||pending.current!==c||document.hidden)return;
   if(r.status==='mixed_use_not_supported')setNote('ยังไม่รวมค่าใช้จ่ายของรถใช้ร่วมกับรถส่วนตัวในรายงานนี้');
   else if(r.status==='outside_period')setNote('เลือกเวลาให้อยู่ในช่วงที่บริษัทเป็นเจ้าของรถ');
   else if(r.status==='ready')setReport(r);
   else throw new Error();
  }catch{if(pending.current===c)setNote('ยังอ่านรายงานไม่ได้ กรุณาตรวจสิทธิ์หรือโหลดใหม่');}
  finally{clearTimeout(timeout);if(pending.current===c){pending.current=null;setBusy(false);}}
 }
 return <section className="rounded-lg border p-3 space-y-2">
  <button className="text-sm font-medium underline" type="button" aria-expanded={open} onClick={()=>{
   clear();setBusy(false);setReport(null);setNote('');setOpen(x=>!x);
  }}>{open?'ซ่อนรายงานต้นทุน':'ดูต้นทุนรถเทียบระยะทาง'}</button>
  {open&&<>
  <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();void run();}}>
   <label className="text-xs">เริ่ม (รวม)<input className="block rounded border" type="datetime-local" step="1" value={from} onChange={e=>{clear();setBusy(false);setFrom(e.target.value);setReport(null);}} required/></label>
   <label className="text-xs">สิ้นสุด (ไม่รวม)<input className="block rounded border" type="datetime-local" step="1" value={to} onChange={e=>{clear();setBusy(false);setTo(e.target.value);setReport(null);}} required/></label>
   <button className="rounded border px-2" disabled={busy}>ดูรายงาน</button>
  </form>
  {(busy||note)&&<p role="status" className="text-sm">{busy?'กำลังอ่านรายการค่าใช้จ่ายและระยะทาง':note}</p>}
  {report&&<div className="space-y-2 text-sm">
   {report.cash.length?<ul>{report.cash.map(x=><li key={x.currency}>ค่าใช้จ่าย {format(x.minorUnits/100)} {x.currency} ({x.entryCount} รายการ)</li>)}</ul>:<p>ไม่มีรายการค่าใช้จ่ายที่ใช้ได้ในช่วงนี้</p>}
   {report.currencyBreakdown.length>0&&<ul className="text-xs">{report.currencyBreakdown.map(x=><li key={x.currency+':'+x.kind}>{labels[x.kind??'']??'ค่าใช้จ่าย'} {format(x.minorUnits/100)} {x.currency}</li>)}</ul>}
   <p>{report.observed?'เลขไมล์ที่ตรวจยืนยัน: '+format(report.observed.meters/1000)+' กม.':'ไม่มีเลขไมล์ที่ตรวจยืนยันและครอบคลุมช่วงนี้'}</p>
   <p>{report.estimate?'ระยะประมาณจากโทรศัพท์ '+format(report.estimate.meters/1000)+' กม. (เฉพาะ '+format(report.estimate.coveredMs/60000)+' นาทีที่ข้อมูลใช้ได้)':'ข้อมูลโทรศัพท์ยังไม่พอประเมินระยะทาง'}</p>
   {report.costPerKm.length?<ul>{report.costPerKm.map(x=><li key={x.currency}>{format(x.minorUnitsPerKm/100)} {x.currency}/กม. อ้างอิง{x.basis==='verified_odometer'?'เลขไมล์ที่ตรวจยืนยัน':'ระยะประมาณจากโทรศัพท์'}</li>)}</ul>:
    <p className="text-xs">ยังไม่แสดงต้นทุนต่อกิโลเมตร เพราะไม่มีค่าใช้จ่ายหรือไม่มีระยะที่ครอบคลุมช่วงเดียวกัน</p>}
  </div>}
  </>}
 </section>;
}
