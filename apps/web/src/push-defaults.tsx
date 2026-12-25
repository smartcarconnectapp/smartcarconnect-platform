import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';

type Channel={id:string;label:string;path:string;api:string};
const channels:Channel[]=[
 {id:'maintenance',label:'ครบระยะซ่อมบำรุง',path:'/maintenance-push/',api:'/api/vehicles/maintenance-mileage-push'},
 {id:'renewal',label:'เตือนต่ออายุเอกสารรถ',path:'/renewal-push/',api:'/api/partners/renewal-notices'},
 ...(import.meta.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED==='true'&&import.meta.env.VITE_SCC_OWNER_SPEED_PUSH_ENABLED==='true'?[{id:'speed',label:'ขับรถเร็วเกินกำหนด',path:'/speed-push/',api:'/api/vehicles/owner-speed-push'}]:[]),
 ...(import.meta.env.VITE_SCC_OWNER_STOP_PUSH_ENABLED==='true'?[{id:'stop',label:'รถจอดผิดเงื่อนไข',path:'/stop-push/',api:'/api/vehicles/owner-stop-push'}]:[]),
 ...(import.meta.env.VITE_SCC_OWNER_ROUTINE_PUSH_ENABLED==='true'?[{id:'routine',label:'รถออกนอกเส้นทางประจำ',path:'/routine-push/',api:'/api/vehicles/owner-routine-push'}]:[]),
 ...(import.meta.env.VITE_SCC_OWNER_ROUTE_WATCH_ENABLED==='true'&&import.meta.env.VITE_SCC_OWNER_ROUTE_PUSH_ENABLED==='true'?[{id:'route',label:'เฝ้าระวังเส้นทาง',path:'/route-watch-push/',api:'/api/vehicles/owner-route-alerts'}]:[]),
];
type State='on'|'off'|'unavailable'|'error';
type Status={registered:boolean;publicKey:string};
const supports=()=>window.isSecureContext&&'Notification'in window&&'serviceWorker'in navigator&&'PushManager'in window;
const key=(account:string)=>'scc:push-setup:v1:'+account;
function visited(account:string){try{return localStorage.getItem(key(account))==='1';}catch{return false;}}
function markVisited(account:string){try{localStorage.setItem(key(account),'1');}catch{/* Not an authorization record. */}}
const maintenanceKey=(account:string)=>'scc:maintenance-push-setup:v1:'+account;
function maintenanceVisited(account:string){try{return localStorage.getItem(maintenanceKey(account))==='1';}catch{return false;}}
function markMaintenanceVisited(account:string){try{localStorage.setItem(maintenanceKey(account),'1');}catch{}}
function verify(current:()=>boolean){if(!current())throw Error('session changed');}
async function exactReg(channel:Channel){
 const r=await navigator.serviceWorker.getRegistration(channel.path);
 return r?.scope===new URL(channel.path,location.origin).href?r:undefined;
}
function activeWorker(reg:ServiceWorkerRegistration):Promise<ServiceWorkerRegistration>{
 if(reg.active?.state==='activated')return Promise.resolve(reg);
 const w=reg.installing??reg.waiting??reg.active;if(!w)return Promise.reject(Error('worker'));
 return new Promise((resolve,reject)=>{
  const finish=()=>{clearTimeout(t);w.removeEventListener('statechange',check);};
  const check=()=>{if(w.state==='activated'){finish();resolve(reg);}else if(w.state==='redundant'){finish();reject(Error('worker'));}};
  const t=setTimeout(()=>{finish();reject(Error('worker'));},8000);w.addEventListener('statechange',check);check();
 });
}
async function call(token:string,c:Channel,action:'status'|'register'|'revoke',endpoint:string|undefined,signal:AbortSignal):Promise<Status|null>{
 const r=await fetch(c.api,{method:'POST',cache:'no-store',redirect:'error',signal:AbortSignal.any([signal,AbortSignal.timeout(8000)]),headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,endpoint})});
 if((r.status===403||r.status===404)&&action==='status')return null;
 if(!r.ok)throw Error('push');
 const j=await r.json();if(j.status!=='ready'||typeof j.registered!=='boolean'||typeof j.publicKey!=='string'||!/^[a-zA-Z0-9_-]{87}$/.test(j.publicKey))throw Error('push');
 return j;
}
async function inspect(token:string,c:Channel,signal:AbortSignal,current:()=>boolean,action:'status'|'enable'|'disable'):Promise<State>{
 try{
  const existing=await exactReg(c);verify(current);
  let sub=await existing?.pushManager.getSubscription();verify(current);
  const s=await call(token,c,'status',sub?.endpoint,signal);verify(current);
  if(!s)return 'unavailable';
  if(action==='status')return s.registered&&sub?'on':'off';
  if(action==='disable'){
   if(!s.registered)return 'off';if(!sub)throw Error('subscription');
   const next=await call(token,c,'revoke',sub.endpoint,signal);verify(current);
   if(!next||next.registered)throw Error('revoke');
   await sub.unsubscribe();return 'off';
  }
  if(s.registered&&sub)return 'on';
  if(Notification.permission!=='granted')throw Error('permission');
  const registration=existing??await activeWorker(await navigator.serviceWorker.register(c.path+'sw.js',{scope:c.path,updateViaCache:'none'}));verify(current);
  if(registration.scope!==new URL(c.path,location.origin).href)throw Error('scope');
  sub=await registration.pushManager.getSubscription();verify(current);
  const bytes=Uint8Array.from(atob(s.publicKey.replace(/-/g,'+').replace(/_/g,'/')+'='),v=>v.charCodeAt(0));
  // Never silently replace another VAPID subscription, or unregister an unrelated worker.
  if(sub){const old=sub.options.applicationServerKey;if(!old||old.byteLength!==bytes.byteLength||new Uint8Array(old).some((x,i)=>x!==bytes[i]))throw Error('key mismatch');}
  else sub=await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:bytes});
  verify(current);
  const next=await call(token,c,'register',sub.endpoint,signal);verify(current);
  return next?.registered?'on':'error';
 }catch{return 'error';}
}
const labels:Record<State,string>={on:'เปิดแล้ว',off:'ปิดอยู่',unavailable:'ยังไม่รองรับสำหรับบัญชีนี้',error:'ตรวจสอบไม่สำเร็จ'};
export function PushDefaults({access,compact}:{access:GarageAccess;compact:boolean}){
 const [seen,setSeen]=useState(()=>visited(access.accountId)),[maintenanceSeen,setMaintenanceSeen]=useState(()=>maintenanceVisited(access.accountId)),[expanded,setExpanded]=useState(false);
 const [items,setItems]=useState<Record<string,State>>({}),[selected,setSelected]=useState(()=>new Set(visited(access.accountId)?[]:channels.map(c=>c.id)));
 const [busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const lifetime=useRef<AbortController|null>(null),lock=useRef(false);
 useEffect(()=>{
  const controller=new AbortController();lifetime.current=controller;lock.current=false;setBusy(false);setItems({});setMessage('');setSeen(visited(access.accountId));setMaintenanceSeen(maintenanceVisited(access.accountId));setSelected(new Set(visited(access.accountId)?[]:channels.map(c=>c.id)));
  return()=>controller.abort();
 },[access.accountId,access.token]);
 const supported=supports(),newMaintenance=seen&&!maintenanceSeen;
 const compactChannels=newMaintenance?channels.filter(c=>c.id==='maintenance'):channels;
 const enableList=compact?compactChannels:channels.filter(c=>selected.has(c.id)&&items[c.id]!=='unavailable');
 const markSetup=()=>{markVisited(access.accountId);setSeen(true);markMaintenanceVisited(access.accountId);setMaintenanceSeen(true);};
 async function run(action:'status'|'enable'|'disable',list:Channel[]){
  const controller=lifetime.current;if(!controller||controller.signal.aborted||lock.current)return;
  const current=()=>lifetime.current===controller&&!controller.signal.aborted;
  lock.current=true;setBusy(true);setMessage('');
  try{
   // Browser prompt must happen directly in response to the user's one click, never on mount.
   if(action==='enable'){
    if(!supported||Notification.permission==='denied'){setMessage('เครื่องนี้ปิดสิทธิ์แจ้งเตือนไว้ กรุณาเปิดจากการตั้งค่าเบราว์เซอร์');return;}
    if(Notification.permission!=='granted'&&await Notification.requestPermission()!=='granted'){
     if(current()){markSetup();setMessage('ยังไม่ได้อนุญาตแจ้งเตือน สามารถกลับมาเปิดภายหลังได้');}return;
    }
   }
   if(!supported)return;
   const results:Record<string,State>={};
   for(const c of list){if(!current())return;results[c.id]=await inspect(access.token,c,controller.signal,current,action);if(!current())return;setItems(old=>({...old,[c.id]:results[c.id]}));}
   if(action==='status'&&current()&&visited(access.accountId))setSelected(new Set(list.filter(c=>results[c.id]==='on').map(c=>c.id)));
   if(action==='enable'&&current()){
    markVisited(access.accountId);setSeen(true);if(list.some(c=>c.id==='maintenance')){markMaintenanceVisited(access.accountId);setMaintenanceSeen(true);}
    const count=Object.values(results).filter(v=>v==='on').length;
    setMessage('เปิดรับแจ้งเตือนสำเร็จ '+count+' จาก '+list.length+' ประเภท'+(count<list.length?' กรุณาตรวจประเภทที่ยังเปิดไม่ได้ในหน้าแจ้งเตือน':''));
   }
   if(action==='disable'&&current())setMessage(results[list[0]?.id]==='off'?'ปิดแจ้งเตือนประเภทนี้แล้ว':'ยังปิดแจ้งเตือนไม่สำเร็จ กรุณาลองอีกครั้ง');
  }finally{if(current()){lock.current=false;setBusy(false);}}
 }
 // Read subscription state only in the settings screen, never poll the home page.
 useEffect(()=>{if(!compact&&expanded&&supported)void run('status',channels);},[compact,expanded,access.accountId,access.token,supported]);
 if(!compact&&!expanded)return <button type="button" className="min-h-11 w-full rounded-xl border border-border bg-surface px-3 text-sm font-semibold text-action-ink" aria-expanded={false} onClick={()=>setExpanded(true)}>ตั้งค่าการแจ้งเตือนบนเครื่องนี้</button>;
 if(compact&&((seen&&maintenanceSeen)||!supported||Notification.permission==='denied')&&!message)return null;
 if(compact&&seen&&maintenanceSeen&&message)return <p role="status" className="rounded-xl border border-border bg-surface p-3 text-sm">{message}</p>;
 return <section aria-label="ตั้งค่าการแจ้งเตือนบนเครื่องนี้" className="space-y-2 rounded-xl border border-border bg-surface p-3 text-sm">
  <div className="flex items-center justify-between gap-2"><h2 className="font-semibold">{newMaintenance&&compact?'เพิ่มแจ้งเตือนครบระยะซ่อมบำรุง':'รับแจ้งเตือนแม้ไม่ได้เปิดแอป'}</h2>{!compact&&<button type="button" disabled={busy} aria-expanded={true} className="min-h-11 px-2 text-action-ink" onClick={()=>setExpanded(false)}>ปิดการตั้งค่า</button>}</div>
  <p className="text-xs text-muted-foreground">เปิดครั้งเดียวสำหรับเหตุสำคัญเกี่ยวกับรถ เลือกปิดแต่ละประเภทได้ภายหลัง แจ้งเตือนบนหน้าจอล็อกไม่แสดงข้อมูลรถหรือพิกัด</p>
  {!supported?<p>เครื่องนี้ยังไม่รองรับ Web Push หากใช้ iPhone ให้เพิ่มแอปไว้ที่หน้าจอโฮมก่อน</p>:<>
   {Notification.permission==='denied'&&<p role="status">เครื่องนี้ปิดสิทธิ์แจ้งเตือนของเบราว์เซอร์อยู่ แม้เคยลงทะเบียน Push แล้วก็อาจไม่แสดงแจ้งเตือน</p>}
   {compact&&<p className="text-xs text-muted-foreground">{compactChannels.map(c=>c.label).join(' · ')}</p>}
   {!compact&&channels.map(c=><div key={c.id} className="flex flex-wrap items-center gap-2 border-b border-border py-2">
    <label className="flex flex-1 items-center gap-2"><input type="checkbox" checked={selected.has(c.id)} disabled={busy||items[c.id]==='unavailable'} onChange={e=>setSelected(old=>{const next=new Set(old);e.target.checked?next.add(c.id):next.delete(c.id);return next;})}/>{c.label}</label>
    <span className="text-xs">{items[c.id]?labels[items[c.id]]:'ยังไม่ได้ตรวจสอบ'}</span>
    {items[c.id]==='on'&&<button type="button" className="min-h-11 rounded border px-2" disabled={busy} onClick={()=>{setSelected(old=>{const next=new Set(old);next.delete(c.id);return next;});void run('disable',[c]);}}>ปิด</button>}
   </div>)}
   <Button type="button" className="w-full" disabled={busy||!enableList.length} onClick={()=>void run('enable',enableList)}>{busy?'กำลังดำเนินการ…':compact?(newMaintenance?'เปิดรับแจ้งเตือนซ่อมบำรุง':'เปิดรับแจ้งเตือนบนเครื่องนี้'):'เปิดรับแจ้งเตือนที่เลือก'}</Button>
   {compact?<button type="button" className="min-h-11 w-full text-action-ink" disabled={busy} onClick={markSetup}>ไว้ภายหลัง</button>:<button type="button" className="min-h-11 w-full text-action-ink" disabled={busy} onClick={()=>void run('status',channels)}>ตรวจสอบสถานะอีกครั้ง</button>}
  </>}
  {message&&<p role="status">{message}</p>}
 </section>;
}
