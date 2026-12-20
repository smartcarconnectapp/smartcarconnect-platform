import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import type {VehicleLocationScope} from './vehicle-location-model';
import {OwnerVehicleLocation} from './owner-vehicle-location';
const enabled=import.meta.env.VITE_SCC_OWNER_ROUTE_PUSH_ENABLED==='true'&&import.meta.env.VITE_SCC_OWNER_ROUTE_WATCH_ENABLED==='true';
const path='/route-watch-push/';
type Status={registered:boolean;publicKey:string};
type Incident=VehicleLocationScope&{id:string;label:string;openedAt:string};
const time=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
const keyBytes=(key:string)=>Uint8Array.from(atob(key.replace(/-/g,'+').replace(/_/g,'/')+'='),c=>c.charCodeAt(0));
async function scopeWorker(){
 const reg=await navigator.serviceWorker.getRegistration(path);
 if(reg?.scope===new URL(path,location.origin).href)return reg;
 return undefined;
}
function waitWorker(reg:ServiceWorkerRegistration):Promise<ServiceWorkerRegistration>{
 if(reg.active?.state==='activated')return Promise.resolve(reg);
 const w=reg.installing??reg.waiting??reg.active;
 if(!w)return Promise.reject(Error('worker'));
 return new Promise((resolve,reject)=>{
  const end=()=>{clearTimeout(timer);w.removeEventListener('statechange',check);};
  const check=()=>{if(w.state==='activated'){end();resolve(reg);}else if(w.state==='redundant'){end();reject(Error('worker'));}};
  const timer=setTimeout(()=>{end();reject(Error('worker'));},8000);
  w.addEventListener('statechange',check);check();
 });
}
export function OwnerRoutePush({access,onClose}:{access:GarageAccess;onClose:()=>void}){
 const [eligible,setEligible]=useState<boolean|null>(null),[current,setCurrent]=useState<Status|null>(null),[busy,setBusy]=useState(false);
 const [message,setMessage]=useState(''),[events,setEvents]=useState<Incident[]>([]),[chosen,setChosen]=useState('');
 const [open,setOpen]=useState(location.hash==='#scc-route-alerts'),[changed,setChanged]=useState(0);
 const generation=useRef(0),locked=useRef(false);
 const supported=typeof Notification!=='undefined'&&'serviceWorker'in navigator&&'PushManager'in window;
 const ios=/iPhone|iPad|iPod/.test(navigator.userAgent)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
 async function call(action:string,endpoint?:string){
  const r=await fetch('/api/vehicles/owner-route-alerts',{method:'POST',cache:'no-store',redirect:'error',signal:AbortSignal.timeout(12000),
   headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action,endpoint})});
  if(!r.ok)throw Object.assign(Error('unavailable'),{status:r.status});
  const value=await r.json();if(value.status!=='ready')throw Error('invalid');return value;
 }
 useEffect(()=>{
  if(!enabled)return;
  const g=++generation.current;locked.current=false;setBusy(false);
  void (async()=>{try{
   const reg=supported?await scopeWorker():undefined,sub=await reg?.pushManager.getSubscription();
   const result=await call('status',sub?.endpoint);
   if(g===generation.current){setEligible(true);setCurrent(result);}
  }catch(e){if(g===generation.current){setCurrent(null);setEligible(false);if(!(e instanceof Error&&'status'in e&&(e.status===403||e.status===404)))setMessage('ตรวจสอบการแจ้งเตือนไม่ได้ ลองเปิดหน้านี้ใหม่');}}})();
  return()=>{generation.current++;};
 },[access.token,supported]);
 useEffect(()=>{
  if(!enabled)return;
  const hash=()=>{if(location.hash==='#scc-route-alerts'){setOpen(true);setChanged(n=>n+1);}};
  window.addEventListener('hashchange',hash);return()=>window.removeEventListener('hashchange',hash);
 },[]);
 useEffect(()=>{
  if(!enabled||!open)return;
  let active=true;const update=async()=>{if(document.visibilityState!=='visible')return;
   try{const r=await call('inbox');if(active){setEvents(Array.isArray(r.events)?r.events:[]);setMessage('');}}
   catch{if(active){setEvents([]);setMessage('ตอนนี้ไม่สามารถเปิดรายการแจ้งเตือนได้');}}
  };
  void update();const interval=setInterval(()=>void update(),30000);
  document.addEventListener('visibilitychange',update);
  return()=>{active=false;clearInterval(interval);document.removeEventListener('visibilitychange',update);};
 },[access.token,open,changed]);
 async function toggle(want:boolean){
  if(locked.current||!supported)return;
  const g=generation.current;locked.current=true;setBusy(true);setMessage('');
  try{
   if(want){
    if(!current?.publicKey||await Notification.requestPermission()!=='granted')throw Error('permission');
    const reg=await waitWorker(await navigator.serviceWorker.register(path+'sw.js',{scope:path,updateViaCache:'none'}));
    if(g!==generation.current)return;
    let sub=await reg.pushManager.getSubscription();
    const key=keyBytes(current.publicKey);
    if(sub){const old=sub.options.applicationServerKey;if(!old||new Uint8Array(old).length!==key.length||new Uint8Array(old).some((v,i)=>v!==key[i]))throw Error('subscription key');}
    else sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key});
    if(g!==generation.current)return;
    const r=await call('register',sub.endpoint);
    if(g===generation.current){setCurrent(r);setMessage('เปิดแจ้งเตือนบนเครื่องนี้แล้ว');}
   }else{
    const reg=await scopeWorker(),sub=await reg?.pushManager.getSubscription();
    if(sub){await call('revoke',sub.endpoint);await sub.unsubscribe();}
    if(g===generation.current){setCurrent(c=>c?{...c,registered:false}:null);setMessage('ปิดแจ้งเตือนบนเครื่องนี้แล้ว');}
   }
  }catch(e){if(g===generation.current)setMessage(e instanceof Error&&'status'in e&&e.status===409?
   'เครื่องนี้อาจเชื่อมกับบัญชีอื่นอยู่ หรือเชื่อมครบจำนวนแล้ว โปรดปิดแจ้งเตือนจากบัญชีเดิมก่อน':
   'ยังเปลี่ยนการแจ้งเตือนไม่สำเร็จ ตรวจสิทธิ์แจ้งเตือนของเครื่องแล้วลองอีกครั้ง');}
  finally{if(g===generation.current){setBusy(false);locked.current=false;}}
 }
 if(!enabled||(!open&&eligible!==true))return null;
 const selected=events.find(e=>e.id===chosen);
 return <section className="space-y-2 rounded-xl border border-border bg-surface p-3" aria-label="แจ้งเตือนรถ">
  <button type="button" className="font-semibold underline" aria-expanded={open} onClick={()=>{if(open){setChosen('');onClose();}setOpen(!open);}}>แจ้งเตือนรถ</button>
  {open&&<>
   <p className="text-sm">เมื่อรถออกนอกเส้นทางที่กำหนด ระบบแจ้งเตือนโดยไม่แสดงชื่อรถหรือพิกัดบนหน้าจอล็อก</p>
   {supported&&current&&<button type="button" className="rounded border px-3 py-2 text-sm" disabled={busy} onClick={()=>void toggle(!current.registered)}>
    {current.registered?'ปิดแจ้งเตือนบนเครื่องนี้':'เปิดแจ้งเตือนบนเครื่องนี้'}
   </button>}
   {!supported&&<p className="text-sm">{ios?'บน iPhone หรือ iPad ให้เพิ่ม SmartCarConnect ลงหน้าจอโฮมแล้วเปิดจากไอคอน':'เครื่องนี้ไม่รองรับการแจ้งเตือนนอกหน้าเว็บ'} คุณยังดูเหตุจากหน้ารถได้</p>}
   {message&&<p role="status" className="text-sm">{message}</p>}
   {events.length===0&&!message&&<p className="text-sm">ไม่มีเหตุออกนอกเส้นทางในรอบที่กำลังแชร์</p>}
   {events.length>0&&<ul className="space-y-2">{events.map(e=><li key={e.id}><button type="button" className="text-left underline" aria-expanded={chosen===e.id} onClick={()=>setChosen(chosen===e.id?'':e.id)}>
    {e.label||'รถของคุณ'} ออกนอกเส้นทาง · {time.format(new Date(e.openedAt))}
   </button></li>)}</ul>}
   {selected&&<OwnerVehicleLocation fromAlert key={selected.id} token={access.token} accountId={access.accountId} scope={{
    kind:selected.kind,vehicleId:selected.vehicleId,periodId:selected.periodId,scopeId:selected.scopeId
   }}/>}
  </>}
 </section>;
}
