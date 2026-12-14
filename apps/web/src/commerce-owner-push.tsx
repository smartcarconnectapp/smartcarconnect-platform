import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
type Status={available:boolean;registered:boolean;publicKey:string|null};
function decodeKey(value:string){return Uint8Array.from(atob(value.replace(/-/g,'+').replace(/_/g,'/')+'='),c=>c.charCodeAt(0));}
export function CommerceOwnerPush({access}:{access:GarageAccess}){
 const [status,setStatus]=useState<Status|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const generation=useRef(0),locked=useRef(false);
 const supported=typeof Notification!=='undefined'&&'serviceWorker'in navigator&&'PushManager'in window;
 async function call(action:string,endpoint?:string):Promise<Status>{
  const r=await fetch('/api/admin/affiliate',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action,endpoint}),cache:'no-store',signal:AbortSignal.timeout(15000)});
  if(!r.ok)throw Error('unavailable');
  const d=await r.json();if(d.status!=='ready'||typeof d.available!=='boolean'||typeof d.registered!=='boolean')throw Error('invalid');
  return {available:d.available,registered:d.registered,publicKey:typeof d.publicKey==='string'?d.publicKey:null};
 }
 useEffect(()=>{const g=++generation.current;setStatus(null);setMessage('');locked.current=false;setBusy(false);
  if(supported)void (async()=>{try{const reg=await navigator.serviceWorker.getRegistration();const sub=await reg?.pushManager.getSubscription();const s=await call('pushStatus',sub?.endpoint);if(g===generation.current)setStatus(s);}catch{if(g===generation.current)setMessage('ยังตรวจสอบสถานะแจ้งเตือนไม่ได้');}})();
  return()=>{generation.current++;};
 },[access.token,supported]);
 async function change(enable:boolean){
  if(locked.current)return;locked.current=true;setBusy(true);setMessage('');const g=generation.current;
  try{
   if(enable&&(!status?.available||!status.publicKey||await Notification.requestPermission()!=='granted'))throw Error('permission');
   const reg=await navigator.serviceWorker.getRegistration();if(!reg?.active||g!==generation.current)throw Error('worker');
   let sub=await reg.pushManager.getSubscription();
   if(enable){
    if(!status?.publicKey)throw Error('config');const key=decodeKey(status.publicKey);
    if(sub){const old=sub.options.applicationServerKey;if(!old||old.byteLength!==key.byteLength||new Uint8Array(old).some((b,i)=>b!==key[i]))throw Error('existing key');}
    else sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key});
    if(g!==generation.current)throw Error('account changed');
    const next=await call('pushRegister',sub.endpoint);
    if(g===generation.current){setStatus(next);setMessage(next.registered?'ลงทะเบียนอุปกรณ์แล้ว — ยังไม่ยืนยันการรับข้อความจริง':'ลงทะเบียนไม่สำเร็จ');}
   }else{
    if(sub){await call('pushRevoke',sub.endpoint);await sub.unsubscribe();}
    const next=await call('pushStatus');if(g===generation.current){setStatus(next);setMessage('ยกเลิกแจ้งเตือนอุปกรณ์นี้แล้ว');}
   }
  }catch{if(g===generation.current)setMessage('ดำเนินการไม่สำเร็จ ตรวจสิทธิ์แจ้งเตือนและลองใหม่ (iPhone ต้องเปิดจากไอคอนหน้าจอโฮม)');}
  finally{if(g===generation.current){locked.current=false;setBusy(false);}}
 }
 async function retry(){if(locked.current)return;locked.current=true;setBusy(true);const g=generation.current;
  try{await call('pushRetry');if(g===generation.current)setMessage('ตรวจงานที่ถึงรอบลองใหม่แล้ว ไม่ใช่หลักฐานว่าข้อความถึงอุปกรณ์');}catch{if(g===generation.current)setMessage('ยังลองส่งใหม่ไม่ได้');}finally{if(g===generation.current){locked.current=false;setBusy(false);}}}
 return <div className="space-y-2 border-t border-border pt-2 text-sm" aria-label="แจ้งเตือนงาน Commerce"><p className="font-semibold">แจ้งเตือนเมื่อไม่ได้เปิดแอป</p>
 <p>{!supported?'เบราว์เซอร์นี้ยังไม่รองรับ Web Push':!status?'ยังไม่ทราบสถานะ':!status.available?'ยังไม่ได้เปิดช่องทาง Web Push':status.registered?'อุปกรณ์นี้ลงทะเบียนแล้ว':'ยังไม่ได้ลงทะเบียนอุปกรณ์นี้'}</p>
 {supported&&<div className="flex flex-wrap gap-2"><Button className="admin-secondary" disabled={busy||!status?.available} onClick={()=>void change(true)}>{status?.registered?'ต่ออายุการแจ้งเตือน':'เปิดแจ้งเตือน'}</Button><Button className="admin-secondary" disabled={busy} onClick={()=>void change(false)}>ปิดแจ้งเตือนอุปกรณ์นี้</Button><Button className="admin-secondary" disabled={busy||!status?.available} onClick={()=>void retry()}>ลองส่งงานที่ค้าง</Button></div>}
 <p className="text-xs text-muted-foreground">ข้อความทั่วไป ไม่แสดงชื่อสมาชิกหรือสินค้า · Dashboard ยังเป็นแหล่งตรวจสอบงาน · ไม่รับประกันเวลาได้รับข้อความ</p>{message&&<p role="status">{message}</p>}</div>;
}
