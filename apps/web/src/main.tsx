import React,{useEffect,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {CarFront,ShieldCheck,WifiOff,RefreshCw,Home,CalendarDays,Wallet,Settings,ChevronRight,UserRound,ArrowLeft} from 'lucide-react';
import {Button} from './components/ui/button';
import {IdentityPanel,type GarageAccess} from './identity';
import {GaragePanel} from './garage';
import {registerPwa} from './pwa';
import './style.css';
type Status='checking'|'ready'|'unavailable'|'offline';
function App(){
 const [status,setStatus]=useState<Status>('checking'),[revision,setRevision]=useState(''),[waiting,setWaiting]=useState<ServiceWorker|null>(null),[attempt,setAttempt]=useState(0),[profileOpen,setProfileOpen]=useState(false);
 const [garageAccess,setGarageAccess]=useState<GarageAccess|null>(null);
 const navigate=(open:boolean)=>{setProfileOpen(open);window.scrollTo(0,0);};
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
 return <div className="mx-auto min-h-dvh max-w-2xl bg-background pb-28">
  <header className="flex items-center justify-between border-b border-border bg-surface px-5 py-4"><div className="flex items-center gap-3"><div className="grid size-10 place-items-center rounded-xl bg-primary text-primary-foreground"><CarFront size={23}/></div><div><p className="text-lg font-bold tracking-tight">SmartCarConnect</p><p className="text-xs text-muted-foreground">พื้นที่ทดสอบส่วนตัว · DEV</p></div></div><div className="flex shrink-0 items-center gap-2"><span className="rounded-full bg-accent px-2 py-1 text-xs font-semibold text-action-ink">DEV</span><button type="button" aria-label="โปรไฟล์" aria-pressed={profileOpen} onClick={()=>navigate(!profileOpen)} className="grid size-11 place-items-center rounded-full bg-accent text-action-ink ring-1 ring-border focus-visible:outline-2 focus-visible:outline-offset-2"><UserRound size={22}/></button></div></header>
  <main className="space-y-5 px-5 pt-7">
   {waiting&&<section className="rounded-2xl border border-border bg-accent p-4"><p className="font-semibold">มีเวอร์ชันใหม่พร้อมใช้งาน</p><Button className="mt-3" onClick={()=>waiting.postMessage({type:'ACTIVATE_UPDATE'})}>อัปเดตแอป</Button></section>}
   {profileOpen?<div className="flex items-center gap-3"><button type="button" aria-label="กลับหน้าหลัก" className="grid size-11 place-items-center rounded-full bg-accent text-action-ink" onClick={()=>navigate(false)}><ArrowLeft size={22}/></button><h1 className="text-xl font-bold">โปรไฟล์ของฉัน</h1></div>:null}
   <IdentityPanel profileOpen={profileOpen} onGarageAccess={setGarageAccess}/>
   {!profileOpen&&<><section><p className="text-sm text-muted-foreground">โรงรถของคุณ</p><h1 className="mt-1 text-2xl font-bold tracking-tight">ดูแลรถในที่เดียว</h1><p className="mt-2 text-sm leading-relaxed text-muted-foreground">เริ่มต้นพื้นที่ดูแลรถ บันทึกการใช้งานและติดตามกำหนดสำคัญในเวอร์ชันถัดไป</p></section>
   {garageAccess?<GaragePanel key={garageAccess.accountId} access={garageAccess}/>:<section className="rounded-3xl border border-border bg-accent p-6"><CarFront className="text-action-ink" size={42} strokeWidth={1.5}/><h2 className="mt-4 text-xl font-semibold">โรงรถของคุณ</h2><p className="mt-2 text-sm text-muted-foreground">เข้าสู่ระบบและเชื่อมต่ออินเทอร์เน็ตเพื่อเพิ่มหรือจัดการรถของคุณ</p></section>}
   <section aria-label="สถานะการเชื่อมต่อ" className="rounded-2xl border border-border bg-surface p-4"><div className="flex items-start gap-3"><div className="rounded-xl bg-accent p-3 text-action-ink">{status==='offline'?<WifiOff/>:<ShieldCheck/>}</div><div className="min-w-0 flex-1"><h2 className="font-semibold">สถานะระบบ</h2><p role="status" className="mt-1 text-sm text-muted-foreground">{copy[status]}</p>{revision&&<p className="mt-1 text-xs text-muted-foreground">API {revision}</p>}</div></div><Button className="mt-4 w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={status==='checking'} onClick={()=>setAttempt(a=>a+1)}><RefreshCw size={16}/> ตรวจสอบอีกครั้ง</Button></section>
   <section className="space-y-2"><h2 className="text-lg font-semibold">ความสามารถที่วางไว้</h2>{[{label:'ค่าใช้จ่ายและน้ำมัน',Icon:Wallet},{label:'กำหนดบำรุงรักษาและเอกสาร',Icon:CalendarDays},{label:'การตั้งค่าและสิทธิ์',Icon:Settings}].map(({label,Icon})=><div key={label} className="flex items-center gap-3 rounded-xl border border-border bg-surface p-4"><Icon size={19} className="text-muted-foreground"/><span className="flex-1 text-sm">{label}</span><span className="text-xs text-muted-foreground">ยังไม่เปิด</span><ChevronRight size={15} className="text-muted-foreground"/></div>)}</section>
   </>}
  </main><footer className="fixed inset-x-0 bottom-0 z-10 mx-auto max-w-2xl border-t border-border bg-surface px-4 py-3 pb-[max(0.75rem,env(safe-area-inset-bottom))]"><button type="button" aria-current={!profileOpen?'page':undefined} onClick={()=>navigate(false)} className="flex w-full items-center justify-center gap-2 py-1 text-sm font-semibold text-action-ink"><Home size={19}/> หน้าหลัก</button></footer>
 </div>;
}
createRoot(document.getElementById('root')!).render(<React.StrictMode><App/></React.StrictMode>);
