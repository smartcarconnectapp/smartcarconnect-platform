import {useEffect,useState} from 'react';

type Scope={vehicleId:string;periodId:string;scopeId:string};
type DriverState='checking'|'sharing'|'stopped'|'unavailable';
const label:Record<DriverState,string>={
 checking:'กำลังตรวจสถานะแชร์ตำแหน่ง',
 sharing:'กำลังแชร์ตำแหน่ง',
 stopped:'ไม่ได้แชร์ตำแหน่ง',
 unavailable:'ตรวจสถานะแชร์ตำแหน่งไม่ได้',
};
export function CompanyDriverLocationStatus({scope,token}:{scope:Scope;token:string}){
 const {vehicleId,periodId,scopeId}=scope;
 const [state,setState]=useState<DriverState>('checking');
 useEffect(()=>{
  let current=true, controller:AbortController|null=null;
  setState('checking');
  async function refresh(){
   if(!current||controller||document.visibilityState!=='visible')return;
   if(!navigator.onLine){setState('unavailable');return;}
   const c=new AbortController();controller=c;
   const timeout=window.setTimeout(()=>{c.abort();if(current)setState('unavailable');},4000);
   try{
    const r=await fetch('/api/vehicles/company-driver-location/status',{method:'POST',cache:'no-store',signal:c.signal,
      headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify({vehicleId,periodId,scopeId})});
    if(!r.ok)throw Error();
    const j=await r.json();
    if(j?.status!=='ready'||j.view!=='driver'||(j.sharingState!=='sharing'&&j.sharingState!=='stopped'))throw Error();
    if(current&&controller===c&&!c.signal.aborted)setState(j.sharingState);
   }catch{if(current&&controller===c)setState('unavailable');}
   finally{window.clearTimeout(timeout);if(controller===c)controller=null;}
  }
  function cancel(){const c=controller;controller=null;c?.abort();}
  function offline(){cancel();setState('unavailable');}
  function visibility(){if(document.visibilityState==='hidden'){cancel();setState('checking');}else void refresh();}
  void refresh();const poll=window.setInterval(()=>void refresh(),15000);
  document.addEventListener('visibilitychange',visibility);window.addEventListener('online',refresh);window.addEventListener('offline',offline);
  return()=>{current=false;cancel();window.clearInterval(poll);document.removeEventListener('visibilitychange',visibility);window.removeEventListener('online',refresh);window.removeEventListener('offline',offline);};
 },[vehicleId,periodId,scopeId,token]);
 return <p role="status" className="text-sm" aria-live="polite">{label[state]}</p>;
}
