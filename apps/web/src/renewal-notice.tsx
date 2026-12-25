import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
const path='/renewal-push/';
const api='/api/partners/renewal-notices';
type Event={id:string;providerName:string;vehicleName:string;types:string[];expiresOn:string;requestedAt:string;acknowledgedAt:string|null};
type Status={registered:boolean;publicKey:string};
const label:Record<string,string>={ROAD_TAX:'ภาษี',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย'};
const format=(d:string)=>new Date(d).toLocaleString('th-TH',{timeZone:'Asia/Bangkok',dateStyle:'short',timeStyle:'short'});
const supported=()=>window.isSecureContext&&'Notification'in window&&'serviceWorker'in navigator&&'PushManager'in window;
async function exactReg(){if(!supported())return undefined;const reg=await navigator.serviceWorker.getRegistration(path);return reg?.scope===new URL(path,location.origin).href?reg:undefined;}
function waitWorker(reg:ServiceWorkerRegistration):Promise<ServiceWorkerRegistration>{
 if(reg.active?.state==='activated')return Promise.resolve(reg);
 const w=reg.installing??reg.waiting??reg.active;if(!w)return Promise.reject(Error('worker'));
 return new Promise((resolve,reject)=>{const done=()=>{clearTimeout(timer);w.removeEventListener('statechange',check);};const check=()=>{if(w.state==='activated'){done();resolve(reg);}else if(w.state==='redundant'){done();reject(Error('worker'));}};const timer=setTimeout(()=>{done();reject(Error('worker'));},8000);w.addEventListener('statechange',check);check();});
}
const bytes=(key:string)=>Uint8Array.from(atob(key.replace(/-/g,'+').replace(/_/g,'/')+'='),c=>c.charCodeAt(0));
export async function renewalCall(access:GarageAccess,body:Record<string,unknown>){
 const r=await fetch(api,{method:'POST',cache:'no-store',redirect:'error',signal:AbortSignal.timeout(18000),headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(body)});
 if(!r.ok)throw Object.assign(Error('renewal'),{status:r.status});
 const j=await r.json();if(j.status!=='ready')throw Error('renewal');return j;
}
export function RenewalNoticeInbox({access,compact=false,managePush=true}:{access:GarageAccess;compact?:boolean;managePush?:boolean}){
 const [status,setStatus]=useState<Status|null>(null),[events,setEvents]=useState<Event[]>([]),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[loaded,setLoaded]=useState(false),[refresh,setRefresh]=useState(0);
 const generation=useRef(0),lock=useRef(false);
 useEffect(()=>{const g=++generation.current;lock.current=false;setBusy(false);setStatus(null);setEvents([]);setLoaded(false);setMessage('');
 void (async()=>{try{const reg=await exactReg(),sub=await reg?.pushManager.getSubscription();const st=await renewalCall(access,{action:'status',endpoint:sub?.endpoint});if(g!==generation.current)return;setStatus(st);if(!compact){const r=await renewalCall(access,{action:'inbox'});if(g===generation.current)setEvents(Array.isArray(r.events)?r.events:[]);}if(g===generation.current)setLoaded(true);}catch(e){if(g===generation.current&&!(e instanceof Error&&'status'in e&&e.status===404)){setMessage('ยังเปิดแจ้งเตือนต่ออายุไม่ได้ กรุณาลองใหม่');setLoaded(true);}}})();return()=>{generation.current++;};},[access.token,compact,refresh]);
 // Refresh on notification click or foreground only, never poll in background.
 useEffect(()=>{if(compact)return;const onHash=()=>{if(location.hash==='#scc-renewal-alerts')setRefresh(x=>x+1);};window.addEventListener('hashchange',onHash);return()=>window.removeEventListener('hashchange',onHash);},[compact]);
 async function toggle(){if(lock.current||!status||!supported())return;lock.current=true;const g=generation.current;setBusy(true);setMessage('');
 try{if(status.registered){const reg=await exactReg(),sub=await reg?.pushManager.getSubscription();if(sub){await renewalCall(access,{action:'revoke',endpoint:sub.endpoint});await sub.unsubscribe();}if(g===generation.current){setStatus({...status,registered:false});setMessage('ปิดแจ้งเตือนบนเครื่องนี้แล้ว');}}
 else{if(await Notification.requestPermission()!=='granted')throw Error('permission');const reg=await waitWorker(await navigator.serviceWorker.register(path+'sw.js',{scope:path,updateViaCache:'none'}));if(g!==generation.current)return;let sub=await reg.pushManager.getSubscription();const key=bytes(status.publicKey);if(sub){const old=sub.options.applicationServerKey;if(!old||new Uint8Array(old).length!==key.length||new Uint8Array(old).some((v,i)=>v!==key[i])){await sub.unsubscribe();sub=null;}}
 if(!sub)sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key});if(g!==generation.current)return;const r=await renewalCall(access,{action:'register',endpoint:sub.endpoint});if(g===generation.current){setStatus(r);setMessage('เปิดแจ้งเตือนบนเครื่องนี้แล้ว');}}}
 catch(e){if(g===generation.current)setMessage(e instanceof Error&&'status'in e&&e.status===409?'เครื่องนี้อาจผูกกับบัญชีอื่น หรือเชื่อมครบ 3 เครื่องแล้ว':'ยังเปิดหรือปิดแจ้งเตือนไม่สำเร็จ ตรวจสิทธิ์ของเครื่องแล้วลองอีกครั้ง');}
 finally{if(g===generation.current){lock.current=false;setBusy(false);}}
 }
 async function acknowledge(id:string){if(lock.current)return;lock.current=true;const g=generation.current;setBusy(true);setMessage('');
 try{const r=await renewalCall(access,{action:'ack',id});if(g===generation.current&&r.id===id&&r.acknowledgedAt)setEvents(old=>old.map(e=>e.id===id?{...e,acknowledgedAt:r.acknowledgedAt}:e));}
 catch{if(g===generation.current)setMessage('ยังยืนยันรับทราบไม่สำเร็จ กรุณาลองใหม่');}finally{if(g===generation.current){lock.current=false;setBusy(false);}}
 }
 if(!status&&location.hash!=='#scc-renewal-alerts')return null;if(!loaded&&!status)return null;
 return <section aria-label="แจ้งเตือนต่ออายุรถ" className="space-y-2 rounded-xl border border-border bg-surface p-3">
  {!compact&&<h2 className="font-semibold">แจ้งเตือนต่ออายุรถ</h2>}
  {managePush&&status&&supported()&&<Button type="button" disabled={busy} className="w-full" onClick={()=>void toggle()}>{status.registered?'ปิดแจ้งเตือนบนเครื่องนี้':'เปิดรับแจ้งเตือนต่ออายุ'}</Button>}
  {managePush&&status&&!supported()&&<p className="text-sm">เครื่องนี้ยังไม่รองรับ Web Push หากใช้ iPhone ให้เพิ่มแอปลงหน้าจอโฮมก่อน</p>}
  {message&&<p role="status" className="text-sm">{message}</p>}
  {!compact&&<><button type="button" className="text-sm underline text-action-ink" disabled={busy} onClick={()=>setRefresh(n=>n+1)}>ตรวจสอบแจ้งเตือนล่าสุด</button>{loaded&&status&&!events.length&&<p className="text-sm text-muted-foreground">ไม่มีแจ้งเตือนต่ออายุ</p>}
  {events.map(e=><article key={e.id} className="rounded-xl border border-border p-3 space-y-1"><p className="font-semibold">{e.vehicleName}</p><p className="text-sm">{e.providerName}</p><p className="text-sm">{e.types.map(t=>label[t]??t).join(' + ')} หมดอายุ {new Date(e.expiresOn+'T00:00:00+07:00').toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'})}</p>{e.acknowledgedAt?<p className="text-sm text-action-ink">รับทราบแล้ว {format(e.acknowledgedAt)}</p>:<Button type="button" className="w-full" disabled={busy} onClick={()=>void acknowledge(e.id)}>รับทราบ</Button>}</article>)}</>}
 </section>;
}
