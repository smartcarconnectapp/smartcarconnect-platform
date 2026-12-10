import {useEffect,useRef,useState} from 'react';
import {createClient,type SupabaseClient,type Session} from '@supabase/supabase-js';
import {Button} from './components/ui/button';
type Provider='google'|'custom:line'|'facebook';
const choices:{id:Provider;name:string}[]=[{id:'google',name:'Google'},{id:'custom:line',name:'LINE'},{id:'facebook',name:'Facebook'}];
type Config={url:string;publishableKey:string;providers:Provider[];manualLinking:boolean};
type Phase='loading'|'guest'|'verifying'|'verified'|'offline'|'unavailable';
type Connected={client:SupabaseClient;config:Config};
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
export function IdentityPanel(){
 const [phase,setPhase]=useState<Phase>('loading'),[config,setConfig]=useState<Config|null>(null),[linked,setLinked]=useState<Provider[]>([]),[notice,setNotice]=useState(''),[busy,setBusy]=useState(false),[retry,setRetry]=useState(0);
 const client=useRef<SupabaseClient|null>(null),version=useRef(0);
 useEffect(()=>{
  let active=true;let unsubscribe:(()=>void)|undefined;let controller:AbortController|undefined;
  function verify(session:Session|null){
   const seq=++version.current;controller?.abort();setLinked([]);
   if(!active)return;
   if(!navigator.onLine){setPhase('offline');return;}
   if(!session){setPhase('guest');return;}
   setPhase('verifying');controller=new AbortController();
   void fetch('/api/identity/verify',{headers:{Authorization:'Bearer '+session.access_token},cache:'no-store',signal:controller.signal}).then(async r=>{
    if(!active||seq!==version.current)return;
    if(!r.ok){setPhase(r.status===401?'guest':'unavailable');if(r.status===401)setNotice('เซสชันไม่ผ่านการตรวจสอบ กรุณาเข้าสู่ระบบอีกครั้ง');return;}
    const j=await r.json();
    if(!active||seq!==version.current)return;
    if(j.status!=='provider_verified'||!Array.isArray(j.providers)){setPhase('unavailable');return;}
    setLinked(j.providers.filter((p:unknown)=>choices.some(x=>x.id===p)));setPhase('verified');
   }).catch(()=>{if(active&&seq===version.current)setPhase(navigator.onLine?'unavailable':'offline');});
  }
  const offline=()=>{++version.current;controller?.abort();setLinked([]);setPhase('offline');};
  const online=()=>setRetry(n=>n+1);
  window.addEventListener('offline',offline);window.addEventListener('online',online);
  if(navigator.onLine){setPhase('loading');void connect().then(({client:c,config:cfg})=>{
   if(!active)return;client.current=c;setConfig(cfg);
   const {data}=c.auth.onAuthStateChange((_event,session)=>{if(active)verify(session);});
   unsubscribe=()=>data.subscription.unsubscribe();
  }).catch(()=>{if(active)setPhase(navigator.onLine?'unavailable':'offline');});}else offline();
  return()=>{active=false;++version.current;controller?.abort();unsubscribe?.();window.removeEventListener('offline',offline);window.removeEventListener('online',online);};
 },[retry]);
 async function login(p:Provider,link=false){
  if(!client.current||!navigator.onLine||!config?.providers.includes(p)||busy)return;
  setBusy(true);setNotice('');
  try{
   const options={redirectTo:window.location.origin+'/'};
   const r=link?await client.current.auth.linkIdentity({provider:p,options}):await client.current.auth.signInWithOAuth({provider:p,options});
   if(r.error)throw r.error;
  }catch{setNotice('ยังไม่สามารถเริ่มการยืนยันตัวตนได้ กรุณาลองใหม่');}
  finally{setBusy(false);}
 }
 async function logout(){
  if(!client.current||busy||!navigator.onLine)return;
  setBusy(true);setNotice('');
  try{const {error}=await client.current.auth.signOut({scope:'global'});if(error)throw error;setLinked([]);setPhase('guest');}
  catch{setNotice('ยังไม่สามารถยืนยันการออกจากระบบได้ กรุณาลองใหม่');}
  finally{setBusy(false);}
 }
 const ready=phase==='guest';
 return <section aria-label="บัญชี SmartCarConnect" className="rounded-2xl border border-border bg-surface p-5 space-y-3">
  <h2 className="text-lg font-semibold">บัญชี SmartCarConnect</h2>
  <p className="text-sm text-muted-foreground">{phase==='verified'?'ยืนยันตัวตนกับผู้ให้บริการแล้ว · ยังไม่เปิดการบันทึกข้อมูลรถ':phase==='offline'?'ออฟไลน์ — สำรวจหน้าแอปได้ แต่ยังยืนยันบัญชีไม่ได้':phase==='verifying'?'กำลังตรวจสอบตัวตน':phase==='loading'?'กำลังเตรียมระบบสมาชิก':phase==='unavailable'?'ระบบสมาชิกยังไม่พร้อม กรุณาลองใหม่':'เข้าสู่ระบบได้โดยไม่ต้องสร้างรหัสผ่านใหม่'}</p>
  {phase==='verified'?<>
   <p className="text-sm">บัญชีที่เชื่อมต่อ: {choices.filter(x=>linked.includes(x.id)).map(x=>x.name).join(', ')}</p>
   {config?.manualLinking&&choices.filter(x=>config.providers.includes(x.id)&&!linked.includes(x.id)).map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>void login(x.id,true)}>เชื่อมบัญชี {x.name}</Button>)}
   <Button className="w-full" disabled={busy} onClick={()=>void logout()}>ออกจากระบบทุกอุปกรณ์</Button>
  </>:<>
   {choices.map(x=><Button key={x.id} className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={!ready||busy||!config?.providers.includes(x.id)} onClick={()=>void login(x.id)}>เข้าสู่ระบบด้วย {x.name}</Button>)}
   <p className="text-xs text-muted-foreground">สำรวจแอปแบบผู้เยี่ยมชมได้โดยไม่ต้องสมัคร ยังไม่บันทึกข้อมูลส่วนตัว</p>
  </>}
  {(phase==='unavailable'||phase==='guest')&&<button type="button" className="text-sm font-medium text-action-ink underline" onClick={()=>setRetry(n=>n+1)}>ตรวจสอบระบบสมาชิกอีกครั้ง</button>}
  {notice&&<p className="text-sm text-muted-foreground" aria-live="polite">{notice}</p>}
 </section>;
}
