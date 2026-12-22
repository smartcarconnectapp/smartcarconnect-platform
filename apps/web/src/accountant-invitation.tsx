import {useEffect,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {evidencePermissionsEnabled,capabilities} from './vehicle-handoff-owner';

const prefix='#scc-accountant-invite=', key='scc.accountant-invitation';
const tokenPattern=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const fixed=['CAPTURE_REVIEW','ACCOUNTING_CONFIRM'];
const extra=capabilities.filter(([name])=>!['CAPTURE_SUBMIT',...fixed].includes(name));
type Scope={vehicleId:string;periodId:string};
type Member={requestId:string;name:string;suffix:string;state:'pending'|'approved';capabilities:string[]};
type Result={token?:string;open?:boolean;requests?:Member[];state?:'new'|'pending'|'approved'};
let initialToken:string|null=null;
if(evidencePermissionsEnabled&&window.location.pathname==='/'){
 try{
  if(location.hash.startsWith(prefix)){
   const token=location.hash.slice(prefix.length);
   history.replaceState(history.state,'',location.pathname+location.search);
   sessionStorage.removeItem(key);
   if(tokenPattern.test(token)){initialToken=token;sessionStorage.setItem(key,JSON.stringify({token,until:Date.now()+86400000}));}
  }else{
   const saved=JSON.parse(sessionStorage.getItem(key)??'null');
   if(saved?.until>Date.now()&&typeof saved.token==='string'&&tokenPattern.test(saved.token))initialToken=saved.token;
  }
 }catch{/* session storage may be blocked */}
}
class InviteError extends Error{constructor(readonly code:number){super(code===403?'ไม่มีสิทธิ์ หรือลิงก์ไม่พร้อมใช้งาน':code===409?'รายการนี้มีสิทธิ์ที่ตั้งไว้แล้ว หรือคำขอเต็ม':'ดำเนินการไม่ได้ กรุณาลองอีกครั้ง');}}
async function call(access:GarageAccess,action:string,fields:object,signal?:AbortSignal){
 const res=await fetch('/api/vehicles/evidence-permissions',{method:'POST',cache:'no-store',signal,
  headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},
  body:JSON.stringify({action,...fields})});
 if(!res.ok)throw new InviteError(res.status);
 const data=await res.json();if(data.status!=='ready')throw new InviteError(503);
 return data as Result;
}
function MemberPermissions({row,disabled,save}:{row:Member;disabled:boolean;save:(caps:string[])=>void}){
 const [checked,setChecked]=useState(row.capabilities);
 useEffect(()=>{setChecked(row.capabilities);},[row.capabilities]);
 return <details className="text-sm">
  <summary>กำหนดสิทธิ์เพิ่มเติม</summary>
  <p>ตรวจและยืนยันหลักฐานได้อยู่แล้ว ไม่ได้เพิ่มสิทธิ์ขับรถ</p>
  <fieldset className="space-y-1" disabled={disabled}>
   {extra.map(([name,label])=><label key={name} className="flex gap-2">
    <input type="checkbox" checked={checked.includes(name)} onChange={()=>setChecked(v=>v.includes(name)?v.filter(x=>x!==name):[...v,name])}/>{label}
   </label>)}
   <Button type="button" onClick={()=>save([...fixed,...checked.filter(x=>extra.some(([name])=>name===x))])}>บันทึกสิทธิ์</Button>
  </fieldset>
 </details>;
}
export function AccountantInviteOwner({access,vehicle}:{access:GarageAccess;vehicle:Scope}){
 const [result,setResult]=useState<Result|null>(null),[url,setUrl]=useState(''),[busy,setBusy]=useState(false),[notice,setNotice]=useState('');
 useEffect(()=>{
  if(!evidencePermissionsEnabled)return;
  const controller=new AbortController();
  setResult(null);setUrl('');setNotice('');
  call(access,'account-list',vehicle,controller.signal).then(r=>{if(!controller.signal.aborted)setResult(r);})
   .catch(e=>{if(!controller.signal.aborted&&!(e instanceof InviteError&&e.code===403))setNotice('โหลดคำเชิญบัญชีไม่ได้');});
  return()=>controller.abort();
 },[access.token,vehicle.vehicleId,vehicle.periodId]);
 async function run(action:string,fields:object={}){
  if(busy)return;
  setBusy(true);setNotice('');
  try{
   const data=await call(access,action,{...vehicle,...fields});
   if(action==='account-issue'&&data.token)setUrl(location.origin+'/'+prefix+data.token);
   if(action==='account-approve'||action==='account-close')setUrl('');
   setResult(action==='account-list'?data:await call(access,'account-list',vehicle));
   if(action==='account-approve')setNotice('อนุมัติสิทธิ์บัญชีแล้ว');
   if(action==='account-revoke')setNotice('ถอนสิทธิ์บัญชีแล้ว');
   if(action==='account-access-set')setNotice('บันทึกสิทธิ์แล้ว');
  }catch(e){setNotice(e instanceof InviteError?e.message:'ดำเนินการไม่ได้ กรุณาลองอีกครั้ง');}
  finally{setBusy(false);}
 }
 async function share(){
  try{if(navigator.share)await navigator.share({text:'คำเชิญพนักงานบัญชี SmartCarConnect',url});else{await navigator.clipboard.writeText(url);setNotice('คัดลอกลิงก์แล้ว ส่งทาง LINE ได้เลย');}}
  catch(e){if(!(e instanceof DOMException&&e.name==='AbortError'))setNotice('คัดลอกลิงก์จากช่องด้านล่างได้');}
 }
 if(!evidencePermissionsEnabled||(!result&&!notice))return null;
 return <details className="rounded-lg border border-border px-3 py-2"><summary className="cursor-pointer text-sm font-medium">เชิญพนักงานบัญชี</summary><section aria-label="คำเชิญพนักงานบัญชี" className="space-y-2 rounded-xl border border-border bg-surface p-3">
  <h3 className="font-semibold">เชิญพนักงานบัญชี</h3>
  <p className="text-sm">เฉพาะรถคันนี้ ต้องอนุมัติผู้ขอก่อน ไม่เพิ่มสิทธิ์ขับรถ ลิงก์หมดอายุใน 24 ชั่วโมง</p>
  {result&&<Button type="button" disabled={busy} onClick={()=>{if(!result.open||window.confirm('ยกเลิกลิงก์เดิมและสร้างลิงก์ใหม่หรือไม่?'))void run('account-issue');}}>
   {result.open?'สร้างลิงก์ใหม่':'สร้างลิงก์คำเชิญบัญชี'}
  </Button>}
  {result?.open&&<Button type="button" variant="secondary" disabled={busy} onClick={()=>void run('account-close')}>ปิดลิงก์</Button>}
  {url&&<div className="grid gap-2">
    <input className="w-full rounded-xl border border-border p-2" readOnly value={url} aria-label="ลิงก์คำเชิญบัญชี" onFocus={e=>e.currentTarget.select()}/>
    <Button type="button" onClick={()=>void share()}>ส่งลิงก์</Button>
  </div>}
  {result?.requests?.map(row=><div key={row.requestId} className="space-y-2 rounded-xl border border-border p-2">
   <p>{row.name} · ท้ายรหัสบัญชี {row.suffix}</p>
   {row.state==='pending'?<Button type="button" disabled={busy} onClick={()=>{if(window.confirm('อนุมัติบัญชีนี้เฉพาะรถคันนี้หรือไม่?'))void run('account-approve',{requestId:row.requestId});}}>อนุมัติสิทธิ์บัญชี</Button>:
    <><MemberPermissions row={row} disabled={busy} save={permissions=>void run('account-access-set',{requestId:row.requestId,capabilities:permissions})}/>
     <Button type="button" variant="secondary" disabled={busy} onClick={()=>{if(window.confirm('ถอนสิทธิ์บัญชีของคนนี้ในรถคันนี้หรือไม่?'))void run('account-revoke',{requestId:row.requestId});}}>ถอนสิทธิ์บัญชี</Button></>}
  </div>)}
  <Button type="button" variant="secondary" disabled={busy} onClick={()=>void run('account-list')}>รีเฟรชคำขอ</Button>
  {notice&&<p role="status">{notice}</p>}
 </section></details>;
}
export function AccountantInviteEntry({access}:{access:GarageAccess|null}){
 const [token,setToken]=useState(initialToken),[state,setState]=useState<Result['state']>(),[busy,setBusy]=useState(false),[notice,setNotice]=useState('');
 useEffect(()=>{
  if(!access||!token)return;
  const controller=new AbortController();
  setState(undefined);setNotice('');
  call(access,'account-preview',{token},controller.signal).then(r=>{if(!controller.signal.aborted)setState(r.state);})
  .catch(e=>{if(!controller.signal.aborted)setNotice(e instanceof InviteError?e.message:'เปิดคำเชิญไม่ได้');});
  return()=>controller.abort();
 },[access?.token,token]);
 async function run(action:string){
  if(!access||!token||busy)return;
  setBusy(true);setNotice('');
  try{setState((await call(access,action,{token})).state);}
  catch(e){setNotice(e instanceof InviteError?e.message:'ดำเนินการไม่ได้');}
  finally{setBusy(false);}
 }
 function dismiss(){setToken(null);initialToken=null;try{sessionStorage.removeItem(key);}catch{/* no storage */}}
 if(!token)return null;
 return <section aria-label="คำเชิญพนักงานบัญชี" className="space-y-2 rounded-xl border border-border bg-surface p-4">
  <h2 className="font-semibold">คำเชิญพนักงานบัญชี</h2>
  {!access&&<p>เข้าสู่ระบบ SmartCarConnect เพื่อขอสิทธิ์บัญชีในรถคันนี้</p>}
  {state==='new'&&<Button type="button" disabled={busy} onClick={()=>void run('account-request')}>ขอสิทธิ์บัญชี</Button>}
  {state==='pending'&&<><p>รอเจ้าของรถอนุมัติ · ท้ายรหัสบัญชี {access?.accountId.slice(-8)}</p>
   <Button type="button" disabled={busy} onClick={()=>void run('account-preview')}>ตรวจสถานะ</Button></>}
  {state==='approved'&&<p role="status">ได้รับสิทธิ์บัญชีแล้ว คำเชิญนี้ไม่เพิ่มสิทธิ์ขับรถ</p>}
  {notice&&<p role="alert">{notice}</p>}
  <Button type="button" variant="secondary" disabled={busy} onClick={dismiss}>ปิด</Button>
 </section>;
}
