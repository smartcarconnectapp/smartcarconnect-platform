import React,{useEffect,useState,useRef,useCallback} from 'react';
import {createRoot} from 'react-dom/client';
import {CarFront,ShieldCheck,WifiOff,RefreshCw,Home,UserRound,ArrowLeft} from 'lucide-react';
import {Button} from './components/ui/button';
import {IdentityPanel,type GarageAccess,type Phase} from './identity';
import {GaragePanel} from './garage';
import {AdminWorkspace,AdminEntryShortcut} from './admin-workspace';
import {clearAdminReturn,hasAdminReturn,isOAuthReturn} from './admin-return';
import {NavigationContext,clearWorkLocation} from './navigation';
import {registerPwa} from './pwa';
import './style.css';
type Status='checking'|'ready'|'unavailable'|'offline';
// Capture the callback before the SDK removes the PKCE code.
const oauthReturn=isOAuthReturn();
function App(){
 const [status,setStatus]=useState<Status>('checking'),[revision,setRevision]=useState(''),[waiting,setWaiting]=useState<ServiceWorker|null>(null),[attempt,setAttempt]=useState(0),[profileOpen,setProfileOpen]=useState(false);
 const [identityPhase,setIdentityPhase]=useState<Phase>('loading');
 const [garageAccess,setGarageAccess]=useState<GarageAccess|null>(null);
 const [homeRevision,setHomeRevision]=useState(0),[navNotice,setNavNotice]=useState('');
 const guards=useRef(new Set<()=>boolean>());
 const register=useCallback((check:()=>boolean)=>{guards.current.add(check);return()=>{guards.current.delete(check);};},[]);
 const canLeave=useCallback(()=>{if([...guards.current].some(check=>check())){setNavNotice('กรุณาบันทึก ตรวจสอบรายการเดิม หรือยกเลิกก่อนออกจากหน้านี้');return false;}setNavNotice('');return true;},[]);
 const navigate=(open:boolean,home=false)=>{if(!canLeave())return;setProfileOpen(open);if(home){clearWorkLocation();setHomeRevision(n=>n+1);}window.scrollTo(0,0);};
 useEffect(()=>{if(!garageAccess||!hasAdminReturn(oauthReturn))return;clearAdminReturn();if(!/^\/admin\/?$/.test(window.location.pathname))window.location.replace('/admin');},[garageAccess]);
 const resolving=identityPhase==='loading'||identityPhase==='verifying';
 useEffect(()=>registerPwa(setWaiting),[]);
 useEffect(()=>{
  let current=true;const ctrl=new AbortController();
  const check=async()=>{if(!navigator.onLine){setStatus('offline');return;}setStatus('checking');const timer=setTimeout(()=>ctrl.abort(),15000);
   try{const r=await fetch('/api/health/ready',{cache:'no-store',signal:ctrl.signal});const j=await r.json();if(current){setStatus(r.ok&&j.status==='ready'?'ready':'unavailable');setRevision(typeof j.revision==='string'?j.revision.slice(0,12):'');}}
   catch{if(current)setStatus(navigator.onLine?'unavailable':'offline');}finally{clearTimeout(timer);}
  };
  const online=()=>setAttempt(a=>a+1);const offline=()=>{ctrl.abort();setStatus('offline');};
  window.addEventListener('online',online);window.addEventListener('offline',offline);void check();
  return()=>{current=false;ctrl.abort();window.removeEventListener('online',online);window.removeEventListener('offline',offline);};
 },[attempt]);
 const copy={checking:'กำลังตรวจสอบการเชื่อมต่อ',ready:'เชื่อมต่อฐานข้อมูลแล้ว',unavailable:'ยังเชื่อมต่อระบบไม่ได้',offline:'ออฟไลน์ — เปิดหน้าจอที่บันทึกไว้'};
 if(/^\/admin\/?$/.test(window.location.pathname))return <NavigationContext.Provider value={{register,canLeave}}><div className="mx-auto min-h-dvh max-w-6xl bg-background p-4 md:p-8">
 <header className="mb-6 flex flex-wrap items-center justify-between gap-3 border-b border-border pb-4"><div><p className="text-xs font-semibold text-action-ink">SMARTCARCONNECT · DEV</p><h1 className="text-2xl font-bold">Admin Backoffice</h1></div><Button onClick={()=>{if(canLeave())window.location.assign('/');}}>กลับ User App</Button></header>
 {navNotice&&<p role="alert" className="mb-3 rounded-xl border border-border p-3">{navNotice}</p>}
 {waiting&&<section className="mb-4 rounded-xl border border-border p-3"><Button onClick={()=>{if(canLeave())waiting.postMessage({type:'ACTIVATE_UPDATE'});}}>อัปเดตแอป</Button></section>}
 <IdentityPanel adminMode profileOpen onGarageAccess={setGarageAccess} onPhaseChange={setIdentityPhase}/>
 {garageAccess&&<AdminWorkspace key={garageAccess.accountId} access={garageAccess}/>}
 </div></NavigationContext.Provider>;
 return <NavigationContext.Provider value={{register,canLeave}}><div className="mx-auto min-h-dvh max-w-2xl bg-background pb-28">
  <header className="flex items-center justify-between border-b border-border bg-surface px-5 py-4"><div className="flex items-center gap-3"><div className="grid size-10 place-items-center rounded-xl bg-primary text-primary-foreground"><CarFront size={23}/></div><div><p className="text-lg font-bold tracking-tight">SmartCarConnect</p><p className="text-xs text-muted-foreground">พื้นที่ทดสอบส่วนตัว · DEV</p></div></div><div className="flex shrink-0 items-center gap-2"><span className="rounded-full bg-accent px-2 py-1 text-xs font-semibold text-action-ink">DEV</span><button type="button" aria-label="โปรไฟล์" aria-pressed={profileOpen} onClick={()=>navigate(!profileOpen)} className="grid size-11 place-items-center rounded-full bg-accent text-action-ink ring-1 ring-border focus-visible:outline-2 focus-visible:outline-offset-2"><UserRound size={22}/></button></div></header>
  <main className="space-y-4 px-4 pt-5">
   {navNotice&&<p role="alert" className="sticky top-2 z-20 rounded-xl border border-border bg-surface p-3 text-sm text-action-ink">{navNotice}</p>}
   {waiting&&<section className="rounded-2xl border border-border bg-accent p-4"><p className="font-semibold">มีเวอร์ชันใหม่พร้อมใช้งาน</p><Button className="mt-3" onClick={()=>{if(canLeave())waiting.postMessage({type:'ACTIVATE_UPDATE'});}}>อัปเดตแอป</Button></section>}
   {profileOpen?<div className="flex items-center gap-3"><button type="button" aria-label="กลับหน้าหลัก" className="grid size-11 place-items-center rounded-full bg-accent text-action-ink" onClick={()=>navigate(false)}><ArrowLeft size={22}/></button><h1 className="text-xl font-bold">โปรไฟล์ของฉัน</h1></div>:null}
   <IdentityPanel profileOpen={profileOpen} onGarageAccess={setGarageAccess} onPhaseChange={setIdentityPhase}/>
   {profileOpen&&garageAccess&&<AdminEntryShortcut key={garageAccess.accountId} access={garageAccess}/>}
   {!profileOpen&&resolving&&<p role="status" className="py-8 text-center text-sm text-muted-foreground">กำลังเปิดแอป…</p>}
   {!profileOpen&&!resolving&&<>{!garageAccess&&<section><p className="text-sm text-muted-foreground">โรงรถของคุณ</p><h1 className="mt-1 text-2xl font-bold tracking-tight">ดูแลรถในที่เดียว</h1><p className="mt-2 text-sm leading-relaxed text-muted-foreground">บันทึกเลขไมล์ เติมเชื้อเพลิง และค่าใช้จ่ายของรถที่เลือก</p></section>}
   {garageAccess?<GaragePanel key={garageAccess.accountId+':'+homeRevision} access={garageAccess}/>:<section className="rounded-3xl border border-border bg-accent p-6"><CarFront className="text-action-ink" size={42} strokeWidth={1.5}/><h2 className="mt-4 text-xl font-semibold">โรงรถของคุณ</h2><p className="mt-2 text-sm text-muted-foreground">เข้าสู่ระบบและเชื่อมต่ออินเทอร์เน็ตเพื่อเพิ่มหรือจัดการรถของคุณ</p></section>}
   </>}
   {(profileOpen||(!garageAccess&&!resolving))&&<section aria-label="สถานะการเชื่อมต่อ" className="rounded-2xl border border-border bg-surface p-4"><div className="flex items-start gap-3"><div className="rounded-xl bg-accent p-3 text-action-ink">{status==='offline'?<WifiOff/>:<ShieldCheck/>}</div><div className="min-w-0 flex-1"><h2 className="font-semibold">สถานะระบบ</h2><p role="status" className="mt-1 text-sm text-muted-foreground">{copy[status]}</p>{revision&&<p className="mt-1 text-xs text-muted-foreground">API {revision}</p>}</div></div><Button className="mt-4 w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={status==='checking'} onClick={()=>setAttempt(a=>a+1)}><RefreshCw size={16}/> ตรวจสอบอีกครั้ง</Button></section>}
  </main><footer className="fixed inset-x-0 bottom-0 z-10 mx-auto max-w-2xl border-t border-border bg-surface px-4 py-3 pb-[max(0.75rem,env(safe-area-inset-bottom))]"><button type="button" aria-current={!profileOpen?'page':undefined} onClick={()=>navigate(false,true)} className="flex w-full items-center justify-center gap-2 py-1 text-sm font-semibold text-action-ink"><Home size={19}/> หน้าหลัก</button></footer>
 </div></NavigationContext.Provider>;
}
createRoot(document.getElementById('root')!).render(<React.StrictMode><App/></React.StrictMode>);
