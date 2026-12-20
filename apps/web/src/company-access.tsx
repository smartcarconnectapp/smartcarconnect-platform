import {HandoffOwnerSettings,companyEvidenceChanged,companyEvidenceEnabled} from './vehicle-handoff-owner';
import {useEffect,useRef,useState,type FormEvent} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {useNavigationGuard} from './navigation';

export const companyAccessEnabled=import.meta.env.VITE_SCC_COMPANY_ACCESS_GRANTS_ENABLED==='true';
const caps=[['CAPTURE_REVIEW','ดูหลักฐาน'],['ACCOUNTING_CONFIRM','ยืนยันรายการบัญชี'],['EXPENSE_READ','ดูค่าใช้จ่าย'],['EXPENSE_APPEND','บันทึกค่าใช้จ่าย']] as const;
const evidenceCaps=[['ODOMETER_APPEND','บันทึกเลขไมล์'],['ENERGY_APPEND','บันทึกน้ำมันหรือชาร์จไฟ'],['SERVICE_APPEND','บันทึกงานซ่อมบำรุง'],['DOCUMENT_APPEND','บันทึกภาษีหรือประกัน']] as const;
type Cap=typeof caps[number][0]|typeof evidenceCaps[number][0];
type Grant={invitationId:string;organizationId:string;organizationName:string;vehicleId:string;periodId:string;vehicleName:string;recipientName?:string;accountSuffix?:string;state:'PENDING'|'ACTIVE';endsAt?:string|null};
type Reply={capabilities?:Cap[];items?:Grant[]};
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const field='w-full rounded-xl border border-border bg-surface px-3 py-2 text-sm';
function useCompanyAccess(access:GarageAccess){
 const [busy,setBusy]=useState(false),[error,setError]=useState('');
 const running=useRef<AbortController|null>(null);
 useEffect(()=>()=>{running.current?.abort();running.current=null;},[access.token,access.accountId]);
 useNavigationGuard(busy);
 async function run(payload:Record<string,unknown>):Promise<Reply|null>{
  if(!companyAccessEnabled||running.current)return null;
  const ctrl=new AbortController();running.current=ctrl;setError('');setBusy(true);
  try{
   const r=await fetch('/api/fleet/workspace',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error(r.status===403?'บัญชีนี้ไม่มีสิทธิ์ทำรายการ หรือฟังก์ชันยังไม่เปิด':r.status===409?'คำเชิญหมดอายุ ถูกยกเลิก หรือมีรายการอยู่แล้ว':r.status===400?'กรุณาตรวจสอบข้อมูลอีกครั้ง':'เชื่อมต่อไม่สำเร็จ กรุณาลองใหม่');
   const j=await r.json();if(j.status!=='ready')throw Error('เชื่อมต่อไม่สำเร็จ กรุณาลองใหม่');
   return ctrl.signal.aborted?null:j as Reply;
  }catch(e){if(!ctrl.signal.aborted)setError(e instanceof Error?e.message:'เชื่อมต่อไม่สำเร็จ');return null;}
  finally{if(running.current===ctrl){running.current=null;setBusy(false);}}
 }
 return {run,busy,error};
}
export function CompanyStaffPermissions({access,organizationId,membershipId,memberName}:{access:GarageAccess;organizationId:string;membershipId:string;memberName:string}){
 const {run,busy,error}=useCompanyAccess(access);
 const [selected,setSelected]=useState<Cap[]|null>(null),[notice,setNotice]=useState('');
 const scope={organizationId,membershipId};
 async function load(){setNotice('');setSelected(null);const r=await run({action:'company-staff-read',...scope});if(Array.isArray(r?.capabilities))setSelected(r.capabilities);}
 async function save(e:FormEvent){
  e.preventDefault();if(!selected)return;setNotice('');
  const r=await run({action:'company-staff-set',...scope,capabilities:selected});
  if(Array.isArray(r?.capabilities)){if(companyEvidenceEnabled)window.dispatchEvent(new Event(companyEvidenceChanged));setSelected(r.capabilities);setNotice('บันทึกสิทธิ์พนักงานแล้ว');}
 }
 return <section className="space-y-2" aria-label={'สิทธิ์ทำงานของ '+memberName}>
  {selected===null?<Button type="button" disabled={busy} onClick={()=>void load()}>ตั้งสิทธิ์ทำงาน</Button>:<form className="space-y-2" onSubmit={save}>
   <p className="text-sm">เลือกสิทธิ์สำหรับรถของบริษัท ไม่รวมรถส่วนตัวและสิทธิ์ขับรถ</p>
   <fieldset className="grid gap-2 text-sm" disabled={busy}>{[...caps,...(companyEvidenceEnabled?evidenceCaps:[])].map(([id,label])=><label key={id} className="flex items-center gap-2"><input type="checkbox" checked={selected.includes(id)} onChange={e=>setSelected(e.target.checked?[...selected,id]:selected.filter(x=>x!==id))}/>{label}</label>)}</fieldset>
   <Button type="submit" disabled={busy}>บันทึกสิทธิ์ทำงาน</Button> <Button type="button" disabled={busy} onClick={()=>{setSelected(null);setNotice('');}}>ปิดการตั้งสิทธิ์</Button>
  </form>}
  {notice&&<p role="status">{notice}</p>}{error&&<p role="alert">{error}</p>}
 </section>;
}
function endLabel(endsAt?:string|null){
 const n=endsAt?Date.parse(endsAt):NaN;
 return Number.isFinite(n)?'ถึง '+new Date(n).toLocaleString('th-TH'):'ไม่กำหนดวันหมดอายุ';
}
export function CompanyDriverOwner({access,organizationId,vehicleId,periodId}:{access:GarageAccess;organizationId:string;vehicleId:string;periodId:string}){
 const {run,busy,error}=useCompanyAccess(access);
 const [items,setItems]=useState<Grant[]|null>(null),[recipient,setRecipient]=useState(''),[ends,setEnds]=useState(''),[message,setMessage]=useState('');
 const key=useRef(crypto.randomUUID());
 const scope={organizationId,vehicleId,periodId};
 const endDate=ends?Date.parse(ends):null;
 async function load(){const r=await run({action:'company-driver-list',...scope});if(r&&Array.isArray(r.items))setItems(r.items);}
 useEffect(()=>{setItems(null);setMessage('');void load();},[access.token,access.accountId,organizationId,vehicleId,periodId]);
 async function issue(e:FormEvent){
  e.preventDefault();
  if(!uuid.test(recipient.trim())||(endDate!==null&&!(endDate>Date.now())))return;setMessage('');
  const r=await run({action:'company-driver-issue',...scope,recipientCode:recipient.trim(),invitationId:key.current,endsAt:endDate===null?null:new Date(endDate).toISOString()});
  if(r){setRecipient('');setEnds('');key.current=crypto.randomUUID();setMessage('ส่งคำเชิญขับรถคันนี้แล้ว');await load();}
 }
 async function close(g:Grant){
  if(!window.confirm(g.state==='ACTIVE'?'ถอนสิทธิ์ขับรถคันนี้?':'ยกเลิกคำเชิญขับรถคันนี้?'))return;setMessage('');
  if(await run({action:'company-driver-close',organizationId,invitationId:g.invitationId})){setItems(items=>items?.filter(x=>x.invitationId!==g.invitationId)??null);setMessage('ปิดสิทธิ์หรือคำเชิญคันนี้แล้ว');await load();}
 }
 return <section className="space-y-2 rounded-xl border border-border p-3" aria-label="คำเชิญขับรถคันนี้">
  <h4 className="font-semibold">เชิญคนขับรถคันนี้</h4>
  <p className="text-sm">ผู้รับใช้บัญชีเดิมและต้องตอบรับรถคันนี้เอง ไม่กระทบสิทธิ์รถคันอื่น</p>
  {companyEvidenceEnabled&&<HandoffOwnerSettings access={access} vehicle={{vehicleId,periodId,companyEvidence:true}}/>}
  {items!==null&&<><form className="space-y-2" onSubmit={issue}>
   <label className="block text-sm">รหัสบัญชีคนขับ<input className={field} value={recipient} maxLength={36} onChange={e=>{setRecipient(e.target.value);key.current=crypto.randomUUID();}} required/></label>
   <label className="block text-sm">วันหมดสิทธิ์ขับรถ (ไม่บังคับ)<input className={field} value={ends} type="datetime-local" onChange={e=>{setEnds(e.target.value);key.current=crypto.randomUUID();}}/></label>
   <Button disabled={busy||!uuid.test(recipient.trim())||(endDate!==null&&!(endDate>Date.now()))} type="submit">ส่งคำเชิญขับรถคันนี้</Button>
  </form>{items.map(g=><article key={g.invitationId} className="space-y-2 rounded-xl border border-border p-2">
   <p className="break-words">{g.recipientName||'บัญชีลงท้าย '+(g.accountSuffix??'')} · {g.state==='ACTIVE'?'ได้รับสิทธิ์':'รอตอบรับ'}</p>
   <p className="text-sm">{endLabel(g.endsAt)}</p>
   {companyEvidenceEnabled&&g.state==='ACTIVE'&&<HandoffOwnerSettings access={access} vehicle={{vehicleId,periodId,companyEvidence:true}} requestId={g.invitationId}/>}
   <Button type="button" disabled={busy} onClick={()=>void close(g)}>{g.state==='ACTIVE'?'ถอนสิทธิ์ขับคันนี้':'ยกเลิกคำเชิญคันนี้'}</Button>
  </article>)}</>}
  <Button type="button" disabled={busy} onClick={()=>void load()}>ตรวจคำเชิญขับรถล่าสุด</Button>
  {busy&&items===null&&<p role="status">กำลังโหลดคำเชิญ</p>}{message&&<p role="status">{message}</p>}{error&&<p role="alert">{error}</p>}
 </section>;
}
export function CompanyDriverInbox({access,onChanged}:{access:GarageAccess;onChanged?:()=>void}){
 const {run,busy,error}=useCompanyAccess(access);
 const [items,setItems]=useState<Grant[]|null>(null),[notice,setNotice]=useState('');
 async function load(){const r=await run({action:'company-driver-mine'});if(Array.isArray(r?.items))setItems(r.items);}
 useEffect(()=>{setItems(null);setNotice('');void load();},[access.token,access.accountId]);
 async function respond(g:Grant,accept:boolean){
  if(!accept&&!window.confirm(g.state==='ACTIVE'?'ยกเลิกสิทธิ์ขับของคุณสำหรับรถคันนี้?':'ปฏิเสธคำเชิญสำหรับรถคันนี้?'))return;setNotice('');
  const r=await run({action:accept?'company-driver-accept':'company-driver-close',organizationId:g.organizationId,invitationId:g.invitationId});
  if(r){
   setItems(old=>old===null?null:accept?old.map(x=>x.invitationId===g.invitationId?{...x,state:'ACTIVE'}:x):old.filter(x=>x.invitationId!==g.invitationId));
   setNotice(accept?'ตอบรับสิทธิ์ขับรถคันนี้แล้ว':'ปิดสิทธิ์หรือคำเชิญรถคันนี้แล้ว');
   await load();if(companyEvidenceEnabled)window.dispatchEvent(new Event(companyEvidenceChanged));onChanged?.();
  }
 }
 return <section className="space-y-2 rounded-xl border border-border p-3" aria-label="คำเชิญและสิทธิ์ขับรถ">
  <h3 className="font-semibold">คำเชิญและสิทธิ์ขับรถ</h3>
  {items?.length===0&&<p className="text-sm">ยังไม่มีคำเชิญหรือสิทธิ์ขับรถบริษัท</p>}
  {items?.map(g=><article key={g.invitationId} className="space-y-2 rounded-xl border border-border p-2">
   <p className="break-words font-medium">{g.vehicleName}</p><p className="break-words text-sm">{g.organizationName} · {endLabel(g.endsAt)}</p>
   {g.state==='PENDING'?<Button type="button" disabled={busy} onClick={()=>void respond(g,true)}>ตอบรับสิทธิ์ขับคันนี้</Button>:<p className="text-sm">ตอบรับสิทธิ์ขับรถแล้ว</p>}
   <Button type="button" disabled={busy} onClick={()=>void respond(g,false)}>{g.state==='PENDING'?'ปฏิเสธคำเชิญคันนี้':'ยกเลิกสิทธิ์ขับของฉัน'}</Button>
  </article>)}
  <Button type="button" disabled={busy} onClick={()=>void load()}>ตรวจสิทธิ์ขับรถล่าสุด</Button>
  {busy&&items===null&&<p role="status">กำลังตรวจคำเชิญ</p>}{notice&&<p role="status">{notice}</p>}{error&&<p role="alert">{error}</p>}
 </section>;
}
