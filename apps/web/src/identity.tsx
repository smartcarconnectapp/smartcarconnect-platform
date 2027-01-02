import {retryDelay} from './connection-recovery';
import {DeactivateAccount} from './deactivate-account';
import {useContext,useEffect,useRef,useState} from 'react';
import {UserRound,ArrowLeftRight,LogOut} from 'lucide-react';
import {createClient,type SupabaseClient,type Session} from '@supabase/supabase-js';
import {clearWorkLocation,NavigationContext} from './navigation';
import {clearAdminReturn,clearWorkspaceChoice} from './admin-return';
import {Button} from './components/ui/button';
import {AccountRequestStatus} from './account-request-status';
import {PrivacyNotice} from './privacy-notice';
import {clearOwnerDraft,admitOwnerDraftAccount} from './owner-draft-recovery';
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
  const r=await fetch('/api/identity/config',{cache:'no-store',signal:AbortSignal.timeout(15000)});
  if(!r.ok)throw Object.assign(new Error('unconfigured'),{status:r.status,wait:retryDelay(r.headers.get('Retry-After'))});
  const c=await r.json() as Config;
  if(c.url!=='https://dlgqnjsyseshrsetdvte.supabase.co'||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(c.publishableKey)||!Array.isArray(c.providers)||!c.providers.every(p=>choices.some(x=>x.id===p)))throw new Error('invalid config');
  return {config:c,client:createClient(c.url,c.publishableKey,{auth:{flowType:'pkce',persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}})};
 })().catch(e=>{authPromise=undefined;throw e;});
 return authPromise;
}
export type GarageAccess={accountId:string;token:string};
type ProfileDisplay={accountId:string;name:string;email:string;avatar:string|null};
function displayText(value:unknown,max:number){return typeof value==='string'?value.trim().slice(0,max):'';}
// Display only: provider metadata must never decide admission, account linking or access.
function ownProfile(session:Session,accountId:string):ProfileDisplay{
 const u=session.user,m=u.user_metadata??{};
 let avatar:string|null=null;
 try{const url=new URL(displayText(m.avatar_url??m.picture,2048));
  // Only the existing Google image CDN; avoid arbitrary URLs, tracking hosts and credentials.
  if(url.protocol==='https:'&&/^lh[1-6]\.googleusercontent\.com$/.test(url.hostname)&&!url.username&&!url.password&&!url.port)avatar=url.href;
 }catch{/* use local icon */}
 return {accountId,name:displayText(m.full_name??m.name??m.display_name,120),email:displayText(u.email,254),avatar};
}
function ProfileCard({profile}:{profile:ProfileDisplay}){
 const [failed,setFailed]=useState(false);
 return <div aria-label="บัญชีที่กำลังใช้งาน" className="flex min-w-0 items-center gap-3 rounded-2xl bg-accent p-3">
 <div className="grid size-14 shrink-0 place-items-center overflow-hidden rounded-full bg-surface text-action-ink">
 {profile.avatar&&!failed?<img src={profile.avatar} alt="รูปโปรไฟล์" referrerPolicy="no-referrer" className="size-full object-cover" onError={()=>setFailed(true)}/>:<UserRound size={28} aria-hidden="true"/>}</div>
 <div className="min-w-0 flex-1"><p className="text-xs text-muted-foreground">บัญชีที่กำลังใช้งาน</p><p className="break-words font-semibold">{profile.name||'สมาชิก SmartCarConnect'}</p>
 <p className="break-all text-sm">{profile.email||'ผู้ให้บริการไม่ได้ระบุอีเมล'}</p><p className="mt-1 break-all text-xs text-muted-foreground">รหัสสมาชิกลงท้าย {profile.accountId.slice(-5)}</p></div></div>;
}
export function IdentityPanel({profileOpen=false,adminMode=false,preferLine=false,onGarageAccess,onPhaseChange}:{profileOpen?:boolean;adminMode?:boolean;preferLine?:boolean;onGarageAccess?:(access:GarageAccess|null)=>void;onPhaseChange?:(phase:Phase)=>void}){
 const {canLeave}=useContext(NavigationContext);
 const [profile,setProfile]=useState<ProfileDisplay|null>(null);
 const [hasLocalSession,setHasLocalSession]=useState(false);
 const [rightsAccess,setRightsAccess]=useState<GarageAccess|null>(null),[rightsRevision,setRightsRevision]=useState(0);
 const [phase,setPhaseState]=useState<Phase>('loading'),[config,setConfig]=useState<Config|null>(null),[linked,setLinked]=useState<Provider[]>([]),[notice,setNotice]=useState(callbackNotice),[busy,setBusy]=useState(false),[retry,setRetry]=useState(0);
 const setPhase=(p:Phase)=>{setPhaseState(p);onPhaseChange?.(p);};
 const failures=useRef(0);
 const client=useRef<SupabaseClient|null>(null),version=useRef(0);
 useEffect(()=>{
  let active=true;let unsubscribe:(()=>void)|undefined;let controller:AbortController|undefined;
  let again:number|undefined;
  function cancelPending(){window.clearTimeout(again);again=undefined;}
  function retryLater(delay=0){
   cancelPending();
   if(!active||!navigator.onLine)return;
   const seq=version.current;
   const wait=Math.max(delay,Math.min(60000,2000*2**Math.min(failures.current++,5)))+Math.floor(Math.random()*300);
   if(wait>2147483647)return;
   again=window.setTimeout(()=>{
    again=undefined;
    if(active&&seq===version.current&&navigator.onLine&&!document.hidden)setRetry(n=>n+1);
   },wait);
  }
  let admitted:GarageAccess|null=null,checkingToken:string|null=null;
  function verify(session:Session|null){
   if(!active)return;
   cancelPending();setHasLocalSession(!!session);
   if(session&&navigator.onLine&&checkingToken===session.access_token)return;
   const seq=++version.current;controller?.abort();checkingToken=null;
   const same=!!session&&admitted?.token===session.access_token&&navigator.onLine;
   if(!same){admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);}
   if(!navigator.onLine){setPhase('offline');return;}
   if(!session){failures.current=0;clearOwnerDraft();clearWorkLocation();setPhase('guest');return;}
   if(!same)setPhase('verifying');
   // Re-admit every distinct auth event; a same-token check keeps the previously
   // admitted view mounted. All business requests still use verified server scope.
   checkingToken=session.access_token;controller=new AbortController();
   const checkController=controller;const timer=setTimeout(()=>checkController.abort(),15000);
   const deny=(p:Phase)=>{admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase(p);};
   void fetch('/api/identity/session',{method:'POST',headers:{Authorization:'Bearer '+session.access_token},cache:'no-store',signal:controller.signal}).then(async r=>{
    if(!active||seq!==version.current)return;
    if(!r.ok){if(r.status===401||r.status===403){clearOwnerDraft();clearWorkLocation();}deny(r.status===401?'guest':'unavailable');if([408,425,429,500,502,503,504].includes(r.status))retryLater(retryDelay(r.headers.get('Retry-After')));if(r.status===401)setNotice('เซสชันไม่ผ่านการตรวจสอบ กรุณาเข้าสู่ระบบอีกครั้ง');return;}
    const j=await r.json();
    if(!active||seq!==version.current)return;
    if(j.status!=='active'||typeof j.accountId!=='string'||!Array.isArray(j.providers)){deny('unavailable');return;}
    const next={accountId:j.accountId,token:session.access_token};
    admitOwnerDraftAccount(next.accountId);
    if(admitted&&admitted.accountId!==next.accountId)clearWorkLocation();
    const unchanged=admitted?.accountId===next.accountId&&admitted?.token===next.token;
    failures.current=0;admitted=next;setRightsAccess(next);setProfile(ownProfile(session,next.accountId));setLinked(j.providers.filter((p:unknown)=>choices.some(x=>x.id===p)));setPhase('verified');if(!unchanged)onGarageAccess?.(next);
   }).catch(()=>{if(active&&seq===version.current){deny(navigator.onLine?'unavailable':'offline');retryLater();}}).finally(()=>{clearTimeout(timer);if(seq===version.current)checkingToken=null;});
  }
  const offline=()=>{cancelPending();++version.current;controller?.abort();checkingToken=null;admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase('offline');};
  const online=()=>{cancelPending();failures.current=0;setRetry(n=>n+1);};
  // Revalidate on return to the app, without adding background polling. A delayed
  // session read must never undo a newer auth event or an offline transition.
  const foreground=()=>{if(!active||document.visibilityState!=='visible'||!navigator.onLine||again!==undefined)return;
   if(!client.current){setRetry(n=>n+1);return;}
   const seq=version.current;const c=client.current;
   const failed=()=>{if(!active||seq!==version.current||!navigator.onLine)return;
    ++version.current;controller?.abort();checkingToken=null;admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase('unavailable');retryLater();
   };
   void c.auth.getSession().then(({data,error})=>{if(active&&seq===version.current&&navigator.onLine){if(error)failed();else verify(data.session);}}).catch(failed);
  };
  window.addEventListener('offline',offline);window.addEventListener('online',online);document.addEventListener('visibilitychange',foreground);
  if(navigator.onLine){setPhase('loading');void connect().then(({client:c,config:cfg})=>{
   if(!active)return;client.current=c;setConfig(cfg);
   const {data}=c.auth.onAuthStateChange((_event,session)=>{if(active)verify(session);});
   unsubscribe=()=>data.subscription.unsubscribe();
  }).catch(e=>{if(active){
   setPhase(navigator.onLine?'unavailable':'offline');
   if(e instanceof TypeError||e?.name==='TimeoutError'||[408,425,429,500,502,503,504].includes(e?.status))retryLater(e?.wait??0);
  }});}else offline();
  return()=>{cancelPending();active=false;++version.current;controller?.abort();unsubscribe?.();window.removeEventListener('offline',offline);window.removeEventListener('online',online);document.removeEventListener('visibilitychange',foreground);};
 },[retry,onGarageAccess,onPhaseChange]);
 async function login(p:Provider,link=false){
  if(!client.current||!navigator.onLine||!config?.providers.includes(p)||busy||(link&&(phase!=='verified'||!config.manualLinking||!profileOpen)))return;
  setBusy(true);setNotice('');
  try{
   if(link){
    const admitted=rightsAccess,expected=version.current,c=client.current;
    if(!admitted)throw new Error('application admission required');
    const {data,error}=await c.auth.getSession();
    if(error||!data.session||data.session.access_token!==admitted.token||version.current!==expected)throw new Error('session changed');
    const check=await fetch('/api/identity/session',{method:'POST',headers:{Authorization:'Bearer '+admitted.token},cache:'no-store',signal:AbortSignal.timeout(15000)});
    if(!check.ok)throw new Error('identity required');
    const reply=await check.json();
    if(reply.status!=='active'||reply.accountId!==admitted.accountId||version.current!==expected)throw new Error('account changed');
    const latest=await c.auth.getSession();
    if(latest.error||latest.data.session?.access_token!==admitted.token||version.current!==expected)throw new Error('session changed');
   }
   clearAdminReturn();if(!link)clearWorkspaceChoice();
   const options={redirectTo:window.location.origin+'/',...(p==='google'?{queryParams:{prompt:'select_account'}}:{})};
   const r=link?await client.current.auth.linkIdentity({provider:p,options}):await client.current.auth.signInWithOAuth({provider:p,options});
   if(r.error)throw r.error;
  }catch(e){if(adminMode)clearAdminReturn();setNotice(e&&typeof e==='object'&&'code' in e&&e.code==='identity_already_exists'?identityConflictNotice:'ยังไม่สามารถเริ่มการยืนยันตัวตนได้ กรุณาลองใหม่');}
  finally{setBusy(false);}
 }
 async function logout(scope:'local'|'global'='global',switchAccount=false){
  const recovery=scope==='local'&&hasLocalSession&&(phase==='unavailable'||phase==='guest');
  if((!recovery&&(phase!=='verified'||!profileOpen))||!client.current||busy||!navigator.onLine||!canLeave())return;
  if(!window.confirm(scope==='global'?'ออกจากระบบทุกอุปกรณ์หรือไม่?':switchAccount?'ออกจากบัญชีนี้ในเบราว์เซอร์เพื่อเลือกบัญชีอื่นหรือไม่? อุปกรณ์อื่นยังใช้งานได้':'ออกจากระบบเฉพาะเซสชันของเบราว์เซอร์นี้หรือไม่?'))return;
  setBusy(true);setNotice('');
  try{
   clearOwnerDraft();clearAdminReturn();clearWorkspaceChoice();
   const {error}=await client.current.auth.signOut({scope});
   if(error)throw error;
   ++version.current;clearWorkLocation();setHasLocalSession(false);setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase('guest');
   if(switchAccount)setNotice('เลือกช่องทางเข้าสู่ระบบและบัญชีที่ต้องการใช้ ข้อมูลรถและสิทธิ์ยังอยู่กับบัญชีเดิม');
  }catch{setNotice('ยังไม่สามารถยืนยันการออกจากระบบได้ กรุณาตรวจสอบอีกครั้ง');}
  finally{setBusy(false);}
 }
 async function afterDeactivation(){
  const auth=client.current?.auth;
  ++version.current;setBusy(true);clearOwnerDraft();clearAdminReturn();clearWorkspaceChoice();clearWorkLocation();
  setHasLocalSession(false);setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase('guest');
  let signedOut=false;
  try{signedOut=!!auth&&!(await auth.signOut({scope:'global'})).error;}catch{/* server denial is already active */}
  if(!signedOut&&auth){try{await auth.signOut({scope:'local'});}catch{/* never show a global success */}}
  setNotice(signedOut?'ปิดใช้งานบัญชีและออกจากระบบทุกอุปกรณ์แล้ว ประวัติรถยังอยู่':'ปิดสิทธิ์เข้าแอปแล้ว แต่ยังยืนยันการออกจากระบบของผู้ให้บริการทุกอุปกรณ์ไม่ได้');
  setBusy(false);
 }
 async function requestAccount(kind:'export'|'delete'){
  if(phase!=='verified'||!client.current||busy||!navigator.onLine||!profileOpen)return;
  if(kind==='delete'&&!window.confirm('ส่งคำขอลบบัญชีและข้อมูลส่วนตัวหรือไม่? การส่งคำขอยังไม่ลบข้อมูลทันที'))return;
  if(!rightsAccess)return;
  const expected=version.current,token=rightsAccess.token;
  setBusy(true);setNotice('');
  try{
   const {data}=await client.current.auth.getSession();if(!data.session||data.session.access_token!==token||version.current!==expected)throw new Error('session changed');
   const r=await fetch('/api/identity/requests/'+kind,{method:'POST',headers:{Authorization:'Bearer '+data.session.access_token},cache:'no-store'});
   if(r.status!==202||(await r.json()).status!=='queued')throw new Error('request rejected');
   if(version.current===expected){setRightsRevision(n=>n+1);setNotice(kind==='delete'?'บันทึกคำขอลบบัญชีแล้ว ยังไม่ได้ลบข้อมูล':'บันทึกคำขอรับข้อมูลแล้ว ยังไม่ได้สร้างไฟล์ส่งออก');}
  }catch{if(version.current===expected){setRightsRevision(n=>n+1);setNotice('ยังยืนยันผลคำขอไม่ได้ กรุณาตรวจสอบสถานะก่อนส่งซ้ำ');}}finally{setBusy(false);}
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
   {profile&&<ProfileCard key={profile.accountId+':'+(profile.avatar??'')} profile={profile}/>}
   <h3 className="pt-2 font-semibold">บัญชีที่เชื่อมต่อ</h3>
   <p className="text-sm">บัญชีที่เชื่อมต่อ: {choices.filter(x=>linked.includes(x.id)).map(x=>x.name).join(', ')}</p>
   {config?.manualLinking&&choices.filter(x=>config.providers.includes(x.id)&&!linked.includes(x.id)).map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>void login(x.id,true)}>เชื่อมบัญชี {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">เชื่อมช่องทางสำรองไว้ก่อนเปลี่ยนโทรศัพท์ เพื่อกลับเข้าบัญชีเดิมและเห็นรถคันเดิม หากช่องทางหนึ่งเข้าไม่ได้ อย่าเชื่อมบัญชีของผู้อื่น</p>
   <div className="border-t border-border pt-4 space-y-3"><h3 className="font-semibold">ความปลอดภัย</h3>
   <Button className="w-full" disabled={busy} onClick={()=>void logout('local',true)}><ArrowLeftRight size={17}/>สลับบัญชี</Button>
   <Button className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>void logout('local')}><LogOut size={17}/>ออกจากระบบเฉพาะอุปกรณ์นี้</Button>
   <p className="text-xs text-muted-foreground">แท็บที่ใช้เซสชันเดียวกันจะออกจากระบบด้วย อุปกรณ์อื่นยังใช้งานได้</p>
   <Button className="w-full bg-surface text-error ring-1 ring-border" disabled={busy} onClick={()=>void logout()}>ออกจากระบบทุกอุปกรณ์</Button></div>
   <h3 className="border-t border-border pt-4 font-semibold">ความเป็นส่วนตัวและข้อมูล</h3>
   <div className="flex flex-wrap gap-4 pt-2 text-sm"><button type="button" disabled={busy} className="text-action-ink underline" onClick={()=>void requestAccount('export')}>ขอรับข้อมูลบัญชี</button><button type="button" disabled={busy} className="text-error underline" onClick={()=>void requestAccount('delete')}>ส่งคำขอลบบัญชี</button></div>
   {profileOpen&&rightsAccess&&import.meta.env.VITE_SCC_ACCOUNT_DEACTIVATION_ENABLED==='true'&&<DeactivateAccount key={rightsAccess.token} token={rightsAccess.token} disabled={busy} finish={afterDeactivation}/>}
   {profileOpen&&rightsAccess&&<AccountRequestStatus access={rightsAccess} refreshRevision={rightsRevision}/>}
  </>:<>
   {(preferLine?[choices[1],choices[0],choices[2]]:choices).map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={!ready||busy||!config?.providers.includes(x.id)} onClick={()=>void login(x.id)}>เข้าสู่ระบบด้วย {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">สำรวจแอปแบบผู้เยี่ยมชมได้โดยไม่ต้องสมัคร ยังไม่บันทึกข้อมูลส่วนตัว</p><p className="text-xs text-muted-foreground">หากเข้าใช้ไม่ได้ ให้กู้คืนบัญชีที่ผู้ให้บริการเดิม หรือใช้ช่องทางที่เคยเชื่อมไว้ หากเข้าผิดบัญชีและไม่พบรถเดิม ให้สลับกลับบัญชีเดิม ไม่ต้องเพิ่มรถซ้ำ</p>
   {hasLocalSession&&(phase==='unavailable'||phase==='guest')&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>void logout('local',true)}>ออกจากบัญชีบนเครื่องนี้เพื่อเข้าสู่ระบบใหม่</Button>}
  </>}
  <PrivacyNotice/>
  {(phase==='unavailable'||phase==='guest')&&<button type="button" className="text-sm font-medium text-action-ink underline" onClick={()=>setRetry(n=>n+1)}>ตรวจสอบระบบสมาชิกอีกครั้ง</button>}
  {notice&&<p className="text-sm text-muted-foreground" aria-live="polite">{notice}</p>}
 </section>;
}
