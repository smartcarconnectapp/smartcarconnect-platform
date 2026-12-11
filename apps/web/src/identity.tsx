import {useEffect,useRef,useState} from 'react';
import {createClient,type SupabaseClient,type Session} from '@supabase/supabase-js';
import {clearWorkLocation} from './navigation';
import {clearAdminReturn,clearWorkspaceChoice} from './admin-return';
import {Button} from './components/ui/button';
type Provider='google'|'custom:line'|'facebook';
const choices:{id:Provider;name:string}[]=[{id:'google',name:'Google'},{id:'custom:line',name:'LINE'},{id:'facebook',name:'Facebook'}];
type Config={url:string;publishableKey:string;providers:Provider[];manualLinking:boolean};
export type Phase='loading'|'guest'|'verifying'|'verified'|'offline'|'unavailable';
type Connected={client:SupabaseClient;config:Config};
const identityConflictNotice='ไม่สามารถเชื่อมบัญชีได้ เนื่องจากช่องทางนี้เชื่อมกับบัญชี SmartCarConnect อยู่แล้ว กรุณาใช้บัญชีเดิมของช่องทางนั้น หรือลองเชื่อมบัญชีอื่น';
const authFailureNotice='การยืนยันตัวตนไม่สำเร็จ กรุณาลองใหม่';
function callbackNotice(){
 // Read redirect errors before the auth SDK processes the URL. Never display raw provider messages.
 const url=new URL(window.location.href);
 const params=[url.searchParams,new URLSearchParams(url.hash.slice(1))];
 for(const p of params){
  if(p.get('error_code')==='identity_already_exists'||/^Identity is already linked(?: to another user)?$/i.test(p.get('error_description')??''))return identityConflictNotice;
 }
 return params.some(p=>p.has('error')||p.has('error_code')||p.has('error_description'))?authFailureNotice:'';
}
let authPromise:Promise<Connected>|undefined;
function connect(){
 if(!authPromise)authPromise=(async()=>{
  const r=await fetch('/api/identity/config',{cache:'no-store'});
  if(!r.ok)throw new Error('unconfigured');
  const c=await r.json() as Config;
  if(c.url!=='https://dlgqnjsyseshrsetdvte.supabase.co'||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(c.publishableKey)||!Array.isArray(c.providers)||!c.providers.every(p=>choices.some(x=>x.id===p)))throw new Error('invalid config');
  return {config:c,client:createClient(c.url,c.publishableKey,{auth:{flowType:'pkce',persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}})};
 })().catch(e=>{authPromise=undefined;throw e;});
 return authPromise;
}
export type GarageAccess={accountId:string;token:string};
export function IdentityPanel({profileOpen=false,adminMode=false,onGarageAccess,onPhaseChange}:{profileOpen?:boolean;adminMode?:boolean;onGarageAccess?:(access:GarageAccess|null)=>void;onPhaseChange?:(phase:Phase)=>void}){
 const [phase,setPhaseState]=useState<Phase>('loading'),[config,setConfig]=useState<Config|null>(null),[linked,setLinked]=useState<Provider[]>([]),[notice,setNotice]=useState(callbackNotice),[busy,setBusy]=useState(false),[retry,setRetry]=useState(0);
 const setPhase=(p:Phase)=>{setPhaseState(p);onPhaseChange?.(p);};
 const client=useRef<SupabaseClient|null>(null),version=useRef(0);
 useEffect(()=>{
  let active=true;let unsubscribe:(()=>void)|undefined;let controller:AbortController|undefined;
  let admitted:GarageAccess|null=null,checkingToken:string|null=null;
  function verify(session:Session|null){
   if(!active)return;
   if(session&&navigator.onLine&&checkingToken===session.access_token)return;
   const seq=++version.current;controller?.abort();checkingToken=null;
   const same=!!session&&admitted?.token===session.access_token&&navigator.onLine;
   if(!same){admitted=null;setLinked([]);onGarageAccess?.(null);}
   if(!navigator.onLine){setPhase('offline');return;}
   if(!session){clearWorkLocation();setPhase('guest');return;}
   if(!same)setPhase('verifying');
   // Re-admit every distinct auth event; a same-token check keeps the previously
   // admitted view mounted. All business requests still use verified server scope.
   checkingToken=session.access_token;controller=new AbortController();
   const deny=(p:Phase)=>{admitted=null;setLinked([]);onGarageAccess?.(null);setPhase(p);};
   void fetch('/api/identity/session',{method:'POST',headers:{Authorization:'Bearer '+session.access_token},cache:'no-store',signal:controller.signal}).then(async r=>{
    if(!active||seq!==version.current)return;
    if(!r.ok){if(r.status===401||r.status===403)clearWorkLocation();deny(r.status===401?'guest':'unavailable');if(r.status===401)setNotice('เซสชันไม่ผ่านการตรวจสอบ กรุณาเข้าสู่ระบบอีกครั้ง');return;}
    const j=await r.json();
    if(!active||seq!==version.current)return;
    if(j.status!=='active'||typeof j.accountId!=='string'||!Array.isArray(j.providers)){deny('unavailable');return;}
    const next={accountId:j.accountId,token:session.access_token};
    if(admitted&&admitted.accountId!==next.accountId)clearWorkLocation();
    const unchanged=admitted?.accountId===next.accountId&&admitted?.token===next.token;
    admitted=next;setLinked(j.providers.filter((p:unknown)=>choices.some(x=>x.id===p)));setPhase('verified');if(!unchanged)onGarageAccess?.(next);
   }).catch(()=>{if(active&&seq===version.current)deny(navigator.onLine?'unavailable':'offline');}).finally(()=>{if(seq===version.current)checkingToken=null;});
  }
  const offline=()=>{++version.current;controller?.abort();checkingToken=null;admitted=null;setLinked([]);onGarageAccess?.(null);setPhase('offline');};
  const online=()=>setRetry(n=>n+1);
  window.addEventListener('offline',offline);window.addEventListener('online',online);
  if(navigator.onLine){setPhase('loading');void connect().then(({client:c,config:cfg})=>{
   if(!active)return;client.current=c;setConfig(cfg);
   const {data}=c.auth.onAuthStateChange((_event,session)=>{if(active)verify(session);});
   unsubscribe=()=>data.subscription.unsubscribe();
  }).catch(()=>{if(active)setPhase(navigator.onLine?'unavailable':'offline');});}else offline();
  return()=>{active=false;++version.current;controller?.abort();unsubscribe?.();window.removeEventListener('offline',offline);window.removeEventListener('online',online);};
 },[retry,onGarageAccess,onPhaseChange]);
 async function login(p:Provider,link=false){
  if(!client.current||!navigator.onLine||!config?.providers.includes(p)||busy||(link&&(phase!=='verified'||!config.manualLinking||!profileOpen)))return;
  setBusy(true);setNotice('');
  try{
   if(link){
    const {data}=await client.current.auth.getSession();
    if(!data.session)throw new Error('session required');
    const check=await fetch('/api/identity/session',{method:'POST',headers:{Authorization:'Bearer '+data.session.access_token},cache:'no-store'});
    if(!check.ok)throw new Error('identity required');
   }
   clearAdminReturn();if(!link)clearWorkspaceChoice();
   const options={redirectTo:window.location.origin+'/'};
   const r=link?await client.current.auth.linkIdentity({provider:p,options}):await client.current.auth.signInWithOAuth({provider:p,options});
   if(r.error)throw r.error;
  }catch(e){if(adminMode)clearAdminReturn();setNotice(e&&typeof e==='object'&&'code' in e&&e.code==='identity_already_exists'?identityConflictNotice:'ยังไม่สามารถเริ่มการยืนยันตัวตนได้ กรุณาลองใหม่');}
  finally{setBusy(false);}
 }
 async function logout(){
  if(phase!=='verified'||!client.current||busy||!navigator.onLine||!profileOpen)return;
  setBusy(true);setNotice('');
  try{clearAdminReturn();clearWorkspaceChoice();const {error}=await client.current.auth.signOut({scope:'global'});if(error)throw error;clearWorkLocation();setLinked([]);onGarageAccess?.(null);setPhase('guest');}
  catch{setNotice('ยังไม่สามารถยืนยันการออกจากระบบได้ กรุณาลองใหม่');}
  finally{setBusy(false);}
 }
 async function requestAccount(kind:'export'|'delete'){
  if(phase!=='verified'||!client.current||busy||!navigator.onLine||!profileOpen)return;
  if(kind==='delete'&&!window.confirm('ส่งคำขอลบบัญชีและข้อมูลส่วนตัวหรือไม่? การส่งคำขอยังไม่ลบข้อมูลทันที'))return;
  setBusy(true);setNotice('');
  try{
   const {data}=await client.current.auth.getSession();if(!data.session)throw new Error('session required');
   const r=await fetch('/api/identity/requests/'+kind,{method:'POST',headers:{Authorization:'Bearer '+data.session.access_token},cache:'no-store'});
   if(r.status!==202||(await r.json()).status!=='queued')throw new Error('request rejected');
   setNotice(kind==='delete'?'บันทึกคำขอลบบัญชีแล้ว ยังไม่ได้ลบข้อมูล':'บันทึกคำขอรับข้อมูลแล้ว ยังไม่ได้สร้างไฟล์ส่งออก');
  }catch{setNotice('ยังไม่สามารถบันทึกคำขอได้ กรุณาลองใหม่');}finally{setBusy(false);}
 }
 const ready=phase==='guest';
 if(adminMode&&phase==='verified')return <details className="rounded-xl border border-border bg-surface px-3 py-2 text-sm"><summary className="cursor-pointer select-none text-action-ink"><span className="font-medium">บัญชีของฉัน</span><span className="ml-2 text-xs text-muted-foreground">เข้าสู่ระบบแล้ว · {choices.filter(x=>linked.includes(x.id)).map(x=>x.name).join(', ')}</span></summary><div className="mt-3 flex flex-wrap items-center gap-3 border-t border-border pt-3"><Button className="border border-border bg-surface text-error hover:bg-accent" disabled={busy} onClick={()=>void logout()}>ออกจากระบบทุกอุปกรณ์</Button>{notice&&<p role="status">{notice}</p>}</div></details>;
 // Keep the session controller mounted while switching views. Account controls are profile-only.
 if(!profileOpen&&phase==='verified')return notice?<div role="status" className="rounded-xl border border-border bg-surface p-3 text-sm"><p>{notice}</p><button type="button" className="mt-2 text-action-ink underline" onClick={()=>setNotice('')}>ปิดข้อความ</button></div>:null;
 if(!profileOpen&&(phase==='loading'||phase==='verifying'))return notice?<p role="status" className="text-sm text-muted-foreground">{notice}</p>:null;
 if(!profileOpen&&phase==='offline')return <p role="status" className="rounded-xl border border-border bg-surface p-3 text-sm text-muted-foreground">ออฟไลน์ — สำรวจหน้าแอปได้ แต่ยังยืนยันบัญชีไม่ได้</p>;
 return <section aria-label="บัญชี SmartCarConnect" className="rounded-2xl border border-border bg-surface p-5 space-y-3">
  <h2 className="text-lg font-semibold">บัญชี SmartCarConnect</h2>
  <p className="text-sm text-muted-foreground">{phase==='verified'?'จัดการบัญชีและช่องทางเข้าสู่ระบบของคุณ':phase==='offline'?'ออฟไลน์ — สำรวจหน้าแอปได้ แต่ยังยืนยันบัญชีไม่ได้':phase==='verifying'?'กำลังตรวจสอบตัวตน':phase==='loading'?'กำลังเตรียมระบบสมาชิก':phase==='unavailable'?'ระบบสมาชิกยังไม่พร้อม กรุณาลองใหม่':'เข้าสู่ระบบได้โดยไม่ต้องสร้างรหัสผ่านใหม่'}</p>
  {phase==='verified'?<>
   <h3 className="pt-2 font-semibold">บัญชีที่เชื่อมต่อ</h3>
   <p className="text-sm">บัญชีที่เชื่อมต่อ: {choices.filter(x=>linked.includes(x.id)).map(x=>x.name).join(', ')}</p>
   {config?.manualLinking&&choices.filter(x=>config.providers.includes(x.id)&&!linked.includes(x.id)).map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>void login(x.id,true)}>เชื่อมบัญชี {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">ใช้ช่องทางที่เชื่อมไว้เพื่อกลับเข้าบัญชีเดิม หากเข้าใช้ช่องทางหนึ่งไม่ได้</p>
   <div className="border-t border-border pt-4 space-y-3"><h3 className="font-semibold">ความปลอดภัย</h3><Button className="w-full" disabled={busy} onClick={()=>void logout()}>ออกจากระบบทุกอุปกรณ์</Button></div>
   <h3 className="border-t border-border pt-4 font-semibold">ความเป็นส่วนตัวและข้อมูล</h3>
   <div className="flex flex-wrap gap-4 pt-2 text-sm"><button type="button" disabled={busy} className="text-action-ink underline" onClick={()=>void requestAccount('export')}>ขอรับข้อมูลบัญชี</button><button type="button" disabled={busy} className="text-error underline" onClick={()=>void requestAccount('delete')}>ส่งคำขอลบบัญชี</button></div>
  </>:<>
   {choices.map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={!ready||busy||!config?.providers.includes(x.id)} onClick={()=>void login(x.id)}>เข้าสู่ระบบด้วย {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">สำรวจแอปแบบผู้เยี่ยมชมได้โดยไม่ต้องสมัคร ยังไม่บันทึกข้อมูลส่วนตัว</p><p className="text-xs text-muted-foreground">หากเข้าใช้ไม่ได้ ให้กู้คืนบัญชีที่ผู้ให้บริการเดิม หรือใช้บัญชีที่เคยเชื่อมไว้</p>
  </>}
  {(phase==='unavailable'||phase==='guest')&&<button type="button" className="text-sm font-medium text-action-ink underline" onClick={()=>setRetry(n=>n+1)}>ตรวจสอบระบบสมาชิกอีกครั้ง</button>}
  {notice&&<p className="text-sm text-muted-foreground" aria-live="polite">{notice}</p>}
 </section>;
}
