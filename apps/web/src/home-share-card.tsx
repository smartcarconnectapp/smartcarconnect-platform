import {useCallback,useEffect,useRef,useState,type ReactNode} from 'react';
import {checkSmartCarAndroidApp} from './android-install-detection';
import {nativeHomeShareIntentLink,personalPhoneLink,personalGuestPhoneLink,companyDriverPhoneLink} from './personal-phone-link';
import {ConnectPersonalPhone} from './personal-device-enrollment';
import {releasePhoneOrigin} from './device-enrollment-link';
type Scope={kind:'PERSONAL'|'PERSONAL_GUEST'|'COMPANY';vehicleId:string;periodId:string;scopeId:string};
type Status={recipient:string;deviceId:string|null;audienceOwnerId:string|null;sharingState:'sharing'|'stopped'|'unavailable'};
const valid=(v:unknown):v is string=>typeof v==='string'&&v.length===36&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const btn='inline-flex min-h-11 items-center rounded-lg border border-border px-3 py-2 text-sm font-semibold text-action-ink';
export const homeShareEnabled=()=>import.meta.env.VITE_SCC_HOME_SHARE_ENABLED==='true'&&location.origin===releasePhoneOrigin&&/Android/i.test(navigator.userAgent);

type Props={scope:Scope;vehicleName:string;token:string;accountId:string;download:ReactNode;offlineStopLink:string|null};
class ShareContextDenied extends Error {}
export function HomeShareCard(props:Props){
 const {scope,accountId}=props;
 // Last confirmed state belongs to one exact account and admitted vehicle scope.
 return <ScopedHomeShareCard key={JSON.stringify([accountId,scope.kind,scope.vehicleId,scope.periodId,scope.scopeId])} {...props}/>;
}
function ScopedHomeShareCard({scope,vehicleName,token,accountId,download,offlineStopLink}:Props){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const [receipt,setReceipt]=useState<{token:string;status:Status}|null>(null),[online,setOnline]=useState(navigator.onLine);
 const [unavailable,setUnavailable]=useState(false),[pending,setPending]=useState<'start'|'stop'|null>(null);
 const [setup,setSetup]=useState<'install'|'pair'|'unknown'|null>(null),[href,setHref]=useState<string|null>(null),[message,setMessage]=useState('');
 const [disclose,setDisclose]=useState(false);
 const [manualStop,setManualStop]=useState<string|null>(null);
 useEffect(()=>{
  setManualStop(null);
  if(pending!=='stop'||!href)return;
  // Keep the original signed hand-off. A repeat tap must not issue a replacement command.
  const t=window.setTimeout(()=>setManualStop(href),2200);
  return ()=>window.clearTimeout(t);
 },[pending,href]);
 const currentToken=useRef(token);currentToken.current=token;
 const status=receipt?.token===token?receipt.status:null;
 const approvedRecipient=useRef<string|null>(null);
 const recipientKey=JSON.stringify([accountId,kind,vehicleId,periodId,scopeId,status?.audienceOwnerId,status?.recipient]);
 const needsDisclosure=kind!=='PERSONAL';
 function acknowledged(){
  if(approvedRecipient.current===recipientKey)return true;
  try{return localStorage.getItem('scc:home-share:recipient:'+scopeId)===recipientKey;}catch{return false;}
 }
 function acknowledge(){
  approvedRecipient.current=recipientKey;
  try{localStorage.setItem('scc:home-share:recipient:'+scopeId,recipientKey);}catch{/* session-only fallback */}
  setDisclose(false);void change(true);
 }
 const poll=useRef<AbortController|null>(null),gesture=useRef<AbortController|null>(null);
 const post=useCallback(async (action:string,params:object,c:AbortController)=>{
  const r=await fetch('/api/b09/home-share/'+action,{method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)]),body:JSON.stringify({kind,vehicleId,periodId,scopeId,...params})});
  if(!r.ok){if(r.status>=400&&r.status<500&&r.status!==408&&r.status!==429)throw new ShareContextDenied();throw Error();}return r.json();
 },[token,kind,vehicleId,periodId,scopeId]);
 const refresh=useCallback(async ()=>{
  if(poll.current||!navigator.onLine||document.visibilityState!=='visible')return;
  const c=new AbortController();poll.current=c;
  try{
   const x=await post('context',{},c);
   if(x?.status!=='ready'||typeof x.recipient!=='string'||(x.deviceId!==null&&!valid(x.deviceId))||
      (kind==='PERSONAL_GUEST'?!valid(x.audienceOwnerId):x.audienceOwnerId!==null)||
      !['sharing','stopped','unavailable'].includes(x.sharingState))throw new ShareContextDenied();
   if(!c.signal.aborted&&currentToken.current===token){setReceipt({token,status:x});setUnavailable(false);setMessage(previous=>previous==='ยังตรวจสอบสิทธิ์แชร์ไม่ได้'?'':previous);}
  }catch(e){if(!c.signal.aborted&&currentToken.current===token){setUnavailable(true);if(e instanceof ShareContextDenied){gesture.current?.abort();gesture.current=null;setReceipt(null);setPending(null);setHref(null);setSetup(null);setDisclose(false);setMessage('ยังตรวจสอบสิทธิ์แชร์ไม่ได้');}}}
  finally{if(poll.current===c)poll.current=null;}
 },[post,kind,token]);
 useEffect(()=>{
  const sync=()=>{setOnline(navigator.onLine);if(!navigator.onLine){poll.current?.abort();poll.current=null;setUnavailable(true);}else void refresh();};sync();
  const timer=window.setInterval(sync,pending?2000:15000);
  window.addEventListener('online',sync);window.addEventListener('offline',sync);window.addEventListener('pageshow',sync);document.addEventListener('visibilitychange',sync);
  return()=>{poll.current?.abort();poll.current=null;window.clearInterval(timer);window.removeEventListener('online',sync);window.removeEventListener('offline',sync);
   window.removeEventListener('pageshow',sync);document.removeEventListener('visibilitychange',sync);};
 },[refresh,pending]);
 useEffect(()=>{
  setPending(null);setHref(null);setSetup(null);setDisclose(false);setMessage('');
  return()=>{gesture.current?.abort();gesture.current=null;};
 },[token]);
 useEffect(()=>{
  if(!pending)return;
  if(online&&!unavailable&&status?.sharingState===(pending==='start'?'sharing':'stopped')){setPending(null);setHref(null);setMessage('');return;}
  const t=window.setTimeout(()=>{setPending(null);setHref(null);if(pending==='start')setSetup('unknown');setMessage(pending==='stop'?'ยังยืนยันการหยุดไม่ได้ ตรวจที่แถบแจ้งเตือนของโทรศัพท์':'ยังไม่ได้รับการยืนยันจากโทรศัพท์');},26_000);
  return()=>window.clearTimeout(t);
 },[pending,status?.sharingState,online,unavailable]);
 async function change(confirmedRecipient=false){
  if(!status||pending||gesture.current||!online||unavailable||(status.deviceId&&status.sharingState==='unavailable'))return;
  const action=status.sharingState==='sharing'?'stop':'start';
  if(action==='start'&&needsDisclosure&&!confirmedRecipient&&!acknowledged()){setDisclose(true);return;}
  const c=new AbortController();gesture.current=c;setSetup(null);setHref(null);setMessage('');
  try{
   if(action==='start'){
    const checked=await checkSmartCarAndroidApp(navigator,import.meta.env.VITE_SCC_HOME_SHARE_ANDROID_ASSOCIATION_VERIFIED==='true');
    if(c.signal.aborted||currentToken.current!==token||gesture.current!==c)return;
    if(checked.status==='missing'||!status.deviceId){setSetup(checked.status==='missing'?'install':checked.status==='unknown'?'unknown':'pair');return;}
   }
   if(!status.deviceId)return;
   setPending(action);
   const x=await post('issue',{action,deviceId:status.deviceId,audienceOwnerId:status.audienceOwnerId,consent:action==='start'},c);
   if(c.signal.aborted||currentToken.current!==token||gesture.current!==c)return;
   const link=x?.status==='ready'?nativeHomeShareIntentLink(x.requestId,navigator.userAgent):null;if(!link)throw Error();
   setHref(link);try{location.assign(link);}catch{/* Keep the explicit tap fallback on this same card. */}
  }catch(e){if(!c.signal.aborted&&currentToken.current===token&&gesture.current===c){setPending(null);setHref(null);setUnavailable(true);if(e instanceof ShareContextDenied){setReceipt(null);setSetup(null);setDisclose(false);}setMessage('ยังยืนยันคำสั่งไม่ได้ ให้ตรวจสถานะแชร์ก่อนลองใหม่เมื่อจอดรถอย่างปลอดภัย');}}
  finally{if(gesture.current===c)gesture.current=null;}
 }
 const on=status?.sharingState==='sharing';
 const unknown=!online||unavailable||!status||status.sharingState==='unavailable';
 const expectedStop=kind==='PERSONAL'?personalPhoneLink(scope,'stop'):kind==='PERSONAL_GUEST'?personalGuestPhoneLink(scope,'stop'):companyDriverPhoneLink(scope,'stop');
 const canLocalStop=unknown&&on&&!!status?.deviceId&&!!expectedStop&&offlineStopLink===expectedStop;
 const statusText=unknown?(!online||unavailable?(on?'ตรวจสถานะล่าสุดไม่ได้ · ครั้งล่าสุดกำลังแชร์':'ตรวจสถานะล่าสุดไม่ได้'):!status?'กำลังตรวจสอบสิทธิ์แชร์':'ยังระบุโทรศัพท์หรือรอบแชร์ไม่ได้'):pending==='stop'?'กำลังหยุดแชร์ รอโทรศัพท์ยืนยัน':pending?'รอโทรศัพท์ยืนยัน':on?'กำลังแชร์ตำแหน่ง':'ไม่ได้แชร์ตำแหน่ง';
 const handoff=pending==='stop'&&on&&!unknown&&href&&manualStop===href?href:null;
 const fallback=canLocalStop?expectedStop:handoff;
 return <div className="relative z-10 shrink-0 self-start" role="group" aria-label={'จัดการแชร์ '+vehicleName}>
  {fallback?<a className={btn} href={fallback} rel="noreferrer" referrerPolicy="no-referrer">
   {canLocalStop?'หยุดแชร์บนเครื่อง':'เปิดแอปเพื่อหยุดแชร์'}
  </a>:(
  <button type="button" role="switch" aria-label={'แชร์ตำแหน่ง '+vehicleName} aria-checked={on} aria-description={statusText} className="inline-flex min-h-11 items-center gap-1 rounded-lg px-1 text-xs font-semibold text-action-ink disabled:opacity-70 focus-visible:outline-2 focus-visible:outline-offset-2"
   disabled={!status||!online||unavailable||pending!==null||(status.deviceId!==null&&status.sharingState==='unavailable')} onClick={()=>void change()}>
   <span>{pending==='stop'?'กำลังหยุด…':on&&!unknown?'หยุดแชร์':'แชร์'}</span>
   <span aria-hidden="true" className={'flex h-4 w-8 shrink-0 items-center rounded-full p-0.5 '+(unknown?'justify-start bg-slate-400':on?'justify-end bg-emerald-700':'justify-start bg-slate-500')}><span className="h-3 w-3 rounded-full bg-white"/></span>
  </button>
  )}
  {(unknown||pending)&&<p role="status" className="max-w-40 text-xs text-muted-foreground break-words">{canLocalStop?'ครั้งล่าสุดกำลังแชร์ · ยังยืนยันผลหยุดกับระบบไม่ได้':handoff?'หากแอปไม่เปิด ให้แตะอีกครั้ง':statusText}</p>}
  {online&&unavailable&&!pending&&!canLocalStop&&<button type="button" className="block min-h-11 text-left text-xs font-semibold text-action-ink underline" onClick={()=>void refresh()}>ตรวจสถานะแชร์อีกครั้ง</button>}
  {!canLocalStop&&pending!=='stop'&&((!on&&(disclose||setup||href))||message)&&<div className="absolute right-0 top-full z-20 mt-1 grid w-52 max-w-[calc(100vw-2rem)] gap-2 rounded-xl border border-border bg-surface p-3 shadow-lg">
  {!on&&disclose&&online&&!unavailable&&status&&<><p className="text-sm">แชร์ตำแหน่งรถคันนี้ให้ {status.recipient} เมื่อกดเปิด</p>
   <button type="button" className={btn} onClick={acknowledge}>ยืนยันและแชร์</button>
   <button type="button" className={btn} onClick={()=>setDisclose(false)}>ยกเลิก</button></>}
  {!on&&href&&!unknown&&<a className={btn} href={href} rel="noreferrer" referrerPolicy="no-referrer">เปิด SmartCarConnect บน Android</a>}
  {!on&&(setup==='pair'||setup==='unknown')&&<ConnectPersonalPhone scope={scope} accountId={accountId}/>}
  {!on&&(setup==='install'||setup==='unknown')&&download}
  {message&&<p role="alert" className="text-sm">{message}</p>}
  {(!disclose||!online||unavailable)&&<button type="button" className="min-h-11 text-sm text-action-ink" onClick={()=>{setMessage('');setSetup(null);setHref(null);setDisclose(false);}}>ปิด</button>}
  </div>}
  {!unknown&&!pending&&<p role="status" className="sr-only">{statusText}</p>}
 </div>;
}
