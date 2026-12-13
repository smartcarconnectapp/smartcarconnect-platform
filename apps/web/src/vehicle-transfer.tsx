import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
type Owned={id:string;periodId:string;title:string};
type Fact={id:string;kind:'odometer'|'service';when:string;km?:number;detail?:string;superseded?:boolean};
type Snapshot={vehicle:Record<string,string|number|null>;facts:Fact[]};
type Offer={id:string;direction:'incoming'|'outgoing';state:string;expiresAt:string;digest:string;snapshot:Snapshot|null};
type Preview={snapshot:Snapshot;digest:string};
const date=(s:string)=>new Date(s).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'});
const factLabel=(f:Fact)=>f.kind==='odometer'?String(f.km)+' กม.':f.detail??'ซ่อมบำรุง';
const vehicleLabel=(s:Snapshot)=>[s.vehicle.make,s.vehicle.model,s.vehicle.variant,s.vehicle.year,s.vehicle.engine,s.vehicle.transmission,s.vehicle.drivetrain,s.vehicle.type].filter(Boolean).join(' · ')||'รถยนต์';
function Disclosure({data}:{data:Snapshot}){return <div className="space-y-2 rounded-xl bg-accent p-3"><b>{vehicleLabel(data)}</b><p className="text-sm">ประวัติที่อนุญาตให้ส่งต่อ {data.facts.length} รายการ</p>{data.facts.map(f=><p key={f.kind+':'+f.id} className="text-sm">{date(f.when)} · {factLabel(f)}</p>)}</div>;}
export function VehicleTransferPanel({access,owned,onTransferred}:{access:GarageAccess;owned:Owned[];onTransferred:()=>void}){
 const [offers,setOffers]=useState<Offer[]>([]),[vehicle,setVehicle]=useState(''),[recipient,setRecipient]=useState(''),[facts,setFacts]=useState<Fact[]>([]),[selected,setSelected]=useState<Fact[]>([]),[preview,setPreview]=useState<Preview|null>(null),[loaded,setLoaded]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[uncertain,setUncertain]=useState<Record<string,unknown>|null>(null);
 const lock=useRef(false),abort=useRef<AbortController|null>(null);
 useNavigationGuard(busy||uncertain!==null);
 async function run(path:string,payload:Record<string,unknown>){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');const ctrl=new AbortController();abort.current=ctrl;
  const mutation=path==='transfer'&&['offer','accept','cancel'].includes(String(payload.action));if(mutation)setUncertain(payload);
  try{
   const r=await fetch('/api/lifecycle/'+path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});const j=await r.json();
   if(!r.ok){if([400,401,403,409].includes(r.status))setUncertain(null);if(r.status===401||r.status===403){setOffers([]);setPreview(null);setFacts([]);setSelected([]);setLoaded(false);}throw Error(j.reason==='pending_evidence'?'กรุณาจัดการภาพรอบันทึกหรือภาพที่ยังลบไม่สำเร็จก่อนส่งต่อรถ':j.reason==='private_identifiers'?'รถมีทะเบียนหรือ VIN ส่วนตัวอยู่ ยังไม่สามารถส่งต่อโดยรักษาความเป็นส่วนตัวได้':j.reason==='active_external_access'?'ยังมีสิทธิ์ภายนอกที่ต้องจัดการก่อนส่งต่อ':r.status===409?'ข้อมูลเปลี่ยน คำขอหมดอายุ หรือมีคำขอค้าง กรุณาตรวจสอบอีกครั้ง':r.status===403?'ไม่มีสิทธิ์ดำเนินการ':'ยังไม่สามารถยืนยันผลได้');}
   if(j.status!=='ready')throw Error('ข้อมูลไม่สมบูรณ์');
   if(path==='history'){if(!Array.isArray(j.rows)||j.periodId!==payload.periodId)throw Error('ข้อมูลไม่ตรงช่วงการครอบครอง');setFacts(j.rows.filter((f:Fact)=>['odometer','service'].includes(f.kind)&&!f.superseded));setLoaded(true);}
   else if(payload.action==='list'){if(!Array.isArray(j.transfers))throw Error('ข้อมูลไม่สมบูรณ์');setOffers(j.transfers);}
   else if(payload.action==='preview'){if(!j.snapshot||typeof j.digest!=='string')throw Error('ข้อมูลไม่สมบูรณ์');setPreview({snapshot:j.snapshot,digest:j.digest});}
   else {setUncertain(null);setPreview(null);setMessage(j.state==='COMPLETED'?'รับรถเรียบร้อยแล้ว':'บันทึกคำขอเรียบร้อยแล้ว');return j.state as string;}
  }catch(e){if(!ctrl.signal.aborted)setMessage(e instanceof Error?e.message:'ยังไม่ยืนยันผล');}
  finally{if(!ctrl.signal.aborted){lock.current=false;setBusy(false);}}
 }
 useEffect(()=>{setOffers([]);setVehicle('');setRecipient('');setPreview(null);setFacts([]);setSelected([]);setLoaded(false);setUncertain(null);void run('transfer',{action:'list'});return()=>{abort.current?.abort();lock.current=false;};},[access.token]);
 async function mutate(p:Record<string,unknown>){const state=await run('transfer',p);if(state==='COMPLETED'){onTransferred();return;}if(state)await run('transfer',{action:'list'});}
 const selection=()=>selected.map(f=>({kind:f.kind,id:f.id}));
 const reset=()=>{setFacts([]);setSelected([]);setPreview(null);setLoaded(false);};
 return <section aria-label="ส่งต่อรถ" className="rounded-2xl border border-border bg-surface p-4 space-y-3">
 <h2 className="text-lg font-semibold">ส่งต่อรถ / รับรถ</h2><p className="text-sm">รหัสบัญชีของคุณสำหรับรับรถ</p><p className="break-all text-sm select-all">{access.accountId}</p>
 <Button className="w-full" disabled={busy||!!uncertain} onClick={()=>void run('transfer',{action:'list'})}>ตรวจสอบคำขอ</Button>
 {message&&<p role="status" className="text-sm">{message}</p>}{busy&&<p>กำลังดำเนินการ</p>}
 {uncertain&&<Button disabled={busy} onClick={()=>void mutate(uncertain)}>ตรวจสอบผลด้วยคำขอเดิม</Button>}
 {offers.map(o=><article key={o.id} className="rounded-xl border border-border p-3 space-y-2"><b>{o.direction==='incoming'?'รับรถ':'ส่งต่อรถ'} · {({PENDING:'รอยืนยัน',COMPLETED:'สำเร็จ',CANCELLED:'ยกเลิก',EXPIRED:'หมดอายุ'} as Record<string,string>)[o.state]??o.state}</b>{o.snapshot&&<Disclosure data={o.snapshot}/>}<p className="text-xs">หมดอายุ {date(o.expiresAt)}</p>
 {o.state==='PENDING'&&o.direction==='incoming'&&<Button disabled={busy||!!uncertain} onClick={()=>{if(window.confirm('ยืนยันรับรถและเฉพาะประวัติที่แสดง?'))void mutate({action:'accept',transferId:o.id,digest:o.digest});}}>ยืนยันรับรถ</Button>}
 {o.state==='PENDING'&&o.direction==='outgoing'&&<Button disabled={busy||!!uncertain} onClick={()=>{if(window.confirm('ยกเลิกคำขอส่งต่อรถ?'))void mutate({action:'cancel',transferId:o.id});}}>ยกเลิกคำขอ</Button>}</article>)}
 {owned.length>0&&<div className="space-y-3"><h3 className="font-semibold">ส่งต่อรถของฉัน</h3><p className="text-sm">ส่งต่อผ่าน SmartCarConnect เท่านั้น ผู้รับจะเห็นประวัติที่คุณเลือกภายในรถที่รับมา ไม่ส่งต่อค่าใช้จ่าย รูปหลักฐาน ข้อมูลบัญชี หรือสิทธิ์ครอบครัวเดิม</p>
 <select aria-label="รถที่จะส่งต่อ" className="w-full rounded-xl border border-border bg-surface p-3" value={vehicle} disabled={busy||!!uncertain} onChange={e=>{setVehicle(e.target.value);reset();}}><option value="">เลือกรถ</option>{owned.map(v=><option key={v.id} value={v.id}>{v.title}</option>)}</select>
 <label className="block text-sm">รหัสบัญชีผู้รับ<input className="w-full rounded-xl border border-border bg-surface p-3" value={recipient} maxLength={36} disabled={busy||!!uncertain} onChange={e=>{setRecipient(e.target.value);setPreview(null);}}/></label>
 <Button disabled={busy||!!uncertain||!vehicle} onClick={()=>{const v=owned.find(x=>x.id===vehicle);if(v){reset();void run('history',{periodId:v.periodId,includeExpenses:false});}}}>เลือกประวัติที่จะส่งต่อ</Button>
 {loaded&&<><p className="text-sm">เลือกได้ไม่เกิน 100 รายการ หรือไม่เลือกประวัติเลย</p>{facts.map(f=><label key={f.kind+':'+f.id} className="flex gap-2 items-center border border-border rounded-xl p-2"><input type="checkbox" checked={selected.some(x=>x.id===f.id&&x.kind===f.kind)} disabled={busy||!!uncertain} onChange={e=>{setPreview(null);setSelected(s=>e.target.checked?(s.length<100?[...s,f]:s):s.filter(x=>x.id!==f.id||x.kind!==f.kind));}}/><span className="text-sm">{date(f.when)} · {factLabel(f)}</span></label>)}<Button disabled={busy||!!uncertain||!recipient.trim()} onClick={()=>void run('transfer',{action:'preview',vehicleId:vehicle,recipientCode:recipient.trim(),selection:selection()})}>ตรวจสอบข้อมูลที่จะส่งต่อ</Button></>}
 {preview&&<><Disclosure data={preview.snapshot}/><p className="text-sm">รหัสผู้รับ {recipient.trim()} · คำขอมีอายุ 48 ชั่วโมง</p><Button disabled={busy||!!uncertain} onClick={()=>{if(window.confirm('อนุญาตให้บัญชีผู้รับเห็นข้อมูลที่แสดง และส่งต่อรถเมื่อผู้รับยืนยัน?'))void mutate({action:'offer',vehicleId:vehicle,recipientCode:recipient.trim(),selection:selection(),transferId:crypto.randomUUID(),digest:preview.digest});}}>ส่งคำขอ</Button></>}
 </div>}
 </section>;
}

