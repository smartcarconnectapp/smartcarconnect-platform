import {useCallback,useEffect,useRef,useState,type ReactNode} from 'react';
import {checkSmartCarAndroidApp} from './android-install-detection';
import {homeShareRequestLink} from './personal-phone-link';
import {ConnectPersonalPhone} from './personal-device-enrollment';
import {releasePhoneOrigin} from './device-enrollment-link';
type Scope={kind:'PERSONAL'|'PERSONAL_GUEST'|'COMPANY';vehicleId:string;periodId:string;scopeId:string};
type Status={recipient:string;deviceId:string|null;audienceOwnerId:string|null;sharingState:'sharing'|'stopped'|'unavailable'};
const valid=(v:unknown):v is string=>typeof v==='string'&&v.length===36&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const btn='inline-flex min-h-11 items-center rounded-lg border border-border px-3 py-2 text-sm font-semibold text-action-ink';
export const homeShareEnabled=()=>import.meta.env.VITE_SCC_HOME_SHARE_ENABLED==='true'&&location.origin===releasePhoneOrigin&&/Android/i.test(navigator.userAgent);

export function HomeShareCard({scope,vehicleName,token,accountId,download,offlineStopLink}:{scope:Scope;vehicleName:string;token:string;accountId:string;download:ReactNode;offlineStopLink:string|null}){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const [status,setStatus]=useState<Status|null>(null),[online,setOnline]=useState(navigator.onLine);
 const [unavailable,setUnavailable]=useState(false),[pending,setPending]=useState<'start'|'stop'|null>(null);
 const [setup,setSetup]=useState<'install'|'pair'|'unknown'|null>(null),[href,setHref]=useState<string|null>(null),[message,setMessage]=useState('');
 const poll=useRef<AbortController|null>(null),gesture=useRef<AbortController|null>(null);
 const post=useCallback(async (action:string,params:object,c:AbortController)=>{
  const r=await fetch('/api/b09/home-share/'+action,{method:'POST',cache:'no-store',redirect:'error',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    signal:AbortSignal.any([c.signal,AbortSignal.timeout(8000)]),body:JSON.stringify({kind,vehicleId,periodId,scopeId,...params})});
  if(!r.ok)throw Error();return r.json();
 },[token,kind,vehicleId,periodId,scopeId]);
 const refresh=useCallback(async ()=>{
  if(poll.current||!navigator.onLine||document.visibilityState!=='visible')return;
  const c=new AbortController();poll.current=c;
  try{
   const x=await post('context',{},c);
   if(x?.status!=='ready'||typeof x.recipient!=='string'||(x.deviceId!==null&&!valid(x.deviceId))||
      (kind==='PERSONAL_GUEST'?!valid(x.audienceOwnerId):x.audienceOwnerId!==null)||
      !['sharing','stopped','unavailable'].includes(x.sharingState))throw Error();
   if(!c.signal.aborted){setStatus(x);setUnavailable(false);}
  }catch{if(!c.signal.aborted)setUnavailable(true);}
  finally{if(poll.current===c)poll.current=null;}
 },[post,kind]);
 useEffect(()=>{
  const sync=()=>{setOnline(navigator.onLine);void refresh();};sync();
  const timer=window.setInterval(sync,pending?2000:15000);
  window.addEventListener('online',sync);window.addEventListener('offline',sync);window.addEventListener('pageshow',sync);document.addEventListener('visibilitychange',sync);
  return()=>{poll.current?.abort();poll.current=null;window.clearInterval(timer);window.removeEventListener('online',sync);window.removeEventListener('offline',sync);
   window.removeEventListener('pageshow',sync);document.removeEventListener('visibilitychange',sync);};
 },[refresh,pending]);
 useEffect(()=>()=>gesture.current?.abort(),[]);
 useEffect(()=>{
  if(!pending)return;
  if(status?.sharingState===(pending==='start'?'sharing':'stopped')){setPending(null);setHref(null);setMessage('');return;}
  const t=window.setTimeout(()=>{setPending(null);setHref(null);setMessage('ยังไม่ได้รับการยืนยันจากโทรศัพท์');},26_000);
  return()=>window.clearTimeout(t);
 },[pending,status?.sharingState]);
 async function change(){
  if(!status||pending||gesture.current||!online||unavailable||(status.deviceId&&status.sharingState==='unavailable'))return;
  const action=status.sharingState==='sharing'?'stop':'start';const c=new AbortController();gesture.current=c;setSetup(null);setHref(null);setMessage('');
  try{
   if(action==='start'){
    const checked=await checkSmartCarAndroidApp(navigator,import.meta.env.VITE_SCC_HOME_SHARE_ANDROID_ASSOCIATION_VERIFIED==='true');
    if(c.signal.aborted)return;
    if(checked.status==='missing'||!status.deviceId){setSetup(checked.status==='missing'?'install':checked.status==='unknown'?'unknown':'pair');return;}
   }
   if(!status.deviceId)return;
   setPending(action);
   const x=await post('issue',{action,deviceId:status.deviceId,audienceOwnerId:status.audienceOwnerId,consent:action==='start'},c);
   if(c.signal.aborted)return;
   const link=x?.status==='ready'?homeShareRequestLink(x.requestId):null;if(!link)throw Error();
   setHref(link);location.assign(link);
  }catch{if(!c.signal.aborted){setPending(null);setHref(null);setMessage('ยังส่งคำสั่งไม่ได้ ลองอีกครั้งเมื่อเชื่อมต่อได้');}}
  finally{if(gesture.current===c)gesture.current=null;}
 }
 if(!status)return unavailable?null:<p className="px-3 text-sm" role="status">กำลังตรวจสถานะแชร์ตำแหน่ง</p>;
 const on=status.sharingState==='sharing';
 return <div className="space-y-2 border-t border-border px-3 py-2">
  <p className="text-sm">เมื่อเปิด จะแชร์ตำแหน่งให้ {status.recipient}</p>
  <button type="button" role="switch" aria-label={'แชร์ตำแหน่ง '+vehicleName} aria-checked={on} className={btn+' w-full justify-between gap-3'}
   disabled={!online||unavailable||pending!==null||(status.deviceId!==null&&status.sharingState==='unavailable')} onClick={()=>void change()}>
   <span>{pending==='start'?'กำลังเริ่มแชร์…':pending==='stop'?'กำลังหยุดแชร์…':on?'หยุดแชร์ตำแหน่ง':'เปิดแชร์ตำแหน่ง'}</span>
   <span aria-hidden="true" className={'flex h-6 w-11 shrink-0 items-center rounded-full p-0.5 '+(on?'justify-end bg-emerald-700':'justify-start bg-slate-500')}><span className="h-5 w-5 rounded-full bg-white"/></span>
  </button>
  {href&&<a className={btn} href={href} rel="noreferrer" referrerPolicy="no-referrer">เปิด SmartCarConnect บน Android</a>}
  {!online&&on&&offlineStopLink&&<a className={btn} href={offlineStopLink} rel="noreferrer" referrerPolicy="no-referrer">เปิดแอปเพื่อหยุดบนเครื่อง</a>}
  {(setup==='pair'||setup==='unknown')&&<ConnectPersonalPhone scope={scope} accountId={accountId}/>}
  {(setup==='install'||setup==='unknown')&&download}
  <p role="status" aria-live="polite" className="text-sm text-muted-foreground">{message||(!online||unavailable?'ตรวจสถานะล่าสุดไม่ได้':pending?'รอโทรศัพท์ยืนยัน':on?'กำลังแชร์ตำแหน่ง':status.sharingState==='stopped'?'ไม่ได้แชร์ตำแหน่ง':'ยังระบุโทรศัพท์หรือรอบแชร์ไม่ได้')}</p>
 </div>;
}
