import {useEffect,useRef,useState} from 'react';
import {Download,Share2} from 'lucide-react';
import {Button} from './components/ui/button';

interface InstallEvent extends Event {
 prompt():Promise<void>;
 userChoice:Promise<{outcome:'accepted'|'dismissed'}>;
}
function standalone(){
 return window.matchMedia('(display-mode: standalone)').matches||
  (navigator as Navigator&{standalone?:boolean}).standalone===true;
}
function appleMobile(){
 return /iPhone|iPad|iPod/i.test(navigator.userAgent)||
  (navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
}
function lineBrowser(){return /\bLine\//i.test(navigator.userAgent);}

export function InstallApp({visible,openSignal=0}:{visible:boolean;openSignal?:number}){
 const [installed,setInstalled]=useState(standalone);
 const [expanded,setExpanded]=useState(false);
 const [notice,setNotice]=useState('');
 const [busy,setBusy]=useState(false);
 const pending=useRef<InstallEvent|null>(null);
 const locked=useRef(false);
 const ios=appleMobile(),embedded=lineBrowser();
 const externalUrl=new URL('/',window.location.origin);
 externalUrl.searchParams.set('openExternalBrowser','1');
 const nextStep=new URLSearchParams(window.location.search).get('openExternalBrowser')==='1';
 useEffect(()=>{if(openSignal>0)setExpanded(true);},[openSignal]);
 useEffect(()=>{
  const display=window.matchMedia('(display-mode: standalone)');
  const sync=()=>setInstalled(standalone());
  const capture=(event:Event)=>{
   if(ios||embedded)return;
   event.preventDefault();pending.current=event as InstallEvent;
  };
  const done=()=>{pending.current=null;setInstalled(true);setExpanded(false);};
  window.addEventListener('beforeinstallprompt',capture);
  window.addEventListener('appinstalled',done);
  display.addEventListener('change',sync);
  sync();
  return()=>{window.removeEventListener('beforeinstallprompt',capture);window.removeEventListener('appinstalled',done);display.removeEventListener('change',sync);};
 },[ios,embedded]);
 async function install(){
  if(locked.current)return;
  setNotice('');
  if(embedded&&!nextStep){
   window.location.assign(externalUrl.href);
   return;
  }
  const event=pending.current;
  if(!event||ios||embedded){setExpanded(v=>!v);return;}
  pending.current=null;locked.current=true;setBusy(true);
  try{
   await event.prompt();
   const choice=await event.userChoice;
   if(choice.outcome==='dismissed'){setNotice('ยังไม่ได้สร้างไอคอน คุณสามารถลองใหม่ผ่านเมนูของเบราว์เซอร์ได้');setExpanded(true);}
   else {setNotice('ยืนยันในเบราว์เซอร์แล้ว ตรวจดูไอคอน SmartCarConnect บนหน้าจอ');}
  }catch{setNotice('เบราว์เซอร์ยังไม่สามารถเปิดหน้าต่างยืนยันได้ ลองทำตามวิธีด้านล่าง');setExpanded(true);}
  finally{locked.current=false;setBusy(false);}
 }
 if(!visible||installed)return null;
 const cleanUrl=window.location.origin+'/';
 return <section aria-label="สร้างไอคอน SmartCarConnect" className="rounded-2xl border border-border bg-surface p-3">
  <Button type="button" className="w-full border border-border bg-surface text-action-ink" onClick={()=>void install()} disabled={busy} aria-expanded={expanded} aria-controls="scc-install-guide"><Download size={18}/>สร้างไอคอนที่หน้าจอ</Button>
  <p className="mt-2 text-xs text-muted-foreground">{embedded?'ขั้นแรก: เปิดหน้าสร้างไอคอน':nextStep?'ขั้นถัดไป: สร้างไอคอนบนหน้าจอ':'สร้างไอคอนบนหน้าจอ'}</p>
  {notice&&<p role="status" className="mt-2 text-sm">{notice}</p>}
  {expanded&&<div id="scc-install-guide" className="mt-3 space-y-3 border-t border-border pt-3 text-sm">
   {embedded&&<div className="space-y-2"><p className="font-semibold">เปิดจากเบราว์เซอร์ก่อน</p><p>ใน LINE แตะเมนูของหน้าเว็บ แล้วเลือกเปิดใน{ios?' Safari หรือ Chrome':'เบราว์เซอร์ภายนอก'} หากไม่มีเมนูนี้ ให้คัดลอกที่อยู่ด้านล่างไปเปิดเอง</p><input aria-label="ลิงก์หน้าหลักสำหรับสร้างไอคอน" readOnly value={cleanUrl} onFocus={e=>e.currentTarget.select()} className="w-full rounded-lg border border-border bg-background p-2 text-xs"/></div>}
   {ios?<><p className="flex items-center gap-2 font-semibold"><Share2 size={18}/>วิธีเพิ่มไอคอนบน iPhone / iPad</p><p>สร้างไอคอนจากเมนูของเบราว์เซอร์ โดยทำตามขั้นตอนนี้</p><ol className="list-decimal space-y-2 pl-5"><li>แตะปุ่มแชร์ หรือเปิดเมนูเบราว์เซอร์แล้วเลือกแชร์</li><li>เลือก เพิ่มไปยังหน้าจอโฮม (Add to Home Screen)</li><li>เปิดเป็นเว็บแอป หากมีตัวเลือกนี้ แล้วแตะ เพิ่ม</li><li>เปิดไอคอน SmartCarConnect บนหน้าจอโฮม</li></ol></>:<><p className="font-semibold">สร้างไอคอนผ่านเมนูเบราว์เซอร์</p><p>เปิดเมนูเบราว์เซอร์ แล้วเลือก เพิ่มไปยังหน้าจอหลัก หรือเมนูสำหรับเพิ่มเว็บแอป หากมีตัวเลือกนี้ จากนั้นกดยืนยัน</p></>}
   <p className="text-xs text-muted-foreground">หากระบบขอให้เข้าสู่ระบบครั้งแรกเมื่อเปิดจากไอคอน ให้ใช้บัญชีเดิม ไม่ต้องสมัครบัญชีใหม่</p>
   <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>setExpanded(false)}>ปิดคำแนะนำ</Button>
  </div>}
 </section>;
}
