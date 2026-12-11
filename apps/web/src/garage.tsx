import {useEffect,useRef,useState} from 'react';
import {CarFront,Plus,Check,Archive,Pencil,RotateCcw} from 'lucide-react';
import {Button} from './components/ui/button';
import {UsagePanel} from './usage';
import {ExpensePanel} from './expenses';
import {ServicePanel} from './services';
import {MaintenancePanel} from './maintenance';
import type {GarageAccess} from './identity';
type Details={nickname:string;make:string;model:string;variant:string;engine:string;transmission:string;drivetrain:string;makeId:string;modelId:string;variantId:string;vehicleType:string;modelYear:string};
type Vehicle={id:string;periodId:string;status:'ACTIVE'|'ARCHIVED';nickname:string|null;make:string|null;model:string|null;variant:string|null;engine:string|null;transmission?:string|null;drivetrain?:string|null;makeId?:string|null;modelId?:string|null;variantId?:string|null;catalogMake?:string|null;catalogModel?:string|null;catalogVariant?:string|null;vehicleType:string|null;modelYear:number|null};
type Catalog={makes:{id:string;name:string}[];models:{id:string;makeId:string;name:string}[];variants:{id:string;modelId:string;code:string;market:string;yearFrom:number|null;yearTo:number|null;engine:string|null;transmission:string|null;drivetrain:string|null}[]};
type Snapshot={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:Vehicle[];catalog?:Catalog;privateAvailable?:boolean};
const empty:Details={nickname:'',make:'',model:'',variant:'',engine:'',transmission:'',drivetrain:'',makeId:'',modelId:'',variantId:'',vehicleType:'',modelYear:''};
const types=[['','ยังไม่ระบุ'],['CAR','รถยนต์'],['PICKUP','รถกระบะ'],['MOTORCYCLE','จักรยานยนต์'],['HYBRID','Hybrid'],['EV','EV'],['OTHER','อื่น ๆ']];
const noCatalog:Catalog={makes:[],models:[],variants:[]};
export function GaragePanel({access}:{access:GarageAccess}){
 const [expenseRevision,setExpenseRevision]=useState(0),[serviceRevision,setServiceRevision]=useState(0),[usageRevision,setUsageRevision]=useState(0);
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null),[message,setMessage]=useState(''),[busy,setBusy]=useState(false),[form,setForm]=useState<{id:string;editing:boolean;details:Details}|null>(null),[retry,setRetry]=useState(0),[privateForm,setPrivateForm]=useState<{id:string;registration:string;vin:string}|null>(null);
 const current=useRef(0),request=useRef<AbortController|null>(null),pending=useRef(false);
 async function call(action:string,id?:string,details?:unknown){
  const seq=++current.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;setBusy(true);setMessage('');pending.current=true;
  try{
   const r=await fetch(action==='list'?'/api/garage':'/api/garage/vehicles/'+action,{method:action==='list'?'GET':'POST',headers:{Authorization:'Bearer '+access.token,...(action==='list'?{}:{'Content-Type':'application/json'})},body:action==='list'?undefined:JSON.stringify({vehicleId:id,details:details??null}),cache:'no-store',signal:ctrl.signal});
   if(seq!==current.current)return false;
   if(!r.ok){if(r.status===401||r.status===403)setSnapshot(null);throw Error(r.status===400?'ตรวจสอบข้อมูลรถอีกครั้ง':'ไม่สามารถเข้าถึงโรงรถได้ กรุณาตรวจสอบการเชื่อมต่อ');}
   const data=await r.json() as Snapshot;if(seq!==current.current)return false;
   if(data.status!=='ready'||!Array.isArray(data.vehicles))throw Error('ข้อมูลโรงรถไม่พร้อม');
   setSnapshot(data);return true;
  }catch(e){if(seq===current.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถตรวจสอบผล กรุณาลองใหม่');return false;}
  finally{if(seq===current.current){pending.current=false;setBusy(false);}}
 }
 useEffect(()=>{setSnapshot(null);setPrivateForm(null);void call('list');return()=>{++current.current;request.current?.abort();pending.current=false;};},[access.token,retry]);
 const create=()=>setForm({id:crypto.randomUUID(),editing:false,details:{...empty}});
 function edit(v:Vehicle){setForm({id:v.id,editing:true,details:{nickname:v.nickname??'',make:v.make??'',model:v.model??'',variant:v.variant??'',engine:v.engine??'',transmission:v.transmission??'',drivetrain:v.drivetrain??'',makeId:v.makeId??'',modelId:v.modelId??'',variantId:v.variantId??'',vehicleType:v.vehicleType??'',modelYear:v.modelYear?.toString()??''}});}
 async function save(e:React.FormEvent){e.preventDefault();if(!form||pending.current||!navigator.onLine)return;const {details}=form;
  if(![details.nickname,details.make,details.model,details.makeId].some(v=>v.trim())){setMessage('ระบุชื่อรถ ยี่ห้อ หรือรุ่น อย่างน้อยหนึ่งรายการ');return;}
  const y=details.modelYear.trim();if(y&&!/^[0-9]{4}$/.test(y)){setMessage('ระบุปี ค.ศ. เป็นตัวเลขสี่หลัก');return;}
  const payload={...details,makeId:details.makeId||null,modelId:details.modelId||null,variantId:details.variantId||null,vehicleType:details.vehicleType||null,modelYear:y?Number(y):null};
  if(await call(form.editing?'edit':'create',form.id,payload))setForm(null);
 }
 async function privateCall(action:'read'|'write',id:string,details?:{registration:string;vin:string}){
  if(pending.current||!navigator.onLine)return;
  const seq=++current.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;pending.current=true;setBusy(true);setMessage('');
  try{
   const r=await fetch('/api/garage/identifiers/'+action,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId:id,details:details??null}),cache:'no-store',signal:ctrl.signal});
   if(seq!==current.current)return;
   if(!r.ok){if(r.status===401||r.status===403){setPrivateForm(null);setSnapshot(null);}throw Error(r.status===400?'ตรวจสอบทะเบียนรถหรือเลขตัวถังอีกครั้ง':'ยังไม่สามารถเข้าถึงข้อมูลส่วนตัวของรถ');}
   const j=await r.json();if(seq!==current.current)return;
   if(j.status!=='ready'||![j.registration,j.vin].every(v=>v===null||typeof v==='string'))throw Error('ข้อมูลส่วนตัวไม่พร้อม');
   if(action==='read')setPrivateForm({id,registration:j.registration??'',vin:j.vin??''});
   else{setPrivateForm(null);setMessage('บันทึกข้อมูลส่วนตัวแล้ว');}
  }catch(e){if(seq===current.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถตรวจสอบผล กรุณาลองใหม่');}
  finally{if(seq===current.current){pending.current=false;setBusy(false);}}
 }
 const catalog=snapshot?.catalog??noCatalog;
 const models=catalog.models.filter(m=>m.makeId===form?.details.makeId);
 const variants=catalog.variants.filter(v=>v.modelId===form?.details.modelId&&(!form?.details.modelYear||((v.yearFrom===null||Number(form.details.modelYear)>=v.yearFrom)&&(v.yearTo===null||Number(form.details.modelYear)<=v.yearTo))));
 const inputClass='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm text-foreground';
 return <section aria-label="โรงรถส่วนตัว" className="rounded-2xl border border-border bg-surface p-5 space-y-4">
  <div className="flex items-center justify-between gap-3"><h2 className="text-lg font-semibold">รถของฉัน</h2>{snapshot&&!form&&!privateForm&&<Button disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button>}</div>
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
  {snapshot&&!form&&!privateForm&&<>{snapshot.vehicles.length===0&&<div className="rounded-2xl bg-accent p-5"><CarFront size={36} className="text-action-ink"/><h3 className="mt-2 font-semibold">ยังไม่มีรถในโรงรถ</h3><p className="text-sm text-muted-foreground">เพิ่มรถคันแรกเพื่อเริ่มดูแลรถของคุณ</p></div>}
   {snapshot.vehicles.map(v=><article key={v.id} className={'rounded-xl border p-4 space-y-3 '+(snapshot.selectedVehicleId===v.id?'border-action-ink bg-accent':'border-border')}>
    <div className="flex items-center gap-3"><CarFront className="text-action-ink" size={25}/><div className="flex-1 min-w-0"><h3 className="font-semibold break-words">{v.nickname||[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||'รถของฉัน'}</h3><p className="text-sm break-words text-muted-foreground">{[v.catalogMake??v.make,v.catalogModel??v.model,v.modelYear,v.catalogVariant??v.variant,v.engine,v.transmission,v.drivetrain].filter(Boolean).join(' · ')}</p></div>{snapshot.selectedVehicleId===v.id&&<Check className="text-action-ink" size={20}/>}</div>
    <div className="flex flex-wrap gap-2">{v.status==='ACTIVE'?<><Button disabled={busy||snapshot.selectedVehicleId===v.id} onClick={()=>void call('select',v.id)}>{snapshot.selectedVehicleId===v.id?'รถที่เลือก':'เลือกรถ'}</Button><Button className="bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>edit(v)}><Pencil size={15}/> แก้ไข</Button><Button className="bg-surface text-action-ink ring-1 ring-border" disabled={busy||!snapshot.privateAvailable} onClick={()=>void privateCall('read',v.id)}>ข้อมูลส่วนตัว</Button><Button className="bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{if(window.confirm('เก็บรถเข้าคลังโดยไม่ลบประวัติ?'))void call('archive',v.id);}}><Archive size={15}/> เก็บเข้าคลัง</Button></>:<><span className="text-xs text-muted-foreground">เก็บเข้าคลังแล้ว</span><Button disabled={busy} onClick={()=>void call('restore',v.id)}><RotateCcw size={15}/> นำกลับมาใช้</Button></>}</div>
   </article>)}{snapshot.vehicles.some(v=>v.status==='ACTIVE')&&!snapshot.privateAvailable&&<p className="text-xs text-muted-foreground">ทะเบียนรถและ VIN ยังไม่เปิดจนกว่าระบบเข้ารหัสจะพร้อม</p>}</>}
  {snapshot&&!form&&!privateForm&&snapshot.vehicles.filter(v=>v.id===snapshot.selectedVehicleId&&v.status==='ACTIVE').map(v=><div key={v.id} className="space-y-4"><UsagePanel key={v.id} refreshRevision={usageRevision} onSaved={()=>setExpenseRevision(n=>n+1)} access={access} vehicleId={v.id} vehicleName={v.nickname||[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||'รถของฉัน'}/><ExpensePanel key={v.id} onSaved={()=>setServiceRevision(n=>n+1)} refreshRevision={expenseRevision} access={access} vehicleId={v.id} vehicleName={v.nickname||[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||'รถของฉัน'}/><ServicePanel key={v.id} refreshRevision={serviceRevision} onSaved={()=>{setExpenseRevision(n=>n+1);setUsageRevision(n=>n+1);}} access={access} vehicleId={v.id} vehicleName={v.nickname||[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||'รถของฉัน'}/><MaintenancePanel key={v.id} refreshRevision={usageRevision+expenseRevision} onSaved={()=>setExpenseRevision(n=>n+1)} access={access} vehicleId={v.id} vehicleName={v.nickname||[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||'รถของฉัน'}/></div>)}
 </section>;
}
