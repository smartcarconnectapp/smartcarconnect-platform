
import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
const field='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm';
const kinds=[['odometer','เลขไมล์'],['fuel','เติมน้ำมัน'],['charging','ชาร์จไฟ'],['expense','ค่าใช้จ่าย'],['service','ซ่อมบำรุง']] as const;
type Kind=typeof kinds[number][0];
const categories=[['TOLL','ค่าทางด่วน'],['PARKING','ค่าจอดรถ'],['CAR_WASH','ล้างรถ'],['MAINTENANCE','บำรุงรักษา'],['REPAIR_PARTS','อะไหล่'],['LABOR','ค่าแรง'],['ACCESSORIES','อุปกรณ์'],['OTHER','อื่น ๆ']] as const;
type Pending={path:string;details:Record<string,unknown>};
function bangkokMonth(at:Date){const p=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit'}).formatToParts(at);return p.find(x=>x.type==='year')?.value+'-'+p.find(x=>x.type==='month')?.value;}
export function FleetDriverRecord({access,vehicleId,periodId,onClose,role='DRIVER',captureWork,onSaved}:{access:GarageAccess;vehicleId:string;periodId:string;onClose?:()=>void;role?:string;captureWork?:'odometer'|'energy'|'expense'|'service';onSaved?:(kind:'odometer'|'expense'|'service',id:string)=>void}){
 const [kind,setKind]=useState<Kind>(captureWork==='energy'?'fuel':captureWork??'odometer'),[km,setKm]=useState(''),[amount,setAmount]=useState(''),[quantity,setQuantity]=useState(''),[fuel,setFuel]=useState(''),[category,setCategory]=useState('TOLL'),[note,setNote]=useState(''),[work,setWork]=useState(''),[when,setWhen]=useState('');
 const [busy,setBusy]=useState(false),[uncertain,setUncertain]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const pending=useRef<Pending|null>(null),lock=useRef(false),alive=useRef(true),abort=useRef<AbortController|null>(null);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;abort.current?.abort();};},[]);
 useNavigationGuard(busy||uncertain||!!(km||amount||quantity||note||work||when));
 async function save(e:React.FormEvent){e.preventDefault();if(lock.current)return;
  if(!navigator.onLine){setError('กรุณาเชื่อมต่ออินเทอร์เน็ตก่อนบันทึก');return;}
  if(!pending.current){
   const at=when?new Date(when+':00+07:00'):new Date();
   if(!Number.isFinite(at.getTime())||at.getTime()>Date.now()+60000){setError('ตรวจสอบวันเวลาที่บันทึก');return;}
   const requestId=crypto.randomUUID(),details:Record<string,unknown>={action:kind==='expense'?'record':kind,requestId,occurredAt:at.toISOString()};
   if(kind==='service'){
    if(!work.trim()){setError('ระบุงานซ่อมบำรุง');return;}
    delete details.occurredAt;
    Object.assign(details,{action:'record',performedAt:at.toISOString(),workType:work.trim(),summary:note.trim()||null,odometerKm:km.trim()||null,payments:amount.trim()?[{id:requestId,mode:'new',amount:amount.trim(),category:'MAINTENANCE',paidAt:at.toISOString()}]:[]});
   }else if(kind==='expense')Object.assign(details,{scope:'vehicle',period:bangkokMonth(at),amount:amount.trim(),category,note:note.trim()||null});
   else{
    if(km.trim())details.odometerKm=km.trim();
    if(kind==='odometer'&&!km.trim()){setError('ระบุเลขไมล์');return;}
    if(kind==='fuel'||kind==='charging'){
     Object.assign(details,{amount:amount.trim(),quantity:quantity.trim()||null,note:note.trim()||null});
     if(kind==='fuel')details.fuelType=fuel||null;
    }
   }
   pending.current={path:kind==='service'?'/api/services/record':kind==='expense'?'/api/expenses/record':'/api/usage/record',details};
  }
  const p=pending.current;lock.current=true;setBusy(true);setError('');setNotice('');
  const ctrl=new AbortController();abort.current=ctrl;
  try{
   const r=await fetch(p.path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:p.details}),cache:'no-store',signal:ctrl.signal});
   if(!r.ok){
    if([400,401,403].includes(r.status)){pending.current=null;setUncertain(false);throw Error(r.status===403?'สิทธิ์รถหรือการมอบหมายสิ้นสุดแล้ว กรุณาตรวจสอบล่าสุด':r.status===401?'กรุณาตรวจสอบการเข้าสู่ระบบ':'ข้อมูลไม่ถูกต้องหรืออยู่นอกช่วงการมอบหมาย');}
    throw Error('ยังไม่สามารถยืนยันผลบันทึกได้ ใช้ปุ่มตรวจสอบและส่งรายการเดิม');
   }
   const j=await r.json();if(j.status!=='ready'||j.vehicleId!==vehicleId||j.periodId!==periodId)throw Error('ยังไม่สามารถยืนยันผลบันทึกได้ ใช้ปุ่มตรวจสอบและส่งรายการเดิม');
   if(!alive.current)return;const savedKind=kind==='odometer'?'odometer':kind==='service'?'service':'expense';const savedId=String(p.details.requestId);pending.current=null;setUncertain(false);setKm('');setAmount('');setQuantity('');setNote('');setWork('');setWhen('');setNotice('บันทึกข้อมูลรถบริษัทสำเร็จ');onSaved?.(savedKind,savedId);
  }catch(e){if(alive.current){setUncertain(!!pending.current);setError(e instanceof Error?e.message:'ยังไม่สามารถยืนยันผลบันทึกได้');}}
  finally{lock.current=false;if(alive.current)setBusy(false);}
 }
 const frozen=busy||uncertain,manager=role==='FLEET_MANAGER';
 return <section aria-label="บันทึกข้อมูลรถบริษัท" className="space-y-3 rounded-xl border border-border bg-surface p-3">
  <h4 className="font-semibold">บันทึกข้อมูลรถบริษัท</h4><p className="text-xs text-muted-foreground">{role==='DRIVER'?'บันทึกเฉพาะรถที่ได้รับมอบหมาย เลือกวันย้อนหลังได้ภายในช่วงที่ได้รับมอบหมาย':'บันทึกข้อมูลรถของบริษัทตามสิทธิ์ที่ได้รับ'} ไม่ต้องบันทึกค่าใช้จ่ายน้ำมันหรือซ่อมซ้ำ</p>
  <form className="space-y-3" onSubmit={save}>
   <label className="block text-sm">ประเภทข้อมูล<select className={field} value={kind} disabled={frozen} onChange={e=>{setKind(e.target.value as Kind);setKm('');setAmount('');setQuantity('');setNote('');setWork('');setWhen('');setError('');setNotice('');}}>{kinds.filter(([k])=>(!manager||k==='odometer'||k==='service')&&(!captureWork||(captureWork==='energy'?k==='fuel'||k==='charging':k===captureWork))).map(([k,n])=><option key={k} value={k}>{n}</option>)}</select></label>
   <label className="block text-sm">วันเวลา (ไม่บังคับ · เวลาไทย)<input className={field} type="datetime-local" value={when} disabled={frozen} onChange={e=>setWhen(e.target.value)}/></label>
   {kind==='service'&&<label className="block text-sm">งานซ่อมบำรุง<input className={field} value={work} maxLength={240} required disabled={frozen} onChange={e=>setWork(e.target.value)}/></label>}
   {kind!=='expense'&&<label className="block text-sm">เลขไมล์{kind!=='odometer'?' (ไม่บังคับ)':''}<input className={field} inputMode="numeric" pattern="[0-9]{1,9}" required={kind==='odometer'} value={km} disabled={frozen} onChange={e=>setKm(e.target.value)}/></label>}
   {!manager&&kind!=='odometer'&&<label className="block text-sm">จำนวนเงิน (บาท){kind==='service'?' (จ่ายใหม่เท่านั้น · ไม่บังคับ)':''}<input className={field} inputMode="decimal" pattern="[0-9]{1,10}([.][0-9]{1,2})?" required={kind!=='service'} value={amount} disabled={frozen} onChange={e=>setAmount(e.target.value)}/></label>}
   {!manager&&kind==='service'&&<p className="text-xs text-muted-foreground">หากบันทึกค่าใช้จ่ายนี้ไว้แล้ว ไม่ต้องกรอกยอดซ้ำ</p>}
   {(kind==='fuel'||kind==='charging')&&<label className="block text-sm">{kind==='fuel'?'ลิตร':'kWh'} (ไม่บังคับ)<input className={field} inputMode="decimal" pattern="[0-9]{1,8}([.][0-9]{1,4})?" value={quantity} disabled={frozen} onChange={e=>setQuantity(e.target.value)}/></label>}
   {kind==='fuel'&&<label className="block text-sm">ชนิดน้ำมัน (ไม่บังคับ)<select className={field} value={fuel} disabled={frozen} onChange={e=>setFuel(e.target.value)}><option value="">ไม่ระบุ</option><option value="DIESEL">ดีเซล</option><option value="GASOLINE">เบนซิน</option><option value="GASOHOL">แก๊สโซฮอล์</option><option value="LPG">LPG</option></select></label>}
   {kind==='expense'&&<label className="block text-sm">หมวดค่าใช้จ่าย<select className={field} value={category} disabled={frozen} onChange={e=>setCategory(e.target.value)}>{categories.map(([k,n])=><option key={k} value={k}>{n}</option>)}</select></label>}
   {kind!=='odometer'&&<label className="block text-sm">หมายเหตุ (ไม่บังคับ)<input className={field} maxLength={240} value={note} disabled={frozen} onChange={e=>setNote(e.target.value)}/></label>}
   {error&&<p role="alert" className="text-sm">{error}</p>}{notice&&<p role="status" className="text-sm">{notice}</p>}
   <Button className="w-full" type="submit" disabled={busy}>{uncertain?'ตรวจสอบและส่งรายการเดิม':'บันทึกข้อมูล'}</Button>
   {onClose&&<Button type="button" disabled={frozen} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(!(km||amount||quantity||note||work||when)||window.confirm('ออกจากแบบฟอร์มโดยไม่บันทึกข้อมูล?'))onClose();}}>กลับรายการรถบริษัท</Button>}
  </form>
 </section>;
}
