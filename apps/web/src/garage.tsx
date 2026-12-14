import {PendingCapturePanel,type CaptureTargetKind} from './pending-capture';
import {FamilyPanel} from './family';
import {VehicleConnections,PartnerWorkspace} from './partner-ecosystem';
import {OwnerIntakeInbox} from './partner-intake';
import {FleetWorkspace} from './fleet-workspace';
import {LifecycleHistory} from './lifecycle-history';
import {VehicleTransferPanel,ReceivedVehicleHistory} from './vehicle-transfer';
import {useContext,useEffect,useRef,useState} from 'react';
import {CarFront,Plus,Archive,Pencil,RotateCcw,ArrowLeft,ChevronRight,Gauge,Fuel,Wallet,Wrench,CalendarCheck,FileCheck,ShieldCheck} from 'lucide-react';
import {NavigationContext,useNavigationGuard,readWorkLocation,rememberWorkLocation,clearWorkLocation} from './navigation';
import {Button} from './components/ui/button';
import {UsagePanel} from './usage';
import {ExpensePanel} from './expenses';
import {ServicePanel} from './services';
import {MaintenancePanel} from './maintenance';
import {VehicleSummary} from './vehicle-summary';
import {CuratedOffers} from './curated-offers';
import type {GarageAccess} from './identity';
type Details={nickname:string;make:string;model:string;variant:string;engine:string;transmission:string;drivetrain:string;makeId:string;modelId:string;variantId:string;vehicleType:string;modelYear:string};
type Vehicle={id:string;periodId:string;status:'ACTIVE'|'ARCHIVED';nickname:string|null;make:string|null;model:string|null;variant:string|null;engine:string|null;transmission?:string|null;drivetrain?:string|null;makeId?:string|null;modelId?:string|null;variantId?:string|null;catalogMake?:string|null;catalogModel?:string|null;catalogVariant?:string|null;vehicleType:string|null;modelYear:number|null};
type Catalog={makes:{id:string;name:string}[];models:{id:string;makeId:string;name:string}[];variants:{id:string;modelId:string;code:string;market:string;yearFrom:number|null;yearTo:number|null;engine:string|null;transmission:string|null;drivetrain:string|null}[]};
type Snapshot={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:Vehicle[];catalog?:Catalog;privateAvailable?:boolean};
const empty:Details={nickname:'',make:'',model:'',variant:'',engine:'',transmission:'',drivetrain:'',makeId:'',modelId:'',variantId:'',vehicleType:'',modelYear:''};
const types=[['','ยังไม่ระบุ'],['CAR','รถยนต์'],['PICKUP','รถกระบะ'],['MOTORCYCLE','จักรยานยนต์'],['HYBRID','Hybrid'],['EV','EV'],['OTHER','อื่น ๆ']];
const noCatalog:Catalog={makes:[],models:[],variants:[]};
const workMenu=[{id:'odometer',label:'เลขไมล์',Icon:Gauge},{id:'energy',label:'เติมน้ำมัน / ชาร์จไฟ',Icon:Fuel},{id:'expense',label:'ค่าใช้จ่าย',Icon:Wallet},{id:'service',label:'ซ่อมบำรุง',Icon:Wrench},{id:'plan',label:'แผนดูแลรถ',Icon:CalendarCheck},{id:'tax',label:'ภาษีและ พ.ร.บ.',Icon:FileCheck},{id:'insurance',label:'ประกันภัย',Icon:ShieldCheck},{id:'details',label:'ข้อมูลรถ',Icon:CarFront},{id:'products',label:'สินค้าและอะไหล่',Icon:Wrench},{id:'received',label:'ประวัติที่ได้รับ',Icon:FileCheck},{id:'connections',label:'ผู้ที่เชื่อมโยงกับรถ',Icon:ShieldCheck}] as const;
type Work=typeof workMenu[number]['id'];
type MorePage='menu'|'history'|'transfer'|'fleet'|'partner'|'intake'|'archive';
const knownFuel=(v:Vehicle)=>{const engine=v.engine??'';return /(?:ดีเซล|\bdiesel\b)/i.test(engine)?'ดีเซล':/(?:เบนซิน|\bgasoline\b|\bpetrol\b)/i.test(engine)?'เบนซิน':null;};
const carTitle=(v:Vehicle)=>[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||v.nickname||'รถของฉัน';
export function GaragePanel({access,moreMode=false,onExitMore,onOpenProfile}:{access:GarageAccess;moreMode?:boolean;onExitMore?:()=>void;onOpenProfile?:()=>void}){
 const [captureReview,setCaptureReview]=useState(false),[morePage,setMorePage]=useState<MorePage|null>(moreMode?'menu':null);
 const [expenseRevision,setExpenseRevision]=useState(0),[serviceRevision,setServiceRevision]=useState(0),[usageRevision,setUsageRevision]=useState(0);
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null),[message,setMessage]=useState(''),[busy,setBusy]=useState(false),[blocking,setBlocking]=useState(false),[form,setForm]=useState<{id:string;editing:boolean;details:Details}|null>(null),[retry,setRetry]=useState(0),[privateForm,setPrivateForm]=useState<{id:string;registration:string;vin:string}|null>(null);
 const [chosen,setChosen]=useState<string|null>(null),[work,setWork]=useState<Work|null>(null);
 // One optional next action after a confirmed first creation; never persisted.
 const [firstCreated,setFirstCreated]=useState<{id:string;periodId:string}|null>(null);
 const {canLeave}=useContext(NavigationContext);
 // A cancellable list read cannot lose an unsaved record. Keep all writes and private operations guarded.
 useNavigationGuard(blocking||!!form||!!privateForm);
 const scrollTop=()=>window.scrollTo(0,0);
 function openMore(page:MorePage|null){if(canLeave()){if(page===null&&onExitMore){onExitMore();return;}setMorePage(page);scrollTop();}}
 const current=useRef(0),request=useRef<AbortController|null>(null),pending=useRef(false);
 async function call(action:string,id?:string,details?:unknown){
  const seq=++current.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;setBusy(true);setBlocking(action!=='list');setMessage('');pending.current=true;
  try{
   const r=await fetch(action==='list'?'/api/garage':'/api/garage/vehicles/'+action,{method:action==='list'?'GET':'POST',headers:{Authorization:'Bearer '+access.token,...(action==='list'?{}:{'Content-Type':'application/json'})},body:action==='list'?undefined:JSON.stringify({vehicleId:id,details:details??null}),cache:'no-store',signal:ctrl.signal});
   if(seq!==current.current)return false;
   if(!r.ok){if(r.status===401||r.status===403)setSnapshot(null);throw Error(r.status===400?'ตรวจสอบข้อมูลรถอีกครั้ง':'ไม่สามารถเข้าถึงโรงรถได้ กรุณาตรวจสอบการเชื่อมต่อ');}
   const data=await r.json() as Snapshot;if(seq!==current.current)return false;
   if(data.status!=='ready'||!Array.isArray(data.vehicles))throw Error('ข้อมูลโรงรถไม่พร้อม');
   if(action==='list'){
    const remembered=moreMode?null:readWorkLocation(access.accountId);
    const match=remembered&&data.vehicles.find(v=>v.id===remembered.vehicleId&&v.periodId===remembered.periodId&&v.id===data.selectedVehicleId&&v.status==='ACTIVE');
    if(match&&remembered&&(remembered.work===null||workMenu.some(w=>w.id===remembered.work))){setChosen(match.id);setWork(remembered.work as Work|null);}
    else{clearWorkLocation();setChosen(null);setWork(null);}
   }
   if(action==='create'&&snapshot?.vehicles.length===0){const created=data.vehicles.find(v=>v.id===id&&v.status==='ACTIVE'&&v.id===data.selectedVehicleId&&!!v.periodId);if(created)setFirstCreated({id:created.id,periodId:created.periodId});}
   setSnapshot(data);return true;
  }catch(e){if(seq===current.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถตรวจสอบผล กรุณาลองใหม่');return false;}
  finally{if(seq===current.current){pending.current=false;setBusy(false);setBlocking(false);}}
 }
 useEffect(()=>{setSnapshot(null);setPrivateForm(null);void call('list');return()=>{++current.current;request.current?.abort();pending.current=false;};},[access.token,retry]);
 const create=()=>{setFirstCreated(null);setForm({id:crypto.randomUUID(),editing:false,details:{...empty}});};
 function edit(v:Vehicle){setForm({id:v.id,editing:true,details:{nickname:v.nickname??'',make:v.make??'',model:v.model??'',variant:v.variant??'',engine:v.engine??'',transmission:v.transmission??'',drivetrain:v.drivetrain??'',makeId:v.makeId??'',modelId:v.modelId??'',variantId:v.variantId??'',vehicleType:v.vehicleType??'',modelYear:v.modelYear?.toString()??''}});}
 async function save(e:React.FormEvent){e.preventDefault();if(!form||pending.current||!navigator.onLine)return;const {details}=form;
  if(![details.nickname,details.make,details.model,details.makeId].some(v=>v.trim())){setMessage('ระบุชื่อรถ ยี่ห้อ หรือรุ่น อย่างน้อยหนึ่งรายการ');return;}
  const y=details.modelYear.trim();if(y&&!/^[0-9]{4}$/.test(y)){setMessage('ระบุปี ค.ศ. เป็นตัวเลขสี่หลัก');return;}
  const payload={...details,makeId:details.makeId||null,modelId:details.modelId||null,variantId:details.variantId||null,vehicleType:details.vehicleType||null,modelYear:y?Number(y):null};
  if(await call(form.editing?'edit':'create',form.id,payload))setForm(null);
 }
 async function privateCall(action:'read'|'write',id:string,details?:{registration:string;vin:string}){
  if(pending.current||!navigator.onLine)return;
  const seq=++current.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;pending.current=true;setBusy(true);setBlocking(true);setMessage('');
  try{
   const r=await fetch('/api/garage/identifiers/'+action,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId:id,details:details??null}),cache:'no-store',signal:ctrl.signal});
   if(seq!==current.current)return;
   if(!r.ok){if(r.status===401||r.status===403){setPrivateForm(null);setSnapshot(null);}throw Error(r.status===400?'ตรวจสอบทะเบียนรถหรือเลขตัวถังอีกครั้ง':'ยังไม่สามารถเข้าถึงข้อมูลส่วนตัวของรถ');}
   const j=await r.json();if(seq!==current.current)return;
   if(j.status!=='ready'||![j.registration,j.vin].every(v=>v===null||typeof v==='string'))throw Error('ข้อมูลส่วนตัวไม่พร้อม');
   if(action==='read')setPrivateForm({id,registration:j.registration??'',vin:j.vin??''});
   else{setPrivateForm(null);setMessage('บันทึกข้อมูลส่วนตัวแล้ว');}
  }catch(e){if(seq===current.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถตรวจสอบผล กรุณาลองใหม่');}
  finally{if(seq===current.current){pending.current=false;setBusy(false);setBlocking(false);}}
 }
 const selected=snapshot?.vehicles.find(v=>v.id===chosen&&v.id===snapshot.selectedVehicleId&&v.status==='ACTIVE');
 function remember(v:Vehicle,w:Work|null){rememberWorkLocation({accountId:access.accountId,vehicleId:v.id,periodId:v.periodId,work:w});}
 async function choose(v:Vehicle,w:Work|null=null){if(!canLeave()||pending.current)return;if(!snapshot?.vehicles.some(x=>x.id===v.id&&x.periodId===v.periodId&&x.status==='ACTIVE'))return;if(snapshot.selectedVehicleId!==v.id&&!await call('select',v.id))return;setFirstCreated(null);remember(v,w);setChosen(v.id);setWork(w);scrollTop();}
 function back(){if(!canLeave())return;if(captureReview){return;}if(work&&selected){remember(selected,null);setWork(null);}else{clearWorkLocation();setChosen(null);}scrollTop();}
 const catalog=snapshot?.catalog??noCatalog;
 const models=catalog.models.filter(m=>m.makeId===form?.details.makeId);
 const variants=catalog.variants.filter(v=>v.modelId===form?.details.modelId&&(!form?.details.modelYear||((v.yearFrom===null||Number(form.details.modelYear)>=v.yearFrom)&&(v.yearTo===null||Number(form.details.modelYear)<=v.yearTo))));
 const inputClass='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm text-foreground';
 function renderOwnedCard(id:string){const v=snapshot?.vehicles.find(x=>x.id===id&&x.status==='ACTIVE');if(!v)return null;return <article key={v.id+':'+v.periodId}><button type="button" disabled={busy} aria-label={'เลือกรถ '+carTitle(v)} onClick={()=>void choose(v)} className="w-full rounded-2xl border border-border bg-surface px-3 py-3 text-left focus-visible:outline-2 focus-visible:outline-offset-2"><span className="flex min-w-0 items-center gap-2"><span role="heading" aria-level={2} className="min-w-0 flex-1 break-words text-base font-semibold sm:text-lg">{carTitle(v)}</span>{(v.modelYear||knownFuel(v))&&<span className="hidden shrink-0 text-xs text-muted-foreground sm:inline">{[v.modelYear,knownFuel(v)].filter(Boolean).join(' · ')}</span>}<ChevronRight className="shrink-0 text-action-ink" size={17}/></span><VehicleSummary access={access} vehicleId={v.id} periodId={v.periodId}/></button></article>;}
 return <section aria-label="โรงรถส่วนตัว" className="space-y-4">
  {selected&&!form&&!privateForm&&<div className="flex items-center gap-3"><button type="button" aria-label={captureReview?'ใช้ปุ่มกลับรายการรอบันทึกด้านล่าง':work?'กลับเมนูรถ':'กลับรายการรถ'} disabled={captureReview} onClick={back} className="grid size-11 shrink-0 place-items-center rounded-xl bg-accent text-action-ink"><ArrowLeft size={22}/></button><h1 className="min-w-0 break-words text-xl font-bold">{carTitle(selected)}</h1></div>}
  {message&&<p role="status" className="text-sm text-error">{message}</p>}
  {!snapshot&&<><p className="text-sm text-muted-foreground">{busy?'กำลังตรวจสอบโรงรถ':'ยังไม่สามารถโหลดโรงรถ'}</p><Button disabled={busy} onClick={()=>setRetry(v=>v+1)}>ตรวจสอบอีกครั้ง</Button></>}
  {snapshot&&privateForm&&<form onSubmit={e=>{e.preventDefault();void privateCall('write',privateForm.id,{registration:privateForm.registration,vin:privateForm.vin});}} className="space-y-3"><h3 className="font-semibold">ข้อมูลส่วนตัวของรถ</h3><p className="text-xs text-muted-foreground">ไม่บังคับ ข้อมูลทะเบียนและเลขตัวถังจัดเก็บแบบเข้ารหัส ไม่แสดงในรายการรถ</p>
   <label className="block space-y-1"><span className="text-sm">ทะเบียนรถ</span><input className={inputClass} autoComplete="off" maxLength={60} disabled={busy} value={privateForm.registration} onChange={e=>setPrivateForm(f=>f?{...f,registration:e.target.value}:null)}/></label>
   <label className="block space-y-1"><span className="text-sm">เลขตัวถัง / VIN</span><input className={inputClass} autoComplete="off" maxLength={32} disabled={busy} value={privateForm.vin} onChange={e=>setPrivateForm(f=>f?{...f,vin:e.target.value}:null)}/></label>
   <Button type="submit" className="w-full" disabled={busy}>บันทึกข้อมูลส่วนตัว</Button><Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>setPrivateForm(null)}>ปิดข้อมูลส่วนตัว</Button>
  </form>}
  {snapshot&&form&&!privateForm&&<form onSubmit={save} className="space-y-3"><h3 className="font-semibold">{form.editing?'แก้ไขข้อมูลรถ':'เพิ่มรถยนต์'}</h3><p className="text-xs text-muted-foreground">ระบุข้อมูลที่ทราบก่อน ข้อมูลที่กรอกเองยังไม่ใช่ข้อมูลสเปกที่ผ่านการยืนยัน</p>
   {catalog.makes.length>0&&<div className="space-y-2 rounded-xl bg-accent p-3"><p className="text-sm font-medium">เลือกจากทะเบียนรุ่นรถ หรือกรอกเอง</p>
    <label className="block space-y-1"><span className="text-sm">ยี่ห้อในทะเบียน</span><select className={inputClass} disabled={busy} value={form.details.makeId} onChange={e=>setForm(f=>f?{...f,details:{...f.details,makeId:e.target.value,modelId:'',variantId:'',make:'',model:'',variant:'',engine:'',transmission:'',drivetrain:''}}:null)}><option value="">กรอกเอง / ยังไม่ระบุ</option>{form.details.makeId&&!catalog.makes.some(m=>m.id===form.details.makeId)&&<option value={form.details.makeId}>รายการเดิมไม่เปิดใช้งานแล้ว</option>}{catalog.makes.map(m=><option key={m.id} value={m.id}>{m.name}</option>)}</select></label>
    {form.details.makeId&&<label className="block space-y-1"><span className="text-sm">รุ่นในทะเบียน</span><select className={inputClass} disabled={busy} value={form.details.modelId} onChange={e=>setForm(f=>f?{...f,details:{...f.details,modelId:e.target.value,variantId:'',model:'',variant:'',engine:'',transmission:'',drivetrain:''}}:null)}><option value="">กรอกเอง / ยังไม่ระบุ</option>{form.details.modelId&&!models.some(m=>m.id===form.details.modelId)&&<option value={form.details.modelId}>รายการเดิมไม่เปิดใช้งานแล้ว</option>}{models.map(m=><option key={m.id} value={m.id}>{m.name}</option>)}</select></label>}
    {form.details.modelId&&<label className="block space-y-1"><span className="text-sm">รุ่นย่อยที่มีหลักฐาน</span><select className={inputClass} disabled={busy} value={form.details.variantId} onChange={e=>setForm(f=>f?{...f,details:{...f.details,variantId:e.target.value,variant:'',engine:'',transmission:'',drivetrain:''}}:null)}><option value="">กรอกเอง / ยังไม่ระบุ</option>{form.details.variantId&&!variants.some(v=>v.id===form.details.variantId)&&<option value={form.details.variantId}>รายการเดิมไม่ตรงเงื่อนไขแล้ว</option>}{variants.map(v=><option key={v.id} value={v.id}>{[v.code,v.market,v.engine].filter(Boolean).join(' · ')}</option>)}</select></label>}
   </div>}
   {([['make','ยี่ห้อ'],['model','รุ่น'],['modelYear','ปี ค.ศ.'],['nickname','ชื่อรถ'],['variant','รุ่นย่อย'],['engine','เครื่องยนต์'],['transmission','เกียร์'],['drivetrain','ระบบขับเคลื่อน']] as const).filter(([k])=>!(k==='make'&&form.details.makeId)&&!(k==='model'&&form.details.modelId)&&!(['variant','engine','transmission','drivetrain'].includes(k)&&form.details.variantId)).map(([k,label])=><label key={k} className="block space-y-1"><span className="text-sm">{label}</span><input className={inputClass} maxLength={k==='modelYear'?4:120} inputMode={k==='modelYear'?'numeric':'text'} value={form.details[k]} disabled={busy} onChange={e=>setForm(f=>f?{...f,details:{...f.details,[k]:e.target.value,...(k==='modelYear'?{variantId:''}:{})}}:null)}/></label>)}
   <label className="block space-y-1"><span className="text-sm">ประเภทรถ</span><select className={inputClass} value={form.details.vehicleType} disabled={busy} onChange={e=>setForm(f=>f?{...f,details:{...f.details,vehicleType:e.target.value}}:null)}>{types.map(([value,name])=><option key={value} value={value}>{name}</option>)}</select></label>
   <Button className="w-full" type="submit" disabled={busy}>บันทึกข้อมูลรถ</Button><Button className="w-full bg-surface text-action-ink ring-1 ring-action-ink" type="button" disabled={busy} onClick={()=>setForm(null)}>ยกเลิก</Button>
  </form>}
  {snapshot&&!selected&&!form&&!privateForm&&morePage===null&&<>
   <FamilyPanel access={access} owned={snapshot.vehicles.filter(v=>v.status==='ACTIVE').map(v=>({id:v.id,title:carTitle(v)}))}
    renderPersonal={(familyIds,hasReceived,detailOpen)=>{
     if(detailOpen)return null;
     const personal=snapshot.vehicles.filter(v=>v.status==='ACTIVE'&&!familyIds.has(v.id));
     const hasFamily=familyIds.size>0||hasReceived;
     return <div className="space-y-4">
      {(personal.length>0||!hasFamily)&&<div className="flex items-center justify-between gap-3"><h1 className="text-2xl font-bold">รถของฉัน</h1>{personal.length>0&&<Button disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button>}</div>}
      {personal.length===0&&!hasFamily&&<div className="rounded-2xl bg-accent p-5 space-y-3"><CarFront size={36} className="text-action-ink"/><h3 className="font-semibold">ยังไม่มีรถในโรงรถ</h3><p className="text-sm text-muted-foreground">เพิ่มรถด้วยข้อมูลที่คุณทราบ ไม่ต้องกรอกทะเบียนหรือเลขตัวถัง หากไม่พบรุ่นรถสามารถกรอกเองได้</p><Button className="w-full" disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button><p className="text-xs text-muted-foreground">หรือสำรวจเมนูเพิ่มเติมและบันทึกลิงก์สินค้าก่อนได้</p></div>}
      {!hasFamily&&firstCreated&&personal.length===1&&personal[0].id===firstCreated.id&&personal[0].periodId===firstCreated.periodId&&snapshot.selectedVehicleId===firstCreated.id&&<section aria-label="เริ่มใช้งานรถคันแรก" className="space-y-3 rounded-2xl border border-border bg-accent p-4"><h3 className="font-semibold">เพิ่มรถคันแรกแล้ว</h3><p className="text-sm">เริ่มบันทึกข้อมูลจริงที่คุณมี หรือกลับมาใช้งานภายหลังก็ได้</p><div className="grid grid-cols-1 gap-2 sm:grid-cols-2"><Button type="button" disabled={busy} onClick={()=>void choose(personal[0],'odometer')}><Gauge size={18}/> เริ่มบันทึกเลขไมล์</Button><Button type="button" disabled={busy} onClick={()=>void choose(personal[0],'expense')} className="bg-surface text-action-ink ring-1 ring-border"><Wallet size={18}/> เริ่มบันทึกค่าใช้จ่าย</Button></div><button type="button" className="min-h-11 text-sm text-action-ink underline" onClick={()=>setFirstCreated(null)}>ไว้ภายหลัง</button></section>}
      {personal.map(v=>renderOwnedCard(v.id))}
     </div>;
    }}
    renderOwnedCard={renderOwnedCard} onAddVehicle={create}/>
  </>}
  {snapshot&&!selected&&!form&&!privateForm&&morePage!==null&&<section aria-label="เมนูเพิ่มเติม" className="space-y-4">
   <div className="flex items-center gap-3"><button type="button" aria-label={morePage==='menu'?'กลับรายการรถ':'กลับเมนูเพิ่มเติม'} onClick={()=>openMore(morePage==='menu'?null:'menu')} className="grid size-11 shrink-0 place-items-center rounded-xl bg-accent text-action-ink"><ArrowLeft size={22}/></button><h1 className="min-w-0 text-xl font-bold">เพิ่มเติม</h1></div>
   {morePage==='menu'&&<div className="space-y-5">
    {onOpenProfile&&<section aria-label="บัญชีและการตั้งค่า" className="space-y-2"><h2 className="px-1 text-sm font-semibold text-muted-foreground">บัญชีและการตั้งค่า</h2><div className="rounded-2xl border border-border bg-surface"><button type="button" onClick={()=>{if(canLeave())onOpenProfile();}} className="flex w-full items-center gap-3 px-4 py-3 text-left text-sm font-medium text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2"><span className="min-w-0 flex-1">โปรไฟล์และบัญชีของฉัน</span><ChevronRight size={17} className="shrink-0"/></button></div></section>}
    {([{title:'การจัดการรถ',items:[{id:'history',label:'ประวัติการครอบครอง'},{id:'transfer',label:'ส่งต่อรถ / รับรถ'},...(snapshot.vehicles.some(v=>v.status==='ARCHIVED')?[{id:'archive',label:'รถที่เก็บเข้าคลัง'}]:[])]},{title:'บริษัทและสถานบริการ',items:[{id:'fleet',label:'รถบริษัทและพนักงานขับรถ'},{id:'partner',label:'สถานบริการและผู้ดูแลรถ'},{id:'intake',label:'รับข้อมูลรถจากสถานบริการ'}]}] as {title:string;items:{id:MorePage;label:string}[] }[]).map(group=><section key={group.title} aria-label={group.title} className="space-y-2"><h2 className="px-1 text-sm font-semibold text-muted-foreground">{group.title}</h2><div className="divide-y divide-border rounded-2xl border border-border bg-surface">{group.items.map(item=><button key={item.id} type="button" onClick={()=>openMore(item.id)} className="flex w-full items-center gap-3 px-4 py-3 text-left text-sm font-medium text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2"><span className="min-w-0 flex-1">{item.label}</span><ChevronRight size={17} className="shrink-0"/></button>)}</div></section>)}
   </div>}
   {morePage==='history'&&<LifecycleHistory key={access.accountId} access={access}/>}
   {morePage==='transfer'&&<VehicleTransferPanel key={access.accountId} access={access} owned={snapshot.vehicles.filter(v=>v.status==='ACTIVE').map(v=>({id:v.id,periodId:v.periodId,title:carTitle(v)}))} onTransferred={()=>{clearWorkLocation();setChosen(null);setWork(null);setRetry(n=>n+1);}}/>}
   {morePage==='fleet'&&<FleetWorkspace key={access.accountId} access={access}/>}
   {morePage==='partner'&&<PartnerWorkspace key={access.accountId} access={access}/>}
   {morePage==='intake'&&<OwnerIntakeInbox key={access.accountId} access={access} owned={snapshot.vehicles.filter(v=>v.status==='ACTIVE').map(v=>({id:v.id,title:carTitle(v)}))} onClaimed={()=>{clearWorkLocation();setChosen(null);setWork(null);setRetry(n=>n+1);}}/>}
   {morePage==='archive'&&<><h2 className="font-semibold">รถที่เก็บเข้าคลัง</h2>{snapshot.vehicles.filter(v=>v.status==='ARCHIVED').map(v=><article key={v.id} className="rounded-xl border border-border bg-surface p-4"><h3 className="font-semibold">{carTitle(v)}</h3><Button disabled={busy} onClick={()=>void call('restore',v.id)}><RotateCcw size={16}/> นำกลับมาใช้</Button></article>)}{!snapshot.vehicles.some(v=>v.status==='ARCHIVED')&&<p className="text-sm text-muted-foreground">ไม่มีรถที่เก็บเข้าคลัง</p>}</>}
  </section>}
  {selected&&!form&&!privateForm&&<div key={selected.id} className="space-y-3">
   <PendingCapturePanel key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id} onReviewChange={setCaptureReview} renderEntry={(w,saved)=>{
    const props={access,vehicleId:selected.id,vehicleName:selected.nickname||carTitle(selected),captureEntry:true};
    const notify=(kind:CaptureTargetKind,id?:string)=>{if(id)saved(kind,id);};
    if(w==='odometer'||w==='energy')return <UsagePanel mode={w} refreshRevision={usageRevision} onSaved={(id,kind)=>{setExpenseRevision(n=>n+1);if(kind)notify(kind,id);}} {...props}/>;
    if(w==='expense')return <ExpensePanel refreshRevision={expenseRevision} onSaved={id=>{setServiceRevision(n=>n+1);notify('expense',id);}} {...props}/>;
    if(w==='service')return <ServicePanel refreshRevision={serviceRevision} onSaved={id=>{setExpenseRevision(n=>n+1);setUsageRevision(n=>n+1);notify('service',id);}} {...props}/>;
    return <MaintenancePanel mode={w} refreshRevision={usageRevision+expenseRevision} onSaved={id=>{setExpenseRevision(n=>n+1);notify('compliance',id);}} {...props}/>;
   }}/>
   {!captureReview&&<>
   {!work&&<nav aria-label="เมนูงานรถ" className="grid grid-cols-3 gap-2">{workMenu.map(({id,label,Icon})=><button key={id} type="button" onClick={()=>{if(canLeave()){remember(selected,id);setWork(id);scrollTop();}}} className="flex min-h-28 min-w-0 flex-col items-center justify-center gap-2 rounded-2xl border border-border bg-surface px-2 py-3 text-center focus-visible:outline-2 focus-visible:outline-offset-2"><span className="grid size-11 place-items-center rounded-xl bg-accent text-action-ink"><Icon size={24}/></span><span className="text-sm font-medium leading-snug">{label}</span></button>)}</nav>}
   {(work==='odometer'||work==='energy')&&<UsagePanel key={work} mode={work} refreshRevision={usageRevision} onSaved={()=>setExpenseRevision(n=>n+1)} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {work==='expense'&&<ExpensePanel onSaved={()=>setServiceRevision(n=>n+1)} refreshRevision={expenseRevision} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {work==='service'&&<ServicePanel refreshRevision={serviceRevision} onSaved={()=>{setExpenseRevision(n=>n+1);setUsageRevision(n=>n+1);}} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {(work==='plan'||work==='tax'||work==='insurance')&&<MaintenancePanel key={work} mode={work} refreshRevision={usageRevision+expenseRevision} onSaved={()=>setExpenseRevision(n=>n+1)} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {work==='connections'&&<VehicleConnections key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id}/>}
   {work==='received'&&<ReceivedVehicleHistory key={selected.id+':'+selected.periodId} access={access} vehicleId={selected.id}/>}
   {work==='products'&&<CuratedOffers key={selected.id} access={access} vehicleId={selected.id}/>}
   {work==='details'&&<section aria-label="ข้อมูลรถ" className="rounded-2xl border border-border bg-surface p-4 space-y-3"><h2 className="text-lg font-semibold">ข้อมูลรถ</h2><p className="text-sm">{[selected.nickname,selected.catalogMake??selected.make,selected.catalogModel??selected.model,selected.modelYear,selected.catalogVariant??selected.variant,selected.engine,selected.transmission,selected.drivetrain].filter(Boolean).join(' · ')}</p><Button className="w-full" disabled={busy} onClick={()=>edit(selected)}><Pencil size={17}/> แก้ไข</Button><Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||!snapshot?.privateAvailable} onClick={()=>void privateCall('read',selected.id)}>ข้อมูลส่วนตัว</Button>{!snapshot?.privateAvailable&&<p className="text-xs text-muted-foreground">ทะเบียนรถและ VIN ยังไม่เปิดจนกว่าระบบเข้ารหัสจะพร้อม</p>}<Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{if(window.confirm('เก็บรถเข้าคลังโดยไม่ลบประวัติ?'))void call('archive',selected.id).then(ok=>{if(ok){clearWorkLocation();setChosen(null);setWork(null);}});}}><Archive size={16}/> เก็บเข้าคลัง</Button></section>}
   </>}
  </div>}
 </section>;
}