type Received={id:string;acceptedAt:string;snapshot:Snapshot};
export function ReceivedVehicleHistory({access,vehicleId}:{access:GarageAccess;vehicleId:string}){
 const [records,setRecords]=useState<Received[]|null>(null),[error,setError]=useState(''),[refresh,setRefresh]=useState(0);
 useEffect(()=>{const ctrl=new AbortController();setRecords(null);setError('');
  void(async()=>{try{
   const r=await fetch('/api/lifecycle/transfer',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action:'received',vehicleId}),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error(r.status===403?'ไม่มีสิทธิ์เข้าถึงประวัติรถนี้':'ยังโหลดประวัติที่ได้รับไม่สำเร็จ');
   const j=await r.json();if(j.status!=='ready'||j.vehicleId!==vehicleId||!Array.isArray(j.received))throw Error('ข้อมูลไม่ตรงกับรถที่เลือก');
   if(!ctrl.signal.aborted)setRecords(j.received);
  }catch(e){if(!ctrl.signal.aborted)setError(e instanceof Error?e.message:'ยังโหลดประวัติไม่สำเร็จ');}})();
  return()=>ctrl.abort();
 },[access.token,vehicleId,refresh]);
 return <section aria-label="ประวัติที่ได้รับจากเจ้าของเดิม" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
  <h2 className="font-semibold text-lg">ประวัติที่ได้รับจากเจ้าของเดิม</h2><p className="text-sm text-muted-foreground">เฉพาะประวัติที่เจ้าของเดิมอนุญาตให้ส่งต่อ แยกจากรายการที่คุณบันทึกเอง</p>
  {error&&<p role="alert">{error}</p>}{!records&&!error&&<p role="status">กำลังโหลดประวัติ</p>}{records?.length===0&&<p>ยังไม่มีประวัติที่ได้รับจากเจ้าของเดิม</p>}
  {records?.map(r=><article key={r.id} className="space-y-2"><p className="text-sm">รับรถเมื่อ {date(r.acceptedAt)}</p><Disclosure data={r.snapshot}/></article>)}
  <Button type="button" className="w-full" onClick={()=>setRefresh(n=>n+1)}>อัปเดตประวัติ</Button>
 </section>;
}
