import React,{useEffect,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {CarFront,ShieldCheck,WifiOff,RefreshCw,Home,CalendarDays,Wallet,Settings,ChevronRight} from 'lucide-react';
import {Button} from './components/ui/button';
import {registerPwa} from './pwa';
import './style.css';
type Status='checking'|'ready'|'unavailable'|'offline';
function App(){
 const [status,setStatus]=useState<Status>('checking'),[revision,setRevision]=useState(''),[waiting,setWaiting]=useState<ServiceWorker|null>(null),[attempt,setAttempt]=useState(0);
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
 return <div className="mx-auto min-h-dvh max-w-2xl bg-[#f5f7f6] pb-28">
  <header className="flex items-center justify-between border-b border-[#dce6e2] bg-white px-5 py-4"><div className="flex items-center gap-3"><div className="grid size-10 place-items-center rounded-xl bg-[#153d39] text-white"><CarFront size={23}/></div><div><p className="text-lg font-bold tracking-tight">SmartCarConnect</p><p className="text-xs text-[#506760]">พื้นที่ทดสอบส่วนตัว · DEV</p></div></div><span className="rounded-full bg-[#e2eee8] px-3 py-1 text-xs font-semibold text-[#153d39]">DEV</span></header>
  <main className="space-y-5 px-5 pt-7">
   {waiting&&<section className="rounded-2xl border border-[#8bbba6] bg-[#e8f5ed] p-4"><p className="font-semibold">มีเวอร์ชันใหม่พร้อมใช้งาน</p><Button className="mt-3" onClick={()=>waiting.postMessage({type:'ACTIVATE_UPDATE'})}>อัปเดตแอป</Button></section>}
   <section><p className="text-sm text-[#506760]">โรงรถของคุณ</p><h1 className="mt-1 text-2xl font-bold tracking-tight">ดูแลรถในที่เดียว</h1><p className="mt-2 text-sm leading-relaxed text-[#506760]">เริ่มต้นพื้นที่ดูแลรถ บันทึกการใช้งานและติดตามกำหนดสำคัญในเวอร์ชันถัดไป</p></section>
   <section className="rounded-3xl bg-[#153d39] p-6 text-white"><CarFront size={42} strokeWidth={1.5}/><h2 className="mt-4 text-xl font-semibold">ยังไม่มีรถในโรงรถ</h2><p className="mt-2 text-sm leading-relaxed text-[#d4f3df]">การเพิ่มรถและลงชื่อเข้าใช้จะเปิดเมื่อระบบสมาชิกพร้อมใช้งาน</p><p className="mt-5 text-xs font-medium text-[#d4f3df]">Foundation preview · ยังไม่มีการบันทึกข้อมูลรถ</p></section>
   <section aria-label="สถานะการเชื่อมต่อ" className="rounded-2xl border border-[#dce6e2] bg-white p-4"><div className="flex items-start gap-3"><div className="rounded-xl bg-[#e2eee8] p-3 text-[#153d39]">{status==='offline'?<WifiOff/>:<ShieldCheck/>}</div><div className="min-w-0 flex-1"><h2 className="font-semibold">สถานะระบบ</h2><p role="status" className="mt-1 text-sm text-[#506760]">{copy[status]}</p>{revision&&<p className="mt-1 text-xs text-[#506760]">API {revision}</p>}</div></div><Button className="mt-4 w-full bg-white text-[#153d39] ring-1 ring-[#c7d8d0]" disabled={status==='checking'} onClick={()=>setAttempt(a=>a+1)}><RefreshCw size={16}/> ตรวจสอบอีกครั้ง</Button></section>
   <section className="space-y-2"><h2 className="text-lg font-semibold">ความสามารถที่วางไว้</h2>{[{label:'ค่าใช้จ่ายและน้ำมัน',Icon:Wallet},{label:'กำหนดบำรุงรักษาและเอกสาร',Icon:CalendarDays},{label:'การตั้งค่าและสิทธิ์',Icon:Settings}].map(({label,Icon})=><div key={label} className="flex items-center gap-3 rounded-xl border border-[#dce6e2] bg-white p-4"><Icon size={19} className="text-[#506760]"/><span className="flex-1 text-sm">{label}</span><span className="text-xs text-[#506760]">ยังไม่เปิด</span><ChevronRight size={15} className="text-[#506760]"/></div>)}</section>
  </main><footer className="fixed inset-x-0 bottom-0 z-10 mx-auto max-w-2xl border-t border-[#dce6e2] bg-white px-4 py-3 pb-[max(0.75rem,env(safe-area-inset-bottom))]"><div className="flex justify-center gap-2 text-sm font-semibold text-[#153d39]"><Home size={19}/> หน้าหลัก</div></footer>
 </div>;
}
createRoot(document.getElementById('root')!).render(<React.StrictMode><App/></React.StrictMode>);
