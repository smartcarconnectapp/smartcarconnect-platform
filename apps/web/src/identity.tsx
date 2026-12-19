import {useContext,useEffect,useRef,useState} from 'react';
import {UserRound,ArrowLeftRight,LogOut} from 'lucide-react';
import {createClient,type SupabaseClient,type Session} from '@supabase/supabase-js';
import {clearWorkLocation,NavigationContext} from './navigation';
import {clearAdminReturn,clearWorkspaceChoice} from './admin-return';
import {Button} from './components/ui/button';
import {AccountRequestStatus} from './account-request-status';
import {PrivacyNotice} from './privacy-notice';
import {clearOwnerDraft,admitOwnerDraftAccount} from './owner-draft-recovery';
type Provider='google'|'custom:line'|'facebook'|'github';
const choices:{id:Provider;name:string}[]=[{id:'google',name:'Google'},{id:'custom:line',name:'LINE'},{id:'facebook',name:'Facebook'},{id:'github',name:'GitHub'}];
type Config={url:string;publishableKey:string;providers:Provider[];manualLinking:boolean};
export type Phase='loading'|'guest'|'verifying'|'verified'|'offline'|'unavailable';
type Connected={client:SupabaseClient;config:Config};
const identityConflictNotice='??????????????????????? ????????????????????????????????? SmartCarConnect ???????? ??????????????????????????????? ??????????????????????';
const authFailureNotice='??????????????????????? ????????????';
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
  const expected=window.location.origin==='https://scc-b09-integrated-web-staging.vercel.app'?'https://mnoevtwjngysachswivj.supabase.co':'https://dlgqnjsyseshrsetdvte.supabase.co';
  if(c.url!==expected||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(c.publishableKey)||!Array.isArray(c.providers)||!c.providers.every(p=>choices.some(x=>x.id===p)&&(p!=='github'||expected==='https://mnoevtwjngysachswivj.supabase.co')))throw new Error('invalid config');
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
 return <div aria-label="???????????????????" className="flex min-w-0 items-center gap-3 rounded-2xl bg-accent p-3">
 <div className="grid size-14 shrink-0 place-items-center overflow-hidden rounded-full bg-surface text-action-ink">
 {profile.avatar&&!failed?<img src={profile.avatar} alt="??????????" referrerPolicy="no-referrer" className="size-full object-cover" onError={()=>setFailed(true)}/>:<UserRound size={28} aria-hidden="true"/>}</div>
 <div className="min-w-0 flex-1"><p className="text-xs text-muted-foreground">???????????????????</p><p className="break-words font-semibold">{profile.name||'?????? SmartCarConnect'}</p>
 <p className="break-all text-sm">{profile.email||'???????????????????????????'}</p><p className="mt-1 break-all text-xs text-muted-foreground">???????????????? {profile.accountId.slice(-5)}</p></div></div>;
}
export function IdentityPanel({profileOpen=false,adminMode=false,onGarageAccess,onPhaseChange}:{profileOpen?:boolean;adminMode?:boolean;onGarageAccess?:(access:GarageAccess|null)=>void;onPhaseChange?:(phase:Phase)=>void}){
 const {canLeave}=useContext(NavigationContext);
 const [profile,setProfile]=useState<ProfileDisplay|null>(null);
 const [rightsAccess,setRightsAccess]=useState<GarageAccess|null>(null),[rightsRevision,setRightsRevision]=useState(0);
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
   if(!same){admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);}
   if(!navigator.onLine){setPhase('offline');return;}
   if(!session){clearOwnerDraft();clearWorkLocation();setPhase('guest');return;}
   if(!same)setPhase('verifying');
   // Re-admit every distinct auth event; a same-token check keeps the previously
   // admitted view mounted. All business requests still use verified server scope.
   checkingToken=session.access_token;controller=new AbortController();
   const checkController=controller;const timer=setTimeout(()=>checkController.abort(),15000);
   const deny=(p:Phase)=>{admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase(p);};
   void fetch('/api/identity/session',{method:'POST',headers:{Authorization:'Bearer '+session.access_token},cache:'no-store',signal:controller.signal}).then(async r=>{
    if(!active||seq!==version.current)return;
    if(!r.ok){if(r.status===401||r.status===403){clearOwnerDraft();clearWorkLocation();}deny(r.status===401?'guest':'unavailable');if(r.status===401)setNotice('??????????????????????? ????????????????????????');return;}
    const j=await r.json();
    if(!active||seq!==version.current)return;
    if(j.status!=='active'||typeof j.accountId!=='string'||!Array.isArray(j.providers)){deny('unavailable');return;}
    const next={accountId:j.accountId,token:session.access_token};
    admitOwnerDraftAccount(next.accountId);
    if(admitted&&admitted.accountId!==next.accountId)clearWorkLocation();
    const unchanged=admitted?.accountId===next.accountId&&admitted?.token===next.token;
    admitted=next;setRightsAccess(next);setProfile(ownProfile(session,next.accountId));setLinked(j.providers.filter((p:unknown)=>choices.some(x=>x.id===p)));setPhase('verified');if(!unchanged)onGarageAccess?.(next);
   }).catch(()=>{if(active&&seq===version.current)deny(navigator.onLine?'unavailable':'offline');}).finally(()=>{clearTimeout(timer);if(seq===version.current)checkingToken=null;});
  }
  const offline=()=>{++version.current;controller?.abort();checkingToken=null;admitted=null;setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase('offline');};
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
   const options={redirectTo:window.location.origin+'/',...(!link&&p==='google'?{queryParams:{prompt:'select_account'}}:{})};
   const r=link?await client.current.auth.linkIdentity({provider:p,options}):await client.current.auth.signInWithOAuth({provider:p,options});
   if(r.error)throw r.error;
  }catch(e){if(adminMode)clearAdminReturn();setNotice(e&&typeof e==='object'&&'code' in e&&e.code==='identity_already_exists'?identityConflictNotice:'?????????????????????????????????? ????????????');}
  finally{setBusy(false);}
 }
 async function logout(scope:'local'|'global'='global',switchAccount=false){
  if(phase!=='verified'||!client.current||busy||!navigator.onLine||!profileOpen||!canLeave())return;
  if(!window.confirm(scope==='global'?'????????????????????????????':switchAccount?'?????????????????????????????????????????????????????? ???????????????????????':'??????????????????????????????????????????????'))return;
  setBusy(true);setNotice('');
  try{
   clearOwnerDraft();clearAdminReturn();clearWorkspaceChoice();
   const {error}=await client.current.auth.signOut({scope});
   if(error)throw error;
   clearWorkLocation();setProfile(null);setRightsAccess(null);setLinked([]);onGarageAccess?.(null);setPhase('guest');
   if(switchAccount)setNotice('???????????????????????????????????????????? ????????????????????????????????????');
  }catch{setNotice('?????????????????????????????????? ????????????????????');}
  finally{setBusy(false);}
 }
 async function requestAccount(kind:'export'|'delete'){
  if(phase!=='verified'||!client.current||busy||!navigator.onLine||!profileOpen)return;
  if(kind==='delete'&&!window.confirm('?????????????????????????????????????? ?????????????????????????????'))return;
  if(!rightsAccess)return;
  const expected=version.current,token=rightsAccess.token;
  setBusy(true);setNotice('');
  try{
   const {data}=await client.current.auth.getSession();if(!data.session||data.session.access_token!==token||version.current!==expected)throw new Error('session changed');
   const r=await fetch('/api/identity/requests/'+kind,{method:'POST',headers:{Authorization:'Bearer '+data.session.access_token},cache:'no-store'});
   if(r.status!==202||(await r.json()).status!=='queued')throw new Error('request rejected');
   if(version.current===expected){setRightsRevision(n=>n+1);setNotice(kind==='delete'?'????????????????????? ?????????????????':'??????????????????????? ????????????????????????');}
  }catch{if(version.current===expected){setRightsRevision(n=>n+1);setNotice('????????????????????? ???????????????????????????');}}finally{setBusy(false);}
 }
 const ready=phase==='guest';
 if(adminMode&&phase==='verified')return <details className="rounded-xl border border-border bg-surface px-3 py-2 text-sm"><summary className="cursor-pointer select-none text-action-ink"><span className="font-medium">???????????</span><span className="ml-2 text-xs text-muted-foreground">??????????????? � {choices.filter(x=>linked.includes(x.id)).map(x=>x.name).join(', ')}</span></summary><div className="mt-3 flex flex-wrap items-center gap-3 border-t border-border pt-3"><Button className="border border-border bg-surface text-error hover:bg-accent" disabled={busy} onClick={()=>void logout()}>????????????????????</Button>{notice&&<p role="status">{notice}</p>}</div></details>;
 // Keep the session controller mounted while switching views. Account controls are profile-only.
 if(!profileOpen&&phase==='verified')return notice?<div role="status" className="rounded-xl border border-border bg-surface p-3 text-sm"><p>{notice}</p><button type="button" className="mt-2 text-action-ink underline" onClick={()=>setNotice('')}>??????????</button></div>:null;
 if(!profileOpen&&(phase==='loading'||phase==='verifying'))return notice?<p role="status" className="text-sm text-muted-foreground">{notice}</p>:null;
 if(!profileOpen&&phase==='offline')return <p role="status" className="rounded-xl border border-border bg-surface p-3 text-sm text-muted-foreground">??????? - ??????????????? ???????????????????????</p>;
 return <section aria-label="????? SmartCarConnect" className="rounded-2xl border border-border bg-surface p-5 space-y-3">
  <h2 className="text-lg font-semibold">????? SmartCarConnect</h2>
  <p className="text-sm text-muted-foreground">{phase==='verified'?'??????????????????????????????????????':phase==='offline'?'??????? - ??????????????? ???????????????????????':phase==='verifying'?'?????????????????':phase==='loading'?'?????????????????????':phase==='unavailable'?'????????????????????? ????????????':'?????????????????????????????????????????'}</p>
  {phase==='verified'?<>
   {profile&&<ProfileCard key={profile.accountId+':'+(profile.avatar??'')} profile={profile}/>}
   <h3 className="pt-2 font-semibold">?????????????????</h3>
   <p className="text-sm">?????????????????: {choices.filter(x=>linked.includes(x.id)).map(x=>x.name).join(', ')}</p>
   {config?.manualLinking&&choices.filter(x=>config.providers.includes(x.id)&&!linked.includes(x.id)).map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>void login(x.id,true)}>??????????? {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">???????????????????????????????????????????? ????????????????????????????</p>
   <div className="border-t border-border pt-4 space-y-3"><h3 className="font-semibold">???????????</h3>
   <Button className="w-full" disabled={busy} onClick={()=>void logout('local',true)}><ArrowLeftRight size={17}/>?????????</Button>
   <Button className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>void logout('local')}><LogOut size={17}/>?????????????????????????</Button>
   <p className="text-xs text-muted-foreground">???????????????????????????????????????? ???????????????????????</p>
   <Button className="w-full bg-surface text-error ring-1 ring-border" disabled={busy} onClick={()=>void logout()}>????????????????????</Button></div>
   <h3 className="border-t border-border pt-4 font-semibold">????????????????????????</h3>
   <div className="flex flex-wrap gap-4 pt-2 text-sm"><button type="button" disabled={busy} className="text-action-ink underline" onClick={()=>void requestAccount('export')}>????????????????</button><button type="button" disabled={busy} className="text-error underline" onClick={()=>void requestAccount('delete')}>??????????????</button></div>
   {profileOpen&&rightsAccess&&<AccountRequestStatus access={rightsAccess} refreshRevision={rightsRevision}/>}
  </>:<>
   {choices.filter(x=>x.id!=='github'||config?.providers.includes('github')).map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={!ready||busy||!config?.providers.includes(x.id)} onClick={()=>void login(x.id)}>??????????????? {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">???????????????????????????????????????? ?????????????????????????</p><p className="text-xs text-muted-foreground">???????????????? ????????????????????????????????? ???????????????????????????</p>
  </>}
  <PrivacyNotice/>
  {(phase==='unavailable'||phase==='guest')&&<button type="button" className="text-sm font-medium text-action-ink underline" onClick={()=>setRetry(n=>n+1)}>?????????????????????????</button>}
  {notice&&<p className="text-sm text-muted-foreground" aria-live="polite">{notice}</p>}
 </section>;
}
