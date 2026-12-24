import {useEffect,useRef,useState} from 'react';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
export function usePartnerRequest(access:GarageAccess){
 const [busy,setBusy]=useState(false),[error,setError]=useState('');
 const lock=useRef(false),alive=useRef(true),abort=useRef<AbortController|null>(null);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;abort.current?.abort();};},[access.token]);
 useNavigationGuard(busy);
 async function request(path:'links'|'workspace'|'intake'|'write'|'fleet',payload:Record<string,unknown>){
  if(lock.current)return null;
  lock.current=true;setBusy(true);setError('');const ctrl=new AbortController();abort.current=ctrl;
  try{
   const r=await fetch(path==='fleet'?'/api/fleet/workspace':'/api/partners/'+path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error(r.status===403?'ไม่มีสิทธิ์เข้าถึงข้อมูลนี้':r.status===400?'ตรวจสอบข้อมูลอีกครั้ง':r.status===409?'ข้อมูลเปลี่ยนหรือมีคำขออยู่แล้ว กรุณาโหลดใหม่':'ยังไม่สามารถยืนยันผลได้ กรุณาโหลดใหม่');
   const j=await r.json();if(j.status!=='ready')throw Error('ข้อมูลไม่พร้อม');
   return alive.current&&!ctrl.signal.aborted?j:null;
  }catch(e){if(alive.current&&!ctrl.signal.aborted)setError(e instanceof Error?e.message:'ไม่สามารถโหลดข้อมูลได้');return null;}
  finally{lock.current=false;if(alive.current)setBusy(false);}
 }
 return {busy,error,request};
}
