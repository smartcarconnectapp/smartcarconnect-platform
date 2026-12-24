
import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import {PendingCapturePanel} from './pending-capture';
import {maintenanceKinds,requiresInterval,validMileage,validInterval,dueAt,plannedIntervals} from './maintenance-interval';
const field='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm';
const kinds=[['odometer','เลขไมล์'],['fuel','เติมน้ำมัน'],['charging','ชาร์จไฟ'],['expense','ค่าใช้จ่าย'],['service','ซ่อมบำรุง']] as const;
type Kind=typeof kinds[number][0];
const categories=[['TOLL','ค่าทางด่วน'],['PARKING','ค่าจอดรถ'],['CAR_WASH','ล้างรถ'],['MAINTENANCE','บำรุงรักษา'],['REPAIR_PARTS','อะไหล่'],['LABOR','ค่าแรง'],['ACCESSORIES','อุปกรณ์'],['OTHER','อื่น ๆ']] as const;
type Pending={kind:Kind;path:string;details:Record<string,unknown>};
type Payment={id:string;amount:string;category:string;paidAt:string};
const recordPath=(k:Kind)=>k==='service'?'/api/services/record':k==='expense'?'/api/expenses/record':'/api/usage/record';
function readPending(raw:string):Pending{
 const p=JSON.parse(raw) as Pending;
 if(!p||!kinds.some(([k])=>k===p.kind)||p.path!==recordPath(p.kind)||!p.details||typeof p.details!=='object'||Array.isArray(p.details)||typeof p.details.requestId!=='string'||!/^[0-9a-f-]{36}$/i.test(p.details.requestId)||p.details.action!==(p.kind==='expense'||p.kind==='service'?'record':p.kind)||raw.length>8192)throw Error('รายการค้างในเครื่องไม่ถูกต้อง');
 return p;
}
function bangkokMonth(at:Date){const p=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit'}).formatToParts(at);return p.find(x=>x.type==='year')?.value+'-'+p.find(x=>x.type==='month')?.value;}
export function FleetDriverRecord({access,vehicleId,periodId,onClose,role='DRIVER',fleetUseId,captureWork,onSaved}:{access:GarageAccess;vehicleId:string;periodId:string;onClose?:()=>void;role?:string;fleetUseId?:string;captureWork?:'odometer'|'energy'|'expense'|'service';onSaved?:(kind:'odometer'|'expense'|'service',id:string)=>void}){
 const [kind,setKind]=useState<Kind>(captureWork==='energy'?'fuel':captureWork??(role==='FLEET_MANAGER'?'odometer':'fuel')),[km,setKm]=useState(''),[amount,setAmount]=useState(''),[quantity,setQuantity]=useState(''),[fuel,setFuel]=useState(''),[category,setCategory]=useState('TOLL'),[note,setNote]=useState(''),[work,setWork]=useState(''),[when,setWhen]=useState('');
 const [serviceTask,setServiceTask]=useState(""),[serviceInterval,setServiceInterval]=useState("");
 const [planDefaults,setPlanDefaults]=useState<{scope:string;values:Record<string,string>}|null>(null);
 const planScope=JSON.stringify([access.accountId,access.token,vehicleId,periodId,fleetUseId]);
 const defaults=planDefaults?.scope===planScope?planDefaults.values:{};
 useEffect(()=>{
  if(kind!=='service')return;
  const c=new AbortController();
  void fetch('/api/maintenance/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list',...(fleetUseId?{fleetUseId}:{})}}),cache:'no-store',signal:c.signal})
   .then(async r=>r.ok?await r.json():null).then(v=>{if(!c.signal.aborted&&v?.status==='ready'&&v.vehicleId===vehicleId&&v.periodId===periodId)setPlanDefaults({scope:planScope,values:plannedIntervals(v.items)});}).catch(()=>{});
  return()=>c.abort();
 },[kind,planScope]);
 const [captureReview,setCaptureReview]=useState(false),[captureBlocked,setCaptureBlocked]=useState(false);
 const [busy,setBusy]=useState(false),[uncertain,setUncertain]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const [recoveryReady,setRecoveryReady]=useState(false),[storageBlocked,setStorageBlocked]=useState(false);
 const [paymentMode,setPaymentMode]=useState<'new'|'existing'>('new'),[eligible,setEligible]=useState<Payment[]>([]),[existing,setExisting]=useState(''),[paymentsBusy,setPaymentsBusy]=useState(false),[paymentError,setPaymentError]=useState('');
 const recoveryKey='scc-fleet-pending-v1:'+JSON.stringify(fleetUseId?[access.accountId,vehicleId,periodId,role,fleetUseId]:[access.accountId,vehicleId,periodId,role]);
 const pending=useRef<Pending|null>(null),lock=useRef(false),alive=useRef(true),abort=useRef<AbortController|null>(null);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;abort.current?.abort();};},[]);
 useEffect(()=>{
  setRecoveryReady(false);setStorageBlocked(false);pending.current=null;
  try{const raw=localStorage.getItem(recoveryKey);if(raw){const p=readPending(raw);if(p.details.fleetUseId!==fleetUseId)throw Error('บริบทบริษัทไม่ตรงกับรายการค้าง');pending.current=p;setKind(p.kind);setUncertain(true);setNotice('พบรายการที่ยังไม่ยืนยันผล กรุณาตรวจสอบและส่งรายการเดิม ไม่ต้องกรอกซ้ำ');}else setUncertain(false);}
  catch{setStorageBlocked(true);setError('ไม่สามารถอ่านรายการค้างในเครื่องได้ กรุณาตรวจสอบพื้นที่จัดเก็บก่อนบันทึก');}
  setRecoveryReady(true);
 },[recoveryKey]);
 function clearPending(p:Pending){const raw=localStorage.getItem(recoveryKey);if(raw!==JSON.stringify(p))throw Error('รายการค้างเปลี่ยนแปลง กรุณาเปิดหน้านี้ใหม่');localStorage.removeItem(recoveryKey);pending.current=null;setUncertain(false);}
 async function loadPayments(){
  if(paymentsBusy||busy||uncertain)return;
  setPaymentsBusy(true);setPaymentError('');setEligible([]);setExisting('');
  try{const r=await fetch('/api/services/eligible-payments',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'eligiblePayments',...(fleetUseId?{fleetUseId}:{})}}),cache:'no-store'});const j=await r.json();if(!r.ok||j.status!=='ready'||j.vehicleId!==vehicleId||j.periodId!==periodId||!Array.isArray(j.eligible))throw Error('ไม่สามารถตรวจสอบค่าใช้จ่ายเดิม');if(alive.current)setEligible(j.eligible);}
  catch{if(alive.current)setPaymentError('ไม่สามารถตรวจสอบค่าใช้จ่ายเดิม กรุณาลองอีกครั้ง');}finally{if(alive.current)setPaymentsBusy(false);}
 }
 useNavigationGuard(busy||uncertain||!!(km||amount||quantity||note||work||when||serviceTask||serviceInterval));
 async function save(e:React.FormEvent){e.preventDefault();if(lock.current||!recoveryReady||storageBlocked)return;
  if(!navigator.onLine){setError('กรุณาเชื่อมต่ออินเทอร์เน็ตก่อนบันทึก');return;}
  if(!pending.current){
   try{const raw=localStorage.getItem(recoveryKey);if(raw){const p=readPending(raw);if(p.details.fleetUseId!==fleetUseId)throw Error('บริบทบริษัทไม่ตรงกับรายการค้าง');pending.current=p;setKind(p.kind);setUncertain(true);setNotice('พบรายการเดิมในเครื่อง กรุณาตรวจสอบและส่งรายการเดิม');return;}}catch{setStorageBlocked(true);setError('ไม่สามารถตรวจสอบรายการค้างในเครื่อง');return;}
   const at=when?new Date(when+':00+07:00'):new Date();
   if(!Number.isFinite(at.getTime())||at.getTime()>Date.now()+60000){setError('ตรวจสอบวันเวลาที่บันทึก');return;}
   const requestId=crypto.randomUUID(),details:Record<string,unknown>={action:kind==='expense'?'record':kind,requestId,occurredAt:at.toISOString()};
   if(kind==='service'){
    if(!work.trim()){setError('ระบุงานซ่อมบำรุง');return;}
    if(serviceTask&&(requiresInterval(serviceTask)||serviceInterval.trim())&&(!validMileage(km.trim())||!validInterval(serviceInterval.trim()))){setError('กรอกเลขไมล์จริงและระยะถึงรอบถัดไป');return;}
    if(serviceTask){details.tasks=[serviceTask];if(serviceInterval.trim())details.nextIntervalsKm={[serviceTask]:serviceInterval.trim()};}
    delete details.occurredAt;
    if(role==='DRIVER'&&paymentMode==='existing'&&!eligible.some(x=>x.id===existing)){setError('เลือกรายการค่าใช้จ่ายเดิมที่ตรงกับงานซ่อม');return;}
    Object.assign(details,{action:'record',performedAt:at.toISOString(),workType:work.trim(),summary:note.trim()||null,odometerKm:km.trim()||null,payments:role==='DRIVER'&&paymentMode==='existing'?[{id:existing,mode:'existing'}]:amount.trim()?[{id:requestId,mode:'new',amount:amount.trim(),category:'MAINTENANCE',paidAt:at.toISOString()}]:[]});
   }else if(kind==='expense')Object.assign(details,{scope:'vehicle',period:bangkokMonth(at),amount:amount.trim(),category,note:note.trim()||null,...(km.trim()?{odometerKm:km.trim()}:{})});
   else{
    if(km.trim())details.odometerKm=km.trim();
    if(kind==='odometer'&&!km.trim()){setError('ระบุเลขไมล์');return;}
    if(kind==='fuel'||kind==='charging'){
     Object.assign(details,{amount:amount.trim(),quantity:quantity.trim()||null,note:note.trim()||null});
     if(kind==='fuel')details.fuelType=fuel||null;
    }
   }
   if(fleetUseId)details.fleetUseId=fleetUseId;
   const p:Pending={kind,path:recordPath(kind),details};
   try{if(localStorage.getItem(recoveryKey)!==null)throw Error('พบรายการค้างอีกหน้าต่าง');localStorage.setItem(recoveryKey,JSON.stringify(p));if(localStorage.getItem(recoveryKey)!==JSON.stringify(p))throw Error('จัดเก็บไม่สำเร็จ');pending.current=p;}
   catch{setError('ไม่สามารถเก็บรายการเพื่อกู้คืนได้ ยังไม่ได้ส่งข้อมูล กรุณาเปิดหน้านี้ใหม่');setStorageBlocked(true);return;}
  }
  const p=pending.current;
  try{if(localStorage.getItem(recoveryKey)!==JSON.stringify(p))throw Error('รายการค้างเปลี่ยนแปลง');}catch{setStorageBlocked(true);setError('รายการค้างในเครื่องเปลี่ยนแปลง กรุณาเปิดหน้านี้ใหม่');return;}
  lock.current=true;setBusy(true);setError('');setNotice('');
  const ctrl=new AbortController();abort.current=ctrl;
  try{
   const r=await fetch(p.path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:p.details}),cache:'no-store',signal:ctrl.signal});
   if(!r.ok){
    if([400,401,403].includes(r.status)){throw Error(r.status===403?'สิทธิ์รถหรือการมอบหมายสิ้นสุดแล้ว กรุณาให้ผู้ดูแลตรวจสอบรายการเดิม':r.status===401?'กรุณาเข้าสู่ระบบเดิมเพื่อตรวจสอบรายการ':'รายการไม่ผ่านการตรวจสอบ กรุณาตรวจสอบกับผู้ดูแลก่อนยกเลิกรายการค้าง');}
    throw Error('ยังไม่สามารถยืนยันผลบันทึกได้ ใช้ปุ่มตรวจสอบและส่งรายการเดิม');
   }
   const j=await r.json();if(j.status!=='ready'||j.vehicleId!==vehicleId||j.periodId!==periodId)throw Error('ยังไม่สามารถยืนยันผลบันทึกได้ ใช้ปุ่มตรวจสอบและส่งรายการเดิม');
   if(!alive.current)return;const savedKind=p.kind==='odometer'?'odometer':p.kind==='service'?'service':'expense';const savedId=String(p.details.requestId);clearPending(p);setEligible([]);setExisting('');setPaymentMode('new');setKm('');setAmount('');setQuantity('');setNote('');setWork('');setServiceTask('');setServiceInterval('');setWhen('');setNotice('บันทึกข้อมูลรถบริษัทสำเร็จ');onSaved?.(savedKind,savedId);
  }catch(e){if(alive.current){setUncertain(!!pending.current);setError(e instanceof Error?e.message:'ยังไม่สามารถยืนยันผลบันทึกได้');}}
  finally{lock.current=false;if(alive.current)setBusy(false);}
 }
 const frozen=busy||uncertain||!recoveryReady||storageBlocked||captureBlocked,manager=role==='FLEET_MANAGER';
 return <section aria-label="บันทึกข้อมูลรถบริษัท" className="space-y-3 rounded-xl border border-border bg-surface p-3">
  <h4 className="font-semibold">บันทึกข้อมูลรถบริษัท</h4><p className="text-xs text-muted-foreground">{role==='DRIVER'?'บันทึกเฉพาะรถที่ได้รับมอบหมาย เลือกวันย้อนหลังได้ภายในช่วงที่ได้รับมอบหมาย':'บันทึกข้อมูลรถของบริษัทตามสิทธิ์ที่ได้รับ'} ไม่ต้องบันทึกค่าใช้จ่ายน้ำมันหรือซ่อมซ้ำ</p>
  {!captureReview&&<label className="block text-sm">ประเภทข้อมูล<select className={field} value={kind} disabled={frozen} onChange={e=>{setKind(e.target.value as Kind);setKm('');setAmount('');setQuantity('');setNote('');setWork('');setServiceTask('');setServiceInterval('');setWhen('');setPaymentMode('new');setEligible([]);setExisting('');setError('');setNotice('');}}>{[...kinds.slice(1),kinds[0]].filter(([k])=>(!manager||k==='odometer'||k==='service')&&(!captureWork||(captureWork==='energy'?k==='fuel'||k==='charging':k===captureWork))).map(([k,n])=><option key={k} value={k}>{n}</option>)}</select></label>}
  {role==='DRIVER'&&!captureWork&&<PendingCapturePanel access={access} vehicleId={vehicleId} fleetUseId={fleetUseId} fleetMode="driver" activity={kind==='fuel'||kind==='charging'?'energy':kind} onReviewChange={setCaptureReview} onBlockChange={setCaptureBlocked} renderEntry={(w,saved)=>w==='tax'||w==='insurance'?null:<FleetDriverRecord access={access} vehicleId={vehicleId} periodId={periodId} fleetUseId={fleetUseId} captureWork={w} onSaved={saved}/>}/>}
  {!captureReview&&<form className="space-y-3" onSubmit={save} noValidate={uncertain}>

   <label className="block text-sm">วันเวลา (ไม่บังคับ · เวลาไทย)<input className={field} type="datetime-local" value={when} disabled={frozen} onChange={e=>setWhen(e.target.value)}/></label>
   {kind==='service'&&<><label className="block text-sm">งานซ่อมบำรุง<input className={field} value={work} maxLength={240} required disabled={frozen} onChange={e=>setWork(e.target.value)}/></label><label className="block text-sm">กำหนดรอบบำรุงรักษา (ไม่บังคับ)<select className={field} value={serviceTask} disabled={frozen} onChange={e=>{const code=e.target.value;setServiceTask(code);setServiceInterval('');const name=maintenanceKinds.find(([k])=>k===code)?.[1];if(name&&!work.trim())setWork(name);}}><option value="">ไม่กำหนด</option>{maintenanceKinds.map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>{serviceTask&&<><label className="block text-sm">ระยะถึงรอบถัดไป (กม.)<input className={field} inputMode="numeric" pattern="[1-9][0-9]{0,6}" value={serviceInterval} disabled={frozen} required={requiresInterval(serviceTask)} onChange={e=>setServiceInterval(e.target.value)}/></label>{defaults[serviceTask]&&<div className="flex flex-wrap gap-2"><Button type="button" disabled={frozen} onClick={()=>setServiceInterval(defaults[serviceTask])}>ใช้ระยะจากแผน ({Number(defaults[serviceTask]).toLocaleString('th-TH')} กม.)</Button><Button type="button" disabled={frozen} onClick={()=>setServiceInterval('')}>กำหนดเอง</Button></div>}{dueAt(km,serviceInterval)!==null&&<p className="text-xs">ครบกำหนดที่ {dueAt(km,serviceInterval)!.toLocaleString('th-TH')} กม.</p>}</>}</>}
   {<label className="block text-sm">เลขไมล์{kind!=='odometer'?' (ไม่บังคับ)':''}<input className={field} inputMode="numeric" pattern="[0-9]{1,9}" required={kind==="odometer"||kind==="service"&&!!serviceTask&&(requiresInterval(serviceTask)||!!serviceInterval.trim())} value={km} disabled={frozen} onChange={e=>setKm(e.target.value)}/></label>}
   {role==='DRIVER'&&kind==='service'&&!uncertain&&<div className="space-y-2"><label className="block text-sm">วิธีบันทึกค่าใช้จ่าย<select className={field} disabled={frozen||paymentsBusy} value={paymentMode} onChange={e=>{const mode=e.target.value as 'new'|'existing';setPaymentMode(mode);setAmount('');setExisting('');if(mode==='existing')void loadPayments();}}><option value="new">จ่ายใหม่ / ไม่ระบุยอด</option><option value="existing">เชื่อมค่าใช้จ่ายเดิม</option></select></label>{paymentMode==='existing'&&<><label className="block text-sm">ค่าใช้จ่ายเดิม<select aria-label="ค่าใช้จ่ายเดิม" className={field} disabled={frozen||paymentsBusy} required value={existing} onChange={e=>setExisting(e.target.value)}><option value="">เลือกรายการ</option>{eligible.map(p=><option key={p.id} value={p.id}>{p.category} · {p.amount} บาท · {new Date(p.paidAt).toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'})}</option>)}</select></label><Button type="button" disabled={frozen||paymentsBusy} onClick={()=>void loadPayments()}>ตรวจสอบค่าใช้จ่ายเดิม</Button>{paymentError&&<p role="alert">{paymentError}</p>}<p className="text-xs">เฉพาะรายการที่คุณบันทึกในงานมอบหมายนี้และยังไม่เชื่อมกับงานซ่อม</p></>}</div>}
   {!manager&&kind!=='odometer'&&!(kind==='service'&&paymentMode==='existing')&&<label className="block text-sm">จำนวนเงิน (บาท){kind==='service'?' (จ่ายใหม่เท่านั้น · ไม่บังคับ)':''}<input className={field} inputMode="decimal" pattern="[0-9]{1,10}([.][0-9]{1,2})?" required={kind!=='service'} value={amount} disabled={frozen} onChange={e=>setAmount(e.target.value)}/></label>}
   {!manager&&kind==='service'&&<p className="text-xs text-muted-foreground">หากบันทึกค่าใช้จ่ายนี้ไว้แล้ว ไม่ต้องกรอกยอดซ้ำ</p>}
   {(kind==='fuel'||kind==='charging')&&<label className="block text-sm">{kind==='fuel'?'ลิตร':'kWh'} (ไม่บังคับ)<input className={field} inputMode="decimal" pattern="[0-9]{1,8}([.][0-9]{1,4})?" value={quantity} disabled={frozen} onChange={e=>setQuantity(e.target.value)}/></label>}
   {kind==='fuel'&&<label className="block text-sm">ชนิดน้ำมัน (ไม่บังคับ)<select className={field} value={fuel} disabled={frozen} onChange={e=>setFuel(e.target.value)}><option value="">ไม่ระบุ</option><option value="DIESEL">ดีเซล</option><option value="GASOLINE">เบนซิน</option><option value="GASOHOL">แก๊สโซฮอล์</option><option value="LPG">LPG</option></select></label>}
   {kind==='expense'&&<label className="block text-sm">หมวดค่าใช้จ่าย<select className={field} value={category} disabled={frozen} onChange={e=>setCategory(e.target.value)}>{categories.map(([k,n])=><option key={k} value={k}>{n}</option>)}</select></label>}
   {kind!=='odometer'&&<label className="block text-sm">หมายเหตุ (ไม่บังคับ)<input className={field} maxLength={240} value={note} disabled={frozen} onChange={e=>setNote(e.target.value)}/></label>}
   {error&&<p role="alert" className="text-sm">{error}</p>}{notice&&<p role="status" className="text-sm">{notice}</p>}
   {uncertain&&pending.current&&<div className="rounded-xl bg-accent p-3 text-sm"><p>รายการค้าง: {kinds.find(([k])=>k===pending.current?.kind)?.[1]} · {String(pending.current.details.requestId).slice(-8)}</p><p>ระบบเก็บคำขอเดิมในเครื่องนี้จนกว่าจะยืนยันผล ไม่เก็บรหัสผ่าน โทเคน หรือภาพ</p></div>}
   <Button className="w-full" type="submit" disabled={busy||!recoveryReady||storageBlocked||paymentsBusy||captureBlocked}>{uncertain?'ตรวจสอบและส่งรายการเดิม':'บันทึกข้อมูล'}</Button>
   {uncertain&&pending.current&&<Button type="button" disabled={busy||storageBlocked} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(!window.confirm('ตรวจสอบกับผู้ดูแลแล้วหรือไม่? การลบรายการค้างในเครื่องไม่ยกเลิกข้อมูลที่อาจบันทึกสำเร็จแล้ว ห้ามกรอกซ้ำจนกว่าจะตรวจสอบ'))return;try{const p=pending.current;if(p)clearPending(p);setNotice('ลบรายการค้างเฉพาะในเครื่องแล้ว');}catch{setStorageBlocked(true);setError('ไม่สามารถลบรายการค้างในเครื่อง');}}}>ลบรายการค้างในเครื่องหลังตรวจสอบแล้ว</Button>}
   {onClose&&<Button type="button" disabled={frozen} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(!(km||amount||quantity||note||work||when||serviceTask||serviceInterval)||window.confirm('ออกจากแบบฟอร์มโดยไม่บันทึกข้อมูล?'))onClose();}}>กลับรายการรถบริษัท</Button>}
  </form>}
 </section>;
}
