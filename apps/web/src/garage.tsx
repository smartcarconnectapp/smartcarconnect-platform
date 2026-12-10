import {useEffect,useRef,useState} from 'react';
import {CarFront,Plus,Check,Archive,Pencil,RotateCcw} from 'lucide-react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
type Details={nickname:string;make:string;model:string;variant:string;engine:string;vehicleType:string;modelYear:string};
type Vehicle={id:string;periodId:string;status:'ACTIVE'|'ARCHIVED';nickname:string|null;make:string|null;model:string|null;variant:string|null;engine:string|null;vehicleType:string|null;modelYear:number|null};
type Snapshot={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:Vehicle[]};
const empty:Details={nickname:'',make:'',model:'',variant:'',engine:'',vehicleType:'',modelYear:''};
const types=[['','ยังไม่ระบุ'],['CAR','รถยนต์'],['PICKUP','รถกระบะ'],['MOTORCYCLE','จักรยานยนต์'],['HYBRID','Hybrid'],['EV','EV'],['OTHER','อื่น ๆ']];
export function GaragePanel({access}:{access:GarageAccess}){
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null),[message,setMessage]=useState(''),[busy,setBusy]=useState(false),[form,setForm]=useState<{id:string;editing:boolean;details:Details}|null>(null),[retry,setRetry]=useState(0);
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
 useEffect(()=>{setSnapshot(null);void call('list');return()=>{++current.current;request.current?.abort();pending.current=false;};},[access.token,retry]);
 const create=()=>setForm({id:crypto.randomUUID(),editing:false,details:{...empty}});
 function edit(v:Vehicle){setForm({id:v.id,editing:true,details:{nickname:v.nickname??'',make:v.make??'',model:v.model??'',variant:v.variant??'',engine:v.engine??'',vehicleType:v.vehicleType??'',modelYear:v.modelYear?.toString()??''}});}
 async function save(e:React.FormEvent){e.preventDefault();if(!form||pending.current||!navigator.onLine)return;const {details}=form;
  if(![details.nickname,details.make,details.model].some(v=>v.trim())){setMessage('ระบุชื่อรถ ยี่ห้อ หรือรุ่น อย่างน้อยหนึ่งรายการ');return;}
  const y=details.modelYear.trim();if(y&&!/^[0-9]{4}$/.test(y)){setMessage('ระบุปี ค.ศ. เป็นตัวเลขสี่หลัก');return;}
  const payload={...details,vehicleType:details.vehicleType||null,modelYear:y?Number(y):null};
  if(await call(form.editing?'edit':'create',form.id,payload))setForm(null);
 }
 const inputClass='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm text-foreground';
 return <section aria-label="โรงรถส่วนตัว" className="rounded-2xl border border-border bg-surface p-5 space-y-4">
  <div className="flex items-center justify-between gap-3"><h2 className="text-lg font-semibold">รถของฉัน</h2>{snapshot&&!form&&<Button disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button>}</div>
  {message&&<p role="status" className="text-sm text-error">{message}</p>}
  {!snapshot&&<><p className="text-sm text-muted-foreground">{busy?'กำลังตรวจสอบโรงรถ':'ยังไม่สามารถโหลดโรงรถ'}</p><Button disabled={busy} onClick={()=>setRetry(v=>v+1)}>ตรวจสอบอีกครั้ง</Button></>}
  {snapshot&&form&&<form onSubmit={save} className="space-y-3"><h3 className="font-semibold">{form.editing?'แก้ไขข้อมูลรถ':'เพิ่มรถยนต์'}</h3><p className="text-xs text-muted-foreground">ระบุข้อมูลที่ทราบก่อน ข้อมูลที่กรอกเองยังไม่ใช่ข้อมูลสเปกที่ผ่านการยืนยัน</p>
   {([['nickname','ชื่อรถ'],['make','ยี่ห้อ'],['model','รุ่น'],['variant','รุ่นย่อย'],['engine','เครื่องยนต์'],['modelYear','ปี ค.ศ.']] as const).map(([k,label])=><label key={k} className="block space-y-1"><span className="text-sm">{label}</span><input className={inputClass} maxLength={k==='modelYear'?4:120} inputMode={k==='modelYear'?'numeric':'text'} value={form.details[k]} disabled={busy} onChange={e=>setForm(f=>f?{...f,details:{...f.details,[k]:e.target.value}}:null)}/></label>)}
   <label className="block space-y-1"><span className="text-sm">ประเภทรถ</span><select className={inputClass} value={form.details.vehicleType} disabled={busy} onChange={e=>setForm(f=>f?{...f,details:{...f.details,vehicleType:e.target.value}}:null)}>{types.map(([value,name])=><option key={value} value={value}>{name}</option>)}</select></label>
   <Button className="w-full" type="submit" disabled={busy}>บันทึกข้อมูลรถ</Button><Button className="w-full bg-surface text-action-ink ring-1 ring-action-ink" type="button" disabled={busy} onClick={()=>setForm(null)}>ยกเลิก</Button>
  </form>}
  {snapshot&&!form&&<>{snapshot.vehicles.length===0&&<div className="rounded-2xl bg-accent p-5"><CarFront size={36} className="text-action-ink"/><h3 className="mt-2 font-semibold">ยังไม่มีรถในโรงรถ</h3><p className="text-sm text-muted-foreground">เพิ่มรถคันแรกเพื่อเริ่มดูแลรถของคุณ</p></div>}
   {snapshot.vehicles.map(v=><article key={v.id} className={'rounded-xl border p-4 space-y-3 '+(snapshot.selectedVehicleId===v.id?'border-action-ink bg-accent':'border-border')}>
    <div className="flex items-center gap-3"><CarFront className="text-action-ink" size={25}/><div className="flex-1 min-w-0"><h3 className="font-semibold break-words">{v.nickname||[v.make,v.model].filter(Boolean).join(' ')||'รถของฉัน'}</h3><p className="text-sm break-words text-muted-foreground">{[v.make,v.model,v.modelYear,v.variant,v.engine].filter(Boolean).join(' · ')}</p></div>{snapshot.selectedVehicleId===v.id&&<Check className="text-action-ink" size={20}/>}</div>
    <div className="flex flex-wrap gap-2">{v.status==='ACTIVE'?<><Button disabled={busy||snapshot.selectedVehicleId===v.id} onClick={()=>void call('select',v.id)}>{snapshot.selectedVehicleId===v.id?'รถที่เลือก':'เลือกรถ'}</Button><Button className="bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>edit(v)}><Pencil size={15}/> แก้ไข</Button><Button className="bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{if(window.confirm('เก็บรถเข้าคลังโดยไม่ลบประวัติ?'))void call('archive',v.id);}}><Archive size={15}/> เก็บเข้าคลัง</Button></>:<><span className="text-xs text-muted-foreground">เก็บเข้าคลังแล้ว</span><Button disabled={busy} onClick={()=>void call('restore',v.id)}><RotateCcw size={15}/> นำกลับมาใช้</Button></>}</div>
   </article>)}</>}
 </section>;
}
