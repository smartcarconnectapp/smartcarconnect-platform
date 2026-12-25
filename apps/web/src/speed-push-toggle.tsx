import {useEffect,useRef,useState} from 'react';
const path='/speed-push/';
const supported=()=>window.isSecureContext&&'Notification'in window&&'serviceWorker'in navigator&&'PushManager'in window;
const enabled=import.meta.env.VITE_SCC_OWNER_SPEED_PUSH_ENABLED==='true';
type Status={registered:boolean;publicKey:string};
async function exactReg(){if(!supported())return undefined;const r=await navigator.serviceWorker.getRegistration(path);return r?.scope===new URL(path,location.origin).href?r:undefined;}
function waitWorker(reg:ServiceWorkerRegistration):Promise<ServiceWorkerRegistration>{
 if(reg.active?.state==='activated')return Promise.resolve(reg);
 const w=reg.installing??reg.waiting??reg.active;if(!w)return Promise.reject(Error('worker'));
 return new Promise((resolve,reject)=>{const done=()=>{clearTimeout(timer);w.removeEventListener('statechange',check);};const check=()=>{if(w.state==='activated'){done();resolve(reg);}else if(w.state==='redundant'){done();reject(Error('worker'));}};const timer=setTimeout(()=>{done();reject(Error('worker'));},8000);w.addEventListener('statechange',check);check();});
}
async function call(token:string,action:string,endpoint?:string):Promise<Status>{
 const r=await fetch('/api/vehicles/owner-speed-push',{method:'POST',cache:'no-store',redirect:'error',signal:AbortSignal.timeout(8000),headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,endpoint})});
 if(!r.ok)throw Error('push');
 const j=await r.json();if(j.status!=='ready'||typeof j.registered!=='boolean'||typeof j.publicKey!=='string'||!/^[a-zA-Z0-9_-]{87}$/.test(j.publicKey))throw Error('push');
 return {registered:j.registered,publicKey:j.publicKey};
}
export function SpeedPushToggle({token}:{token:string}){
 const [status,setStatus]=useState<Status|null>(null),[busy,setBusy]=useState(false),[text,setText]=useState('');
 const generation=useRef(0),lock=useRef(false);
 useEffect(()=>{const n=++generation.current;setStatus(null);setText('');setBusy(false);lock.current=false;
  if(enabled&&supported())void(async()=>{try{const reg=await exactReg();const sub=await reg?.pushManager.getSubscription();const st=await call(token,'status',sub?.endpoint);if(n===generation.current)setStatus(st);}catch{if(n===generation.current)setText('ยังตรวจสอบการแจ้งเตือนบนเครื่องนี้ไม่ได้');}})();
  return()=>{generation.current++;};
 },[token]);
 const toggle=async()=>{if(lock.current||!status)return;lock.current=true;setBusy(true);setText('');const n=generation.current;
  try{
   if(status.registered){const reg=await exactReg(),sub=await reg?.pushManager.getSubscription();if(sub&&n===generation.current){await call(token,'revoke',sub.endpoint);await sub.unsubscribe();}if(n===generation.current)setStatus({...status,registered:false});}
   else{
    if(await Notification.requestPermission()!=='granted'||n!==generation.current)throw Error('permission');
    const reg=await waitWorker(await navigator.serviceWorker.register(path+'sw.js',{scope:path,updateViaCache:'none'}));
    if(n!==generation.current)return;
    let sub=await reg.pushManager.getSubscription();
    const key=Uint8Array.from(atob(status.publicKey.replace(/-/g,'+').replace(/_/g,'/')+'='),c=>c.charCodeAt(0));
    if(sub){const old=sub.options.applicationServerKey;if(!old||new Uint8Array(old).length!==key.length||new Uint8Array(old).some((v,i)=>v!==key[i])){await sub.unsubscribe();sub=null;}}
    if(!sub)sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key});
    if(n!==generation.current)return;
    const next=await call(token,'register',sub.endpoint);if(n===generation.current)setStatus(next);
   }
  }catch{if(n===generation.current)setText('ยังเปิดหรือปิดแจ้งเตือนไม่ได้ ตรวจสิทธิ์ของเครื่องแล้วลองใหม่');}
  finally{if(n===generation.current){setBusy(false);lock.current=false;}}
 };
 if(!enabled)return null;
 return <div className="space-y-2 rounded-xl border border-border p-3 text-sm" aria-label="การแจ้งเตือนบนโทรศัพท์">
  <p className="font-semibold">การแจ้งเตือนบนโทรศัพท์</p>
  <p className="text-xs text-muted-foreground">การบันทึกความเร็วไม่เปิดแจ้งเตือนบนโทรศัพท์ให้อัตโนมัติ กรุณาเปิดรับบนเครื่องที่ต้องการแจ้งเตือนหนึ่งครั้ง</p>
  {status&&supported()?<>
   <p role="status">{status.registered?'เปิดรับแจ้งเตือนความเร็วบนเครื่องนี้แล้ว':'ยังไม่ได้เปิดรับแจ้งเตือนบนเครื่องนี้'}</p>
   <button type="button" disabled={busy} className={`min-h-11 w-full rounded-lg border px-3 sm:w-auto ${status.registered?'border-border':'border-primary bg-primary text-primary-foreground'}`} onClick={()=>void toggle()}>{status.registered?'ปิดแจ้งเตือนความเร็วบนเครื่องนี้':'เปิดรับแจ้งเตือนบนเครื่องนี้'}</button>
  </>:!supported()?<p role="status">เครื่องนี้ยังไม่รองรับการแจ้งเตือนเบื้องหลัง</p>:!text?<p role="status">กำลังตรวจสอบการแจ้งเตือนบนเครื่องนี้…</p>:null}
  {text&&<p role="status">{text}</p>}
 </div>;
}
