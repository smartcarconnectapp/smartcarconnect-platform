import {useEffect,useState} from 'react';
import {VehicleLocationPanel} from './vehicle-location-panel';
import type {VehicleLocationScope} from './vehicle-location-model';
type Snapshot={scopeKey:string; token:string; at:number; raw:unknown};
export function OwnerVehicleLocation({token,scope}:{token:string;scope:VehicleLocationScope}){
 const [open,setOpen]=useState(false);
 const [value,setValue]=useState<Snapshot|null>(null);
 const {vehicleId,periodId,scopeId,kind,fleetUseId}=scope.kind==='COMPANY'?scope:{...scope,fleetUseId:undefined};
 const scopeKey=[kind,scopeId,vehicleId,periodId,fleetUseId??''].join(':');
 useEffect(()=>{
  if(!open)return;
  const c=new AbortController();
  let timer:number|undefined;
  const load=async()=>{
    try{
     const r=await fetch('/api/vehicles/owner-location',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
       body:JSON.stringify({vehicleId,periodId,scopeId}),cache:'no-store',signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
     const raw=r.ok?await r.json():null;
     if(!c.signal.aborted)setValue({scopeKey,token,at:Date.now(),raw});
    }catch{if(!c.signal.aborted)setValue({scopeKey,token,at:Date.now(),raw:null});}
    if(!c.signal.aborted)timer=window.setTimeout(()=>void load(),15000);
  };
  void load();
  return()=>{c.abort();if(timer!==undefined)window.clearTimeout(timer);};
 },[open,token,scopeKey,vehicleId,periodId,scopeId]);
 return <div className="space-y-2">
   <button type="button" className="rounded-lg border border-border px-3 py-2 text-sm text-action-ink" aria-expanded={open}
     onClick={()=>{setValue(null);setOpen(o=>!o);}}>ตำแหน่งรถ</button>
   {open&&(value&&value.scopeKey===scopeKey&&value.token===token
     ? <VehicleLocationPanel snapshot={value.raw} scope={scope} now={value.at}/>
     : <p role="status">กำลังตรวจสอบสถานะตำแหน่ง</p>)}
 </div>;
}
