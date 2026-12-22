import {AccountantInviteOwner} from './accountant-invitation';
import {HandoffOwnerSettings,evidencePermissionsEnabled} from './vehicle-handoff-owner';
import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {assignedVehicleRefresh} from './owner-android-download';
import {useNavigationGuard} from './navigation';

export const driverLinksEnabled=import.meta.env.VITE_SCC_DRIVER_INVITATION_LINKS_ENABLED==='true';
export const companyDriverLinksEnabled=driverLinksEnabled&&import.meta.env.VITE_SCC_COMPANY_DRIVER_LINKS_ENABLED==='true';
export const companyDriverGrantChanged='scc:company-driver-grant-changed';
const tokenPattern=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const storageKey='scc.driver-invite.v1';
const hashPrefix='#scc-drive-invite=';
let pendingToken:string|null=null;
if(driverLinksEnabled&&window.location.pathname==='/'&&window.location.hash.startsWith(hashPrefix)){
 const token=window.location.hash.slice(hashPrefix.length);
 history.replaceState(history.state,'',window.location.pathname+window.location.search);
 if(tokenPattern.test(token)){
  pendingToken=token.toLowerCase();
  try{sessionStorage.setItem(storageKey,JSON.stringify({token:pendingToken,until:Date.now()+86400000}));}catch{/* browser may disallow storage */}
 }
} else if(driverLinksEnabled&&window.location.pathname==='/'){
 try{const saved=JSON.parse(sessionStorage.getItem(storageKey)??'null');if(saved?.until>Date.now()&&tokenPattern.test(saved.token))pendingToken=saved.token;}catch{/* malformed or unavailable storage */}
}
export const driverAccountLabel=(value?:string|null)=>{const name=value?.trim();return !name||/^\?+\s*SmartCarConnect$/i.test(name)||/^\?+$/.test(name)?'บัญชี SmartCarConnect':name;};
const label='rounded-xl border border-border bg-surface px-3 py-2';
type Scope={vehicleId:string;periodId:string};
type Request={requestId:string;name:string;suffix:string;state:'pending'|'approved';days?:number|null};
type Reply={open?:boolean;direct?:boolean;directEnabled?:boolean;openDirect?:boolean;requests?:Request[];token?:string;state?:'new'|'pending'|'approved';days?:number|null;invitationId?:string;vehicleId?:string;periodId?:string;endsAt?:string|null};
class LinkError extends Error{constructor(readonly status:number){super(status===403?'ลิงก์ไม่พร้อมใช้งาน หรือบัญชีนี้ไม่มีสิทธิ์':status===409?'มีรายการเดิมที่ยังใช้งานอยู่ กรุณาตรวจสอบอีกครั้ง':'เชื่อมต่อไม่สำเร็จ กรุณาลองอีกครั้ง');}}
async function send(access:GarageAccess,body:Record<string,unknown>,signal:AbortSignal){
 const r=await fetch('/api/vehicles/driver-invitation-links',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+access.token},body:JSON.stringify(body),cache:'no-store',signal});
 if(!r.ok)throw new LinkError(r.status);
 const j=await r.json();if(j.status!=='ready')throw new LinkError(503);
 return j as Reply;
}
export function DriverInvitationOwner({access,vehicle,company=false}:{access:GarageAccess;vehicle:Scope;company?:boolean}){
 const [result,setResult]=useState<Reply|null>(null),[url,setUrl]=useState(''),[days,setDays]=useState('1'),[message,setMessage]=useState(''),[error,setError]=useState(''),[busy,setBusy]=useState(false);
 const op=useRef<AbortController|null>(null);useNavigationGuard(busy);
 async function run(action='link-list',extra:Record<string,unknown>={}){
  if(op.current)return;const c=new AbortController();op.current=c;setBusy(true);setMessage('');setError('');
  try{
   const data=await send(access,{action,...vehicle,...extra},c.signal);
   if(c.signal.aborted)return;
   if(action==='link-create'&&data.token){setUrl(window.location.origin+'/'+hashPrefix+data.token);setMessage('ลิงก์พร้อมแชร์');}
   if(action==='link-close'||action==='link-approve')setUrl('');
   if(action==='link-approve')setMessage('ยืนยันสิทธิ์คนขับแล้ว');
   if(action==='link-revoke')setMessage('ยกเลิกสิทธิ์คนขับแล้ว');
   const status=action==='link-list'?data:await send(access,{action:'link-list',...vehicle},c.signal);
   if(!c.signal.aborted){setResult(status);if(!status.open)setUrl('');if(company&&(action==='link-approve'||(action==='link-list'&&result!==null)))window.dispatchEvent(new Event(companyDriverGrantChanged));}
  }catch(e){if(!c.signal.aborted){if(e instanceof LinkError&&e.status===403){setResult(null);setUrl('');}else setError(e instanceof Error?e.message:'เชื่อมต่อไม่สำเร็จ');}}
  finally{if(op.current===c){op.current=null;setBusy(false);}}
 }
 useEffect(()=>{setResult(null);setUrl('');if(driverLinksEnabled)void run();return()=>{const c=op.current;op.current=null;c?.abort();};},[access.token,vehicle.vehicleId,vehicle.periodId]);
 async function share(){
  try{if(navigator.share){await navigator.share({title:'คำเชิญเป็นคนขับรถ SmartCarConnect',url});return;}await navigator.clipboard.writeText(url);setMessage('คัดลอกลิงก์แล้ว ส่งทาง LINE ได้เลย');}
  catch(e){if(!(e instanceof DOMException&&e.name==='AbortError'))setMessage('เลือกและคัดลอกลิงก์จากช่องด้านล่างได้เลย');}
 }
 if(!driverLinksEnabled||(company&&!companyDriverLinksEnabled)||(!result&&!error))return null;
 return <section className="space-y-2 rounded-xl border border-border bg-surface p-3" aria-label="เชิญคนขับ">
  <h3 className="font-semibold">เชิญคนขับ</h3>
  {result&&!result.open&&<form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();void run('link-create',{days:days==='no-expiry'?null:Number(days)});}}>
   <label className="grid gap-1 text-sm">ให้สิทธิ์ขับรถหลังยืนยัน<select className={label} value={days} onChange={e=>setDays(e.target.value)}>{[1,3,7,14,30].map(d=><option key={d} value={d}>{d} วัน</option>)}<option value="no-expiry">ไม่กำหนดวันหมดอายุ</option></select></label>
   <Button type="submit" disabled={busy}>สร้างลิงก์คำเชิญ</Button>
   {result.directEnabled&&<p className="w-full text-xs text-muted-foreground">ส่งลิงก์ให้คนที่ต้องการเชิญเท่านั้น ผู้รับคนแรกที่ยืนยันจะได้รับสิทธิ์ทันที</p>}
  </form>}
  {result?.open&&<><p className="text-sm">{result.openDirect?'ลิงก์ใช้ได้ 1 บัญชี ภายใน 24 ชม. ผู้รับยืนยันแล้วได้รับสิทธิ์ทันที':'ลิงก์เดิมรับคำขอได้ 24 ชม. และให้สิทธิ์ได้หนึ่งบัญชีเมื่อคุณยืนยัน'}</p>
   {url&&<><Button type="button" onClick={()=>void share()}>แชร์ลิงก์</Button><input className={label+' w-full'} aria-label="ลิงก์สำหรับแชร์" value={url} readOnly onFocus={e=>e.target.select()}/></>}
   <Button type="button" disabled={busy} onClick={()=>{if(window.confirm('ปิดลิงก์และยกเลิกคำขอที่ยังไม่อนุมัติ?'))void run('link-close');}}>ปิดลิงก์</Button>
  </>}
  {result&&!company&&<><HandoffOwnerSettings access={access} vehicle={vehicle}/>{evidencePermissionsEnabled&&<AccountantInviteOwner access={access} vehicle={vehicle}/>}</>}
  {result?.requests?.filter(r=>!company||r.state==='pending').map(r=><article key={r.requestId} className="space-y-2 rounded-xl border border-border p-2">
   <p className="break-words">{driverAccountLabel(r.name)} · บัญชีลงท้าย {r.suffix}</p><p className="text-sm">{r.days===null?'ไม่กำหนดวันหมดอายุ':r.days===undefined?'':r.days+' วัน'}</p>
   {r.state==='pending'?<Button type="button" disabled={busy} onClick={()=>{if(window.confirm('ยืนยันว่าเป็นพนักงานที่คุณส่งลิงก์ให้? หากไม่แน่ใจ ให้ตรวจสอบรหัสบัญชี 8 ตัวท้ายกับพนักงานก่อน'))void run('link-approve',{requestId:r.requestId});}}>ยืนยันคนขับ</Button>
   :<Button type="button" disabled={busy} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์ขับรถของบัญชีนี้?'))void run('link-revoke',{requestId:r.requestId});}}>ยกเลิกสิทธิ์</Button>}
   {r.state==='approved'&&<HandoffOwnerSettings access={access} vehicle={vehicle} requestId={r.requestId}/>}
  </article>)}
  <Button type="button" disabled={busy} onClick={()=>void run()}>ตรวจคำขอล่าสุด</Button>
  {message&&<p role="status">{message}</p>}{error&&<p role="alert">{error}</p>}
 </section>;
}
export function DriverInvitationEntry({access}:{access:GarageAccess|null}){
 const [token,setToken]=useState(pendingToken),[data,setData]=useState<Reply|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState('');
 const op=useRef<AbortController|null>(null);
 function dismiss(){op.current?.abort();op.current=null;pendingToken=null;setToken(null);setData(null);setError('');try{sessionStorage.removeItem(storageKey);}catch{/* unavailable storage */}}
 async function run(action='link-preview'){
  if(!access||!token||op.current)return;
  const c=new AbortController();op.current=c;setBusy(true);setError('');
    try{
   const r=await send(access,{action,token},c.signal);
   if(!c.signal.aborted){
    if(r.state==='approved'){
     setBusy(false);
     dismiss();
     window.dispatchEvent(new Event(assignedVehicleRefresh));window.dispatchEvent(new Event(companyDriverGrantChanged));
    }else setData(r);
   }
  }
  catch(e){if(!c.signal.aborted){setData(null);setError(e instanceof Error?e.message:'เชื่อมต่อไม่สำเร็จ');}}
  finally{if(op.current===c){op.current=null;setBusy(false);}}
 }
 useEffect(()=>{setData(null);setError('');setBusy(false);if(token&&access)void run();return()=>{const c=op.current;op.current=null;c?.abort();};},[token,access?.token,access?.accountId]);
 if(!driverLinksEnabled||!token)return null;
 return <section className="space-y-2 rounded-xl border border-border bg-surface p-4" aria-label="คำเชิญขับรถ">
  <h2 className="font-semibold">คำเชิญขับรถ</h2>
  {!access&&<p>ลงชื่อเข้าใช้ SmartCarConnect ด้วยบัญชีของคุณเพื่อเปิดคำเชิญ ถ้าล็อกอินใน LINE ไม่ได้ ให้เปิดลิงก์นี้ใน Chrome หรือ Safari</p>}
  {access&&!data&&busy&&<p role="status">กำลังตรวจคำเชิญ</p>}
  {access&&data?.state==='new'&&<><p>คุณได้รับคำเชิญให้ขับรถ{data.days===null?'แบบไม่กำหนดวันหมดอายุ':' '+data.days+' วัน'} {data.direct?'กดยืนยันเพื่อรับสิทธิ์ขับรถ':'กดยืนยันเพื่อให้เจ้าของรถตรวจสอบบัญชีของคุณ'} การยืนยันจะไม่เปิดแชร์ตำแหน่ง</p><Button type="button" disabled={busy} onClick={()=>void run('link-request')}>ยืนยันรับคำเชิญ</Button></>}
  {access&&data?.state==='pending'&&<><p role="status">ยืนยันรับคำเชิญแล้ว รอเจ้าของรถยืนยันสิทธิ์ · บัญชีของคุณลงท้าย {access.accountId.slice(-8)}</p><Button type="button" disabled={busy} onClick={()=>void run()}>ตรวจสถานะ</Button></>}
  {error&&<><p role="alert">{error}</p><Button type="button" disabled={busy} onClick={()=>void run()}>ลองใหม่</Button></>}
  <Button type="button" disabled={busy} onClick={dismiss}>ปิดคำเชิญ</Button>
 </section>;
}
