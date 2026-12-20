import {useEffect,useRef,useState} from 'react';
import type {FormEvent} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';

export const companyEvidenceEnabled=import.meta.env.VITE_SCC_COMPANY_ACCESS_GRANTS_ENABLED==='true'&&import.meta.env.VITE_SCC_COMPANY_EVIDENCE_ENABLED==='true';
export const companyEvidenceChanged='scc-company-evidence-changed';
export const evidencePermissionsEnabled=import.meta.env.VITE_SCC_VEHICLE_EVIDENCE_PERMISSIONS_ENABLED==='true';
export const capabilities=[
 ['CAPTURE_SUBMIT','ส่งรูปหลักฐาน'],['CAPTURE_REVIEW','เปิดดูรูปหลักฐานที่รอตรวจ'],
 ['ACCOUNTING_CONFIRM','ยืนยันในฐานะบัญชี'],['ODOMETER_APPEND','บันทึกเลขไมล์'],
 ['ENERGY_APPEND','บันทึกการเติมน้ำมันหรือชาร์จ'],['EXPENSE_READ','ดูค่าใช้จ่าย'],['EXPENSE_APPEND','บันทึกค่าใช้จ่าย'],
 ['SERVICE_APPEND','บันทึกงานซ่อมบำรุง'],['DOCUMENT_APPEND','บันทึกข้อมูลภาษีและประกัน'],['CAPTURE_HISTORY_READ','ดูประวัติการส่งหลักฐาน'],
] as const;
type Mode='SELF'|'ACCOUNTING';
type Scope={vehicleId:string;periodId:string;companyEvidence?:true};
type Props={access:GarageAccess;vehicle:Scope;requestId?:string};
type Settings={capabilities?:string[];mode?:Mode|null;accountantAssigned?:boolean};
async function request(access:GarageAccess,vehicle:Scope,action:string,fields:object,signal:AbortSignal){
 const response=await fetch('/api/vehicles/evidence-permissions',{method:'POST',cache:'no-store',signal,
  headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},
  body:JSON.stringify({action,vehicleId:vehicle.vehicleId,periodId:vehicle.periodId,...(vehicle.companyEvidence?{companyEvidence:true}:{}),...fields})});
 if(!response.ok)throw new Error();
 const payload=await response.json();if(payload.status!=='ready')throw new Error();
 return payload as Settings;
}
function Editor({access,vehicle,requestId}:Props){
 const [settings,setSettings]=useState<Settings|null>(null),[checked,setChecked]=useState<string[]>([]),[mode,setMode]=useState<Mode|null>(null);
 const [busy,setBusy]=useState(false),[status,setStatus]=useState(''),[error,setError]=useState('');
 const submission=useRef<AbortController|null>(null);
 const member=Boolean(requestId);
 useEffect(()=>{
  const c=new AbortController();
  request(access,vehicle,member?'member-read':'policy-read',member?{requestId}:{},c.signal).then(r=>{
   if(!c.signal.aborted){setSettings(r);setChecked(r.capabilities??[]);setMode(r.mode??null);}
  }).catch(()=>{if(!c.signal.aborted)setError('โหลดการตั้งค่าไม่ได้ กรุณาปิดแล้วเปิดใหม่');});
  return()=>c.abort();
 },[access.token,vehicle.vehicleId,vehicle.periodId,requestId,member]);
 useEffect(()=>()=>submission.current?.abort(),[]);
 function toggle(key:string){
  setStatus('');
  setChecked(old=>old.includes(key)?old.filter(k=>k!==key&&(key!=='CAPTURE_REVIEW'||k!=='ACCOUNTING_CONFIRM')):
   [...new Set([...old,key,...(key==='ACCOUNTING_CONFIRM'?['CAPTURE_REVIEW']:[])])]);
 }
 async function save(e:FormEvent){
  e.preventDefault();
  if(submission.current||!settings||(!member&&!mode))return;
  const lifecycle=new AbortController();submission.current=lifecycle;
  setBusy(true);setStatus('');setError('');
  try{
   await request(access,vehicle,member?'member-set':'policy-set',member?{requestId,capabilities:checked}:{mode},lifecycle.signal);
   if(!lifecycle.signal.aborted&&vehicle.companyEvidence)window.dispatchEvent(new Event(companyEvidenceChanged));
   if(!lifecycle.signal.aborted)setStatus('บันทึกแล้ว');
  }catch{if(!lifecycle.signal.aborted)setError('บันทึกไม่ได้ กรุณาลองอีกครั้ง');}
  finally{if(submission.current===lifecycle)submission.current=null;if(!lifecycle.signal.aborted)setBusy(false);}
 }
 if(!settings)return error?<p role="alert">{error}</p>:<p role="status">กำลังโหลด…</p>;
 return <form onSubmit={save} className="space-y-2">
  {member?<fieldset disabled={busy} className="grid gap-2">
   <legend className="text-sm">เลือกสิทธิ์สำหรับคนนี้ในรถคันนี้ ไม่เปลี่ยนสิทธิ์ขับรถเดิม</legend>
   {capabilities.filter(([key])=>!vehicle.companyEvidence||['CAPTURE_SUBMIT','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND'].includes(key)).map(([key,name])=><label key={key} className="flex items-center gap-2 text-sm">
    <input type="checkbox" checked={checked.includes(key)} onChange={()=>toggle(key)}/>{name}
   </label>)}
  </fieldset>:<fieldset disabled={busy} className="space-y-2">
   <label className="grid gap-1 text-sm">ใครยืนยันก่อนลบรูปหลักฐาน
    <select className="rounded-xl border border-border bg-surface p-2" value={mode??''} onChange={e=>{setMode(e.target.value as Mode);setStatus('');}}>
     <option value="" disabled>เลือกวิธียืนยัน</option>
     <option value="SELF">คนขับคนเดียวที่ได้รับสิทธิ์ยืนยันเองได้ ถ้าไม่มีบัญชี</option>
     <option value="ACCOUNTING">ต้องให้บัญชียืนยัน</option>
    </select>
   </label>
   {settings.accountantAssigned&&<p className="text-sm">รถคันนี้มีผู้ยืนยันบัญชีแล้ว ต้องให้บัญชียืนยันก่อนลบรูป</p>}
  </fieldset>}
  <Button type="submit" disabled={busy||(!member&&!mode)}>บันทึก</Button>
  {status&&<p role="status">{status}</p>}{error&&<p role="alert">{error}</p>}
 </form>;
}
function usePilotOwnerAccess(access:GarageAccess,vehicle:Scope){
 const pilot=import.meta.env.VITE_SCC_VEHICLE_EVIDENCE_PILOT_ONLY==='true';
 const scopeKey=access.token+':'+vehicle.vehicleId+':'+vehicle.periodId;
 const [checked,setChecked]=useState('');
 useEffect(()=>{
  if(!pilot||!evidencePermissionsEnabled)return;
  const abort=new AbortController();
  request(access,vehicle,'policy-read',{},abort.signal).then(()=>{if(!abort.signal.aborted)setChecked(scopeKey);})
   .catch(()=>{if(!abort.signal.aborted)setChecked('');});
  return()=>abort.abort();
 },[pilot,scopeKey]);
 return !pilot||checked===scopeKey;
}
export function HandoffOwnerSettings(props:Props){
 const [open,setOpen]=useState(false);
 const pilotAccess=usePilotOwnerAccess(props.access,props.vehicle);
 if(!evidencePermissionsEnabled||!pilotAccess||(props.vehicle.companyEvidence&&!companyEvidenceEnabled))return null;
 return <div className="space-y-2">
  <Button type="button" variant="secondary" aria-expanded={open} onClick={()=>setOpen(v=>!v)}>
   {props.requestId?'สิทธิ์บันทึกและหลักฐาน':'ตั้งค่าการยืนยันหลักฐาน'}
  </Button>
  {open&&<Editor key={props.access.accountId+':'+props.vehicle.periodId+':'+(props.requestId??'policy')} {...props}/>}
 </div>;
}
