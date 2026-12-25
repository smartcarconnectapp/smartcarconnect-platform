import {useEffect,useRef,useState} from 'react';
import {ownerReceiptKey,readOwnerReceipt,reserveOwnerReceipt,clearOwnerReceipt,hasReceiptRow} from './owner-write-receipt';
import {Wrench,Plus} from 'lucide-react';
import {useNavigationGuard} from './navigation';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {ActivityChoices,textChoices} from './activity-choices';
import {dueAt,requiresInterval,validInterval,validMileage,matchMaintenanceTask,plannedIntervals} from './maintenance-interval';
type Line={id:string;type:string;description:string;brand:string;code:string;quantity:string;unitCost:string};
type Payment={id:string;mode:'new'|'existing';amount?:string;category?:string;paidAt?:string};
type Warranty={lineId:string;startsOn:string;endsOn:string;terms:string;providerRef:string};
type Entry={id:string;performedAt:string;workType:string;provider:string|null;paymentState:'UNKNOWN'|'NONE'|'RECORDED';summary:string|null;odometerKm:number|null;customIntervalKm?:number|null;nextIntervals?:{code:string;name:string;intervalKm:number;dueKm:number|null}[];lines:Line[];payments:{id:string;amount:string;currency:string;category:string;paidAt:string}[];warranties:(Warranty&{id:string})[];tasks:string[]};
type Snapshot={status:'ready';vehicleId:string;periodId?:string;entries:Entry[];eligible:{id:string;amount:string;category:string;paidAt:string;note:string|null}[];tasks:{code:string;name:string}[];historyLimit:number};
type Draft={id:string;when:string;work:string;provider:string;summary:string;km:string;amount:string;noPayment:boolean;lines:Line[];payments:Payment[];warranties:Warranty[];tasks:string[];intervals:Record<string,string>;customCycle:boolean;customInterval:string};
const control='w-full rounded-xl border border-border bg-surface px-3 py-3 text-base';
const now=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date()).replace(' ','T');
const date=(s:string)=>new Intl.DateTimeFormat('th-TH',{timeZone:'Asia/Bangkok',dateStyle:'medium',timeStyle:'short'}).format(new Date(s));
const iso=(s:string)=>new Date(s+':00+07:00').toISOString();
const money=(s:string)=>{const [a,b='']=s.split('.');return a.replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+b.padEnd(2,'0');};
const freshLine=():Line=>({id:crypto.randomUUID(),type:'PART',description:'',brand:'',code:'',quantity:'',unitCost:''});
const freshWarranty=():Warranty=>({lineId:'',startsOn:'',endsOn:'',terms:'',providerRef:''});
const categories=[['MAINTENANCE','บำรุงรักษา'],['REPAIR_PARTS','ซ่อมและอะไหล่'],['LABOR','ค่าแรง']];
export function ServicePanel({access,vehicleId,vehicleName,refreshRevision,onSaved,readOnly=false,shared=false,captureEntry=false,fleetUseId}:{access:GarageAccess;vehicleId:string;vehicleName:string;refreshRevision:number;onSaved:(id?:string)=>void;readOnly?:boolean;shared?:boolean;captureEntry?:boolean;fleetUseId?:string}){
 const [data,setData]=useState<Snapshot|null>(null),[draft,setDraft]=useState<Draft|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const [planDefaults,setPlanDefaults]=useState<{scope:string;values:Record<string,string>}|null>(null);
 const autoTask=useRef<string|null>(null);
 const draftDirty=useRef(false);
 useNavigationGuard(!!draft&&draftDirty.current);
 const locked=useRef(false),seq=useRef(0),abort=useRef<AbortController|null>(null),pending=useRef<Record<string,unknown>|null>(null),seen=useRef(refreshRevision);
 const choiceScope=JSON.stringify([access.accountId,access.token,vehicleId,fleetUseId]),choiceReceipt=useRef('');
 const receiptKey=useRef<string|null>(null),receiptId=useRef<string|null>(null),receiptPeriod=useRef<string|null>(null),recoveredCommitted=useRef(false),receiptStorageUnavailable=useRef(false);
 const receiptEligible=!readOnly&&!shared&&!captureEntry&&!fleetUseId;
 const planScope=JSON.stringify([choiceScope,data?.periodId,refreshRevision]);
 const defaults=planDefaults?.scope===planScope?planDefaults.values:{};
 useEffect(()=>{
  if(readOnly||!data?.periodId||data.vehicleId!==vehicleId)return;
  const c=new AbortController();let current=true;
  void fetch('/api/maintenance/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list',...(fleetUseId?{fleetUseId}:{})}}),cache:'no-store',signal:c.signal})
   .then(async r=>r.ok?await r.json():null).then(v=>{
    if(!current||c.signal.aborted||v?.status!=='ready'||v.vehicleId!==vehicleId||v.periodId!==data.periodId)return;
    const values=plannedIntervals(v.items);setPlanDefaults({scope:planScope,values});

   }).catch(()=>{});
  return()=>{current=false;c.abort();};
 },[planScope,readOnly]);
 async function call(payload:Record<string,unknown>){
  if(locked.current)return false;if(!navigator.onLine){setError('ออฟไลน์ กรุณาเชื่อมต่อก่อนตรวจสอบ');return false;}
  const read=payload.action==='list',n=++seq.current,c=new AbortController();abort.current=c;locked.current=true;setBusy(true);setError('');setNotice('');const timer=setTimeout(()=>c.abort(),15000);
  try{const request=()=>fetch('/api/services/'+(read?'list':'record'),{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{...payload,...(fleetUseId?{fleetUseId}:{})}}),signal:c.signal,cache:'no-store'});
   let r=await request();if(read&&[502,503,504].includes(r.status)&&!c.signal.aborted){await new Promise(resolve=>setTimeout(resolve,600));if(c.signal.aborted||n!==seq.current)return false;r=await request();}
   if(n!==seq.current)return false;
   if(!r.ok){if(r.status===401||r.status===403){receiptKey.current=null;receiptId.current=null;receiptPeriod.current=null;setData(null);setDraft(null);pending.current=null;throw Error('ไม่สามารถเข้าถึงข้อมูลรถ ('+r.status+')');}
    if(r.status===400){pending.current=null;throw Error('ตรวจสอบวันเวลา งาน เลขไมล์ และรายการค่าใช้จ่าย');}
    throw Error(read?'อ่านประวัติซ่อมบำรุงไม่ได้ ('+r.status+') กรุณาอัปเดต':'ยังไม่ยืนยันผล กรุณาลองรายการเดิม');}
   const d=await r.json() as Snapshot;if(n!==seq.current)return false;
   if(d.status!=='ready'||d.vehicleId!==vehicleId||!Array.isArray(d.entries)||!Array.isArray(d.eligible)||!Array.isArray(d.tasks))throw Error('ข้อมูลไม่พร้อม');
   if(read&&receiptEligible&&d.periodId){
    const key=await ownerReceiptKey({accountId:access.accountId,vehicleId,periodId:d.periodId,kind:'service'});if(n!==seq.current)return false;
    receiptKey.current=key;receiptPeriod.current=d.periodId;receiptId.current=readOwnerReceipt(key);
    if(receiptId.current&&hasReceiptRow(receiptId.current,d.entries)){
     clearOwnerReceipt(key,receiptId.current);receiptId.current=null;recoveredCommitted.current=true;pending.current=null;setDraft(null);
     setNotice('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ');
    }
   }else if(!read&&receiptEligible&&receiptPeriod.current&&d.periodId!==receiptPeriod.current){
    receiptKey.current=null;receiptId.current=null;receiptPeriod.current=null;pending.current=null;setData(null);setDraft(null);
    throw Error('สิทธิ์รถเปลี่ยนแปลง กรุณากลับไปเลือกรถใหม่และตรวจประวัติ');
   }
   choiceReceipt.current=choiceScope;setData(d);return true;
  }catch(e){if(n===seq.current)setError(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่ยืนยันผล');return false;}
  finally{clearTimeout(timer);if(n===seq.current){locked.current=false;setBusy(false);}}
 }
 useEffect(()=>{directStarted.current=false;receiptKey.current=null;receiptId.current=null;receiptPeriod.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setData(null);setDraft(null);pending.current=null;void call({action:'list'});return()=>{++seq.current;abort.current?.abort();locked.current=false;};},[access.accountId,access.token,vehicleId,fleetUseId]);
 useEffect(()=>{if(seen.current!==refreshRevision&&!draft&&!busy){seen.current=refreshRevision;void call({action:'list'});}},[refreshRevision,draft,busy]);
 useEffect(()=>{const warn=(e:BeforeUnloadEvent)=>{if(pending.current){e.preventDefault();e.returnValue='';}};window.addEventListener('beforeunload',warn);return()=>window.removeEventListener('beforeunload',warn);},[]);
 const update=(p:Partial<Draft>)=>{if(!pending.current){draftDirty.current=true;setDraft(d=>d?{...d,...p}:d);}};
 const begin=()=>{if(readOnly)return;autoTask.current=null;draftDirty.current=false;recoveredCommitted.current=false;setDraft({id:receiptId.current??crypto.randomUUID(),when:now(),work:'',provider:'',summary:'',km:'',amount:'',noPayment:false,lines:[],payments:[],warranties:[],tasks:[],intervals:{},customCycle:false,customInterval:''});setError('');setNotice(receiptId.current?'รายการก่อนหน้ายังไม่ยืนยันผล กรุณาตรวจประวัติ หรือกรอกข้อมูลเดิม ระบบจะใช้รหัสรายการเดิมเพื่อป้องกันการบันทึกซ้ำ':'');};
 const captureStarted=useRef(false);
 useEffect(()=>{if(captureEntry&&data&&!busy&&!draft&&!captureStarted.current){captureStarted.current=true;begin();}},[captureEntry,data,busy,draft]);
 const directStarted=useRef(false);
 useEffect(()=>{if(!captureEntry&&data?.vehicleId===vehicleId&&!busy&&!draft&&!directStarted.current&&!recoveredCommitted.current){directStarted.current=true;begin();}},[captureEntry,data,busy,draft,vehicleId]);
 function selectTask(code:string,checked:boolean){
  if(!draft||pending.current)return;
  autoTask.current=null;
  const task=data?.tasks.find(t=>t.code===code);
  const intervals={...draft.intervals};

  update({work:checked&&!draft.work.trim()?(task?.name??draft.work):draft.work,customCycle:false,tasks:checked?[...new Set([...draft.tasks,code])]:draft.tasks.filter(c=>c!==code),intervals});
 }
 function changeWork(work:string){
  if(!draft||pending.current)return;
  const match=matchMaintenanceTask(work,data?.tasks??[]);
  const manual=draft.tasks.filter(c=>c!==autoTask.current);
  if(manual.length){update({work});return;}
  const intervals={...draft.intervals};

  autoTask.current=match;
  update({work,tasks:match?[match]:[],intervals,customCycle:match?false:draft.customCycle});
 }
 async function save(e:React.FormEvent){e.preventDefault();if(!draft||locked.current||readOnly)return;
  if(!pending.current){try{
   const paidAt=iso(draft.when);const payments=draft.payments.map(p=>p.mode==='existing'?{id:p.id,mode:p.mode}:{...p,paidAt:iso(p.paidAt||draft.when)});
   if(draft.noPayment&&(draft.amount.trim()||payments.length)){setError('เลือกไม่มีค่าใช้จ่าย หรือระบุยอดจ่ายอย่างใดอย่างหนึ่ง');return;}
   if(draft.amount.trim())payments.unshift({id:draft.id,mode:'new',amount:draft.amount.trim(),category:'MAINTENANCE',paidAt});
   const nextIntervalsKm:Record<string,string>={};
   for(const code of draft.tasks){const interval=(draft.intervals[code]??'').trim();
    if(requiresInterval(code)||interval){if(!validMileage(draft.km.trim())||!validInterval(interval)){setError('กรอกเลขไมล์จริงและระยะถึงรอบถัดไปของงานที่เลือก');return;}nextIntervalsKm[code]=interval;}
   }
   if(draft.customCycle&&matchMaintenanceTask(draft.work,data?.tasks??[])){setError('งานนี้มีในแผนดูแลรถ กรุณาเลือกงานที่ตรงกัน');return;}
   if(draft.customCycle&&(!validMileage(draft.km.trim())||!validInterval(draft.customInterval.trim()))){setError('กรอกเลขไมล์จริงและระยะถึงรอบถัดไปของงานที่ระบุ');return;}
   pending.current={action:'record',requestId:draft.id,performedAt:paidAt,workType:draft.work.trim(),provider:draft.provider.trim()||null,summary:draft.summary.trim()||null,odometerKm:draft.km.trim()||null,lines:draft.lines.map(l=>({...l,brand:l.brand.trim()||null,code:l.code.trim()||null,quantity:l.quantity.trim()||null,unitCost:l.unitCost.trim()||null})),payments,noPayment:String(draft.noPayment),warranties:draft.warranties.map(w=>Object.fromEntries(Object.entries(w).map(([k,v])=>[k,v.trim()||null]))),tasks:draft.tasks,nextIntervalsKm,...(draft.customCycle?{customIntervalKm:draft.customInterval.trim()}:{})};
  }catch{setError('ตรวจสอบวันเวลา');return;}}
  const requestId=draft.id,key=receiptKey.current;
  if(receiptEligible){const result=reserveOwnerReceipt(key,requestId);if(result==='conflict'){setError('มีรายการเดิมจากหน้าต่างอื่นที่ยังไม่ยืนยัน กรุณาเปิดหน้าจอใหม่เพื่อตรวจสอบ');return;}receiptStorageUnavailable.current=result==='unavailable';if(result==='saved')receiptId.current=requestId;}
  if(await call(pending.current)){const id=draft.id;clearOwnerReceipt(key,id);receiptId.current=null;pending.current=null;setDraft(null);setNotice('บันทึกงานซ่อมบำรุงสำเร็จ');onSaved(id);}
  else if(receiptStorageUnavailable.current)setNotice('เครื่องนี้เก็บรหัสรายการหลังปิดแอปไม่ได้ กรุณาตรวจสอบประวัติก่อนสร้างรายการใหม่');
 }
 const disabled=busy||!!pending.current;
 const history=choiceReceipt.current===choiceScope&&data?.vehicleId===vehicleId?data.entries:[]; const quickTasks=(data?.tasks??[]).filter(t=>["ENGINE_OIL","OIL_FILTER","AIR_FILTER","TIRE_ROTATION","TRANSMISSION_FLUID","BRAKE_FLUID","TIRE_REPLACEMENT"].includes(t.code));
 return <section aria-label="ประวัติซ่อมบำรุง" className="rounded-2xl border border-border bg-surface p-4 space-y-4">
  <div className="flex items-center gap-2"><Wrench size={22}/><h2 className="font-semibold text-lg">ซ่อมบำรุงรถ</h2></div><p className="text-sm text-muted-foreground">รถที่เลือก · {vehicleName}</p>
  {error&&<p role="alert" className="text-sm text-red-700">{error}</p>}{notice&&<p role="status" className="text-sm text-action-ink">{notice}</p>}
  {!readOnly&&!draft&&<Button className="w-full" disabled={!data||busy} onClick={begin}><Plus size={18}/> บันทึกงานซ่อมบำรุง</Button>}
  {draft&&<form className="space-y-3" onSubmit={save}>
   <fieldset disabled={disabled} className="space-y-3">
    <ActivityChoices label="งานที่เคยบันทึก" choices={textChoices(history.map(x=>x.workType))} disabled={disabled} onChoose={changeWork}/>
    <label className="block">งานที่ทำ<input className={control} required maxLength={240} placeholder="เช่น เปลี่ยนน้ำมันเครื่อง" value={draft.work} onChange={e=>changeWork(e.target.value)}/></label>
    <div role="group" className="flex flex-wrap gap-2" aria-label="เลือกงานบำรุงรักษาด่วน">{quickTasks.map(t=><button key={t.code} type="button" aria-pressed={draft.tasks.includes(t.code)} className={"min-h-11 rounded-xl border border-border px-3 py-2 text-sm "+(draft.tasks.includes(t.code)?"bg-accent font-semibold text-action-ink":"bg-surface")} onClick={()=>selectTask(t.code,!draft.tasks.includes(t.code))}>{t.name}</button>)}</div>
    <label className="block font-medium">เลขไมล์จริง ณ วันที่ทำงาน (กม.)<input className={control} inputMode="numeric" placeholder="กรอกเลขบนหน้าปัดรถ" pattern="[0-9]{1,9}" maxLength={9} required={draft.customCycle||draft.tasks.some(c=>requiresInterval(c)||!!draft.intervals[c])} value={draft.km} onChange={e=>update({km:e.target.value})}/></label>
    <p className="text-xs text-muted-foreground">บันทึกเป็นเลขไมล์จริงของรถและงานนี้ในครั้งเดียว ไม่ใช้ค่าประมาณแทน หากไม่ทราบและงานไม่ต้องกำหนดรอบ สามารถเว้นว่างได้</p>
    <label className="block">ยอดจ่ายใหม่ (บาท)<input className={control} inputMode="decimal" value={draft.amount} onChange={e=>update({amount:e.target.value})}/></label>
    <details>
     <summary className="font-medium text-action-ink">เลือกชนิดงานเพื่อคำนวณรอบถัดไป</summary>
     <div className="grid gap-2 pt-2">
      {data?.tasks.map(t=><label key={t.code} className="flex gap-2 text-sm"><input type="checkbox" checked={draft.tasks.includes(t.code)} onChange={e=>selectTask(t.code,e.target.checked)}/>{t.name}</label>)}
     </div>
    </details>

    {draft.tasks.map(code=>{
     const name=data?.tasks.find(x=>x.code===code)?.name??code;
     const value=draft.intervals[code]??'', due=dueAt(draft.km,value);
     return <div key={code} className="space-y-1 rounded-xl border border-border p-3">
      <label className="block">{name}: ระยะถึงรอบถัดไป (กม.)<input className={control} inputMode="numeric" pattern="[1-9][0-9]{0,6}" maxLength={7} required={requiresInterval(code)} value={value} onChange={e=>update({intervals:{...draft.intervals,[code]:e.target.value}})}/></label>
      {defaults[code]&&<div className="flex flex-wrap gap-2"><Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>update({intervals:{...draft.intervals,[code]:defaults[code]}})}>ใช้ระยะจากแผน ({Number(defaults[code]).toLocaleString('th-TH')} กม.)</Button><Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>update({intervals:{...draft.intervals,[code]:''}})}>กำหนดเอง</Button></div>}
      {due!==null&&<p className="text-sm" aria-live="polite">ครบกำหนดที่ {due.toLocaleString('th-TH')} กม.</p>}
     </div>;
    })}
    {draft.tasks.length===0&&<div className="space-y-1">
     <label className="flex gap-2"><input type="checkbox" checked={draft.customCycle} onChange={e=>update({customCycle:e.target.checked})}/> งานอื่นที่ต้องกำหนดรอบตามระยะทาง</label>
     {draft.customCycle&&<><label className="block">ระยะถึงรอบถัดไป (กม.)<input className={control} inputMode="numeric" pattern="[1-9][0-9]{0,6}" maxLength={7} required value={draft.customInterval} onChange={e=>update({customInterval:e.target.value})}/></label>
     {dueAt(draft.km,draft.customInterval)!==null&&<p aria-live="polite">ครบกำหนดที่ {dueAt(draft.km,draft.customInterval)!.toLocaleString('th-TH')} กม.</p>}
     <p className="text-xs">ครั้งถัดไปให้เลือกชื่อจาก “งานที่เคยบันทึก” เพื่อใช้รอบของงานเดิม</p></>}
    </div>}

    <p className="text-xs text-muted-foreground">เว้นว่างเมื่อยังไม่ทราบยอด หากบันทึกค่าใช้จ่ายไว้แล้วให้เลือกเชื่อมรายการเดิมด้านล่างแทน</p>
    <label className="flex gap-2 text-sm"><input type="checkbox" checked={draft.noPayment} onChange={e=>update({noPayment:e.target.checked})}/> ยืนยันว่าไม่มีค่าใช้จ่ายสำหรับงานนี้</label>
    <p className="text-xs text-muted-foreground">วันเวลาที่ทำ: {draft.when.replace("T"," ")} (เวลาไทย)</p>
    <details><summary className="font-medium text-action-ink">รายละเอียดเพิ่มเติม / เชื่อมค่าใช้จ่ายเดิม</summary><div className="space-y-3 pt-3"><label className="block">วันเวลาที่ทำ (ประเทศไทย)<input type="datetime-local" className={control} required value={draft.when} onChange={e=>update({when:e.target.value})}/></label>
     <ActivityChoices label="อู่ / ศูนย์บริการที่เคยใช้" choices={textChoices(history.map(x=>x.provider))} disabled={disabled} onChoose={v=>update({provider:v})}/>
     <label className="block">อู่ / ศูนย์บริการ<input className={control} maxLength={240} value={draft.provider} onChange={e=>update({provider:e.target.value})}/></label>
     <label className="block">หมายเหตุ<input className={control} maxLength={500} value={draft.summary} onChange={e=>update({summary:e.target.value})}/></label>
     <div className="space-y-2"><h3 className="font-medium">เชื่อมค่าใช้จ่ายที่บันทึกไว้แล้ว</h3>
      {!data?.eligible.length&&<p className="text-sm text-muted-foreground">ไม่มีรายการที่เชื่อมได้</p>}
      {data?.eligible.map(p=><label key={p.id} className="flex items-start gap-2 text-sm"><input type="checkbox" checked={draft.payments.some(x=>x.id===p.id)} onChange={e=>{if(e.target.checked&&draft.payments.length+(draft.amount?1:0)>=10)return;update({payments:e.target.checked?[...draft.payments,{id:p.id,mode:'existing'}]:draft.payments.filter(x=>x.id!==p.id)});}}/><span>{p.category} · {money(p.amount)} บาท · {date(p.paidAt)} {p.note??''}<small className="block text-muted-foreground">เลือกเพื่อเชื่อมกับงานนี้โดยไม่เพิ่มยอดเงิน</small></span></label>)}
     </div>
     <div className="space-y-2"><h3 className="font-medium">ยอดจ่ายใหม่เพิ่มเติม</h3>{draft.payments.filter(p=>p.mode==='new').map(p=><div key={p.id} className="border border-border rounded-xl p-3 space-y-2"><label className="block">หมวด<select className={control} value={p.category} onChange={e=>update({payments:draft.payments.map(x=>x.id===p.id?{...x,category:e.target.value}:x)})}>{categories.map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label><label className="block">ยอดเงิน<input required className={control} inputMode="decimal" value={p.amount} onChange={e=>update({payments:draft.payments.map(x=>x.id===p.id?{...x,amount:e.target.value}:x)})}/></label><label className="block">วันเวลาจ่าย<input type="datetime-local" required className={control} value={p.paidAt} onChange={e=>update({payments:draft.payments.map(x=>x.id===p.id?{...x,paidAt:e.target.value}:x)})}/></label><Button type="button" onClick={()=>update({payments:draft.payments.filter(x=>x.id!==p.id)})}>เอายอดนี้ออก</Button></div>)}<Button type="button" disabled={draft.payments.length+(draft.amount?1:0)>=10} onClick={()=>update({payments:[...draft.payments,{id:crypto.randomUUID(),mode:'new',amount:'',category:'LABOR',paidAt:draft.when}]})}>เพิ่มยอดจ่าย</Button></div>
     <div className="space-y-2"><h3 className="font-medium">อะไหล่ / ค่าแรง / รายการอื่น</h3><p className="text-xs text-muted-foreground">ราคาแต่ละรายการเป็นข้อมูลประกอบ ไม่บวกซ้ำเข้าบัญชี</p>{draft.lines.map(l=><div key={l.id} className="rounded-xl border border-border p-3 space-y-2"><label className="block">ประเภท<select className={control} value={l.type} onChange={e=>update({lines:draft.lines.map(x=>x.id===l.id?{...x,type:e.target.value}:x)})}><option value="PART">อะไหล่</option><option value="LABOR">ค่าแรง</option><option value="OTHER">อื่น ๆ</option></select></label>{([['description','ชื่อรายการ'],['brand','ยี่ห้อ'],['code','รุ่น / รหัส'],['quantity','จำนวน'],['unitCost','ราคาต่อหน่วย (บาท)']] as const).map(([k,label])=><label key={k} className="block">{label}<input className={control} required={k==='description'} value={l[k]} maxLength={240} onChange={e=>update({lines:draft.lines.map(x=>x.id===l.id?{...x,[k]:e.target.value}:x)})}/></label>)}<Button type="button" onClick={()=>update({lines:draft.lines.filter(x=>x.id!==l.id),warranties:draft.warranties.filter(w=>w.lineId!==l.id)})}>เอารายการออก</Button></div>)}<Button type="button" disabled={draft.lines.length>=30} onClick={()=>update({lines:[...draft.lines,freshLine()]})}>เพิ่มอะไหล่ / ค่าแรง</Button></div>
     {!shared&&<div className="space-y-2"><h3 className="font-medium">การรับประกัน</h3>{draft.warranties.map((w,i)=><div key={i} className="border border-border rounded-xl p-3 space-y-2"><label className="block">ครอบคลุม<select className={control} value={w.lineId} onChange={e=>update({warranties:draft.warranties.map((x,j)=>j===i?{...x,lineId:e.target.value}:x)})}><option value="">งานทั้งหมด</option>{draft.lines.map(l=><option key={l.id} value={l.id}>{l.description||'รายการอะไหล่ / ค่าแรง'}</option>)}</select></label>{([['startsOn','วันเริ่ม'],['endsOn','วันสิ้นสุด'],['terms','เงื่อนไข'],['providerRef','ผู้รับประกัน / เลขอ้างอิง']] as const).map(([k,label])=><label className="block" key={k}>{label}<input className={control} type={k.endsWith('On')?'date':'text'} maxLength={500} value={w[k]} onChange={e=>update({warranties:draft.warranties.map((x,j)=>j===i?{...x,[k]:e.target.value}:x)})}/></label>)}<Button type="button" onClick={()=>update({warranties:draft.warranties.filter((_,j)=>j!==i)})}>เอาการรับประกันออก</Button></div>)}<Button type="button" disabled={draft.warranties.length>=10} onClick={()=>update({warranties:[...draft.warranties,freshWarranty()]})}>เพิ่มการรับประกัน</Button></div>}
    </div></details>
   </fieldset>
   <Button type="submit" className="w-full" disabled={busy}>{pending.current?'ตรวจสอบ / บันทึกรายการเดิม':'บันทึกงานซ่อมบำรุง'}</Button><Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{if(pending.current&&!window.confirm('ผลยังไม่ยืนยัน กรุณาตรวจประวัติก่อนสร้างรายการใหม่ ต้องการออกหรือไม่'))return;pending.current=null;setDraft(null);}}>ยกเลิก</Button>
   {receiptId.current&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" type="button" disabled={busy} onClick={()=>{if(!window.confirm('ยืนยันว่าตรวจประวัติรายการเดิมแล้ว และต้องการเริ่มรายการใหม่? โปรดอย่าบันทึกซ้ำหากรายการเดิมสำเร็จแล้ว'))return;clearOwnerReceipt(receiptKey.current,receiptId.current!);receiptId.current=null;pending.current=null;setDraft(null);setNotice('ปิดการตรวจสอบรายการเดิมแล้ว');}}>ตรวจสอบแล้ว เริ่มรายการใหม่</Button>}
  </form>}
  <Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||!!draft} onClick={()=>void call({action:'list'})}>อัปเดตประวัติซ่อมบำรุง</Button>
  {data&&<><h3 className="font-semibold">ประวัติงานซ่อมบำรุง</h3>{data.entries.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีประวัติซ่อมบำรุง</p>:data.entries.map(s=><article key={s.id} className="rounded-xl border border-border p-3 space-y-2"><h4 className="font-semibold break-words">{s.workType}</h4><p className="text-sm text-muted-foreground">{date(s.performedAt)}{s.odometerKm!==null?' · '+s.odometerKm.toLocaleString('th-TH')+' กม. (บันทึก ณ วันที่ทำงาน)':''}</p>{s.provider&&<p>{s.provider}</p>}{s.customIntervalKm&&<p className="text-sm">ระยะถึงรอบถัดไป {s.customIntervalKm.toLocaleString("th-TH")} กม.</p>}{s.nextIntervals?.map(n=><p key={n.code} className="text-sm">{n.name}: รอบถัดไป {n.dueKm===null?"รอตรวจเลขไมล์":n.dueKm.toLocaleString("th-TH")+" กม."}</p>)}{s.summary&&<p className="text-sm">{s.summary}</p>}
   <div className="text-sm"><b>ยอดจ่ายที่เชื่อมบัญชี</b>{s.payments.length?s.payments.map(p=><p key={p.id}>{p.category} · {money(p.amount)} {p.currency} · {date(p.paidAt)}</p>):<p>{s.paymentState==='NONE'?'ไม่มีค่าใช้จ่าย (ผู้ใช้ยืนยัน)':'ยังไม่ทราบยอดจ่าย'}</p>}</div>
   {!!s.lines.length&&<details><summary>อะไหล่ / ค่าแรง</summary>{s.lines.map(l=><p className="text-sm" key={l.id}>{l.description} {l.brand??''} {l.code??''} {l.quantity?' · จำนวน '+l.quantity:''} {l.unitCost?' · '+money(l.unitCost)+' บาท/หน่วย':''}</p>)}</details>}
   {!!s.warranties.length&&<details><summary>การรับประกัน</summary>{s.warranties.map(w=><div className="text-sm" key={w.id}><p>{w.lineId?s.lines.find(l=>l.id===w.lineId)?.description:'งานทั้งหมด'}</p><p>{w.startsOn??'ไม่ระบุวันเริ่ม'} – {w.endsOn??'ไม่ระบุวันสิ้นสุด'}</p><p>{w.terms} {w.providerRef}</p></div>)}</details>}
   {!!s.tasks.length&&<p className="text-sm">งานที่ยืนยันแล้ว: {s.tasks.join(' · ')}</p>}
  </article>)}<p className="text-xs text-muted-foreground">แสดงล่าสุดไม่เกิน {data.historyLimit} งาน</p></>}
 </section>;
}
