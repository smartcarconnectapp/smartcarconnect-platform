import {useEffect,useRef,useState} from 'react';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
class PartnerRequestError extends Error {}
export function usePartnerRequest(access:GarageAccess){
 const [busy,setBusy]=useState(false),[error,setError]=useState('');
 const lock=useRef(false),alive=useRef(true),abort=useRef<AbortController|null>(null);
 useEffect(()=>{alive.current=true;setBusy(false);setError('');return()=>{alive.current=false;const old=abort.current;abort.current=null;lock.current=false;old?.abort();};},[access.token]);
 useNavigationGuard(busy);
 async function request(path:'links'|'workspace'|'intake'|'write'|'fleet',payload:Record<string,unknown>){
  if(lock.current)return null;
  lock.current=true;setBusy(true);setError('');const ctrl=new AbortController();abort.current=ctrl;let timedOut=false;
  // Bound known read-only operations only. Do not add a new timeout or replay to financial/service writers.
  const readOnly=path==='workspace'&&['workspaces','customerRows','portfolio','orgDetail','providerOrgList','ownerOrgList'].includes(String(payload.action))||path==='fleet'&&payload.action==='listOwnerVehicleUses';
  const timer=readOnly?setTimeout(()=>{timedOut=true;ctrl.abort();},15000):undefined;
  try{
   const r=await fetch(path==='fleet'?'/api/fleet/workspace':'/api/partners/'+path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw new PartnerRequestError(r.status===403?'ไม่มีสิทธิ์เข้าถึงข้อมูลนี้':r.status===400?'ตรวจสอบข้อมูลอีกครั้ง':r.status===409?'ข้อมูลเปลี่ยนหรือมีคำขออยู่แล้ว กรุณาโหลดใหม่':'ยังไม่สามารถยืนยันผลได้ กรุณาโหลดใหม่');
   const j=await r.json();if(j.status!=='ready')throw new PartnerRequestError('ข้อมูลไม่พร้อม');
   return alive.current&&abort.current===ctrl&&!ctrl.signal.aborted?j:null;
  }catch(e){if(alive.current&&abort.current===ctrl&&(timedOut||!ctrl.signal.aborted))setError(timedOut?'ระบบยังไม่ตอบกลับ กรุณาตรวจผลรายการเดิมก่อนลองใหม่':e instanceof PartnerRequestError?e.message:'ยังเชื่อมต่อระบบไม่ได้ กรุณาตรวจผลรายการเดิมก่อนลองใหม่');return null;}
  finally{clearTimeout(timer);if(abort.current===ctrl){abort.current=null;lock.current=false;if(alive.current)setBusy(false);}}
 }
 return {busy,error,request};
}
