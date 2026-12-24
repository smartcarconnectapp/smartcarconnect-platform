import {useEffect,useMemo,useRef,useState} from 'react';
import {historySegments,readPositionHistory,type HistoryPoint} from './owner-position-history';
import type {LocationPoint,LocationSnapshot,VehicleLocationScope} from './vehicle-location-model';

export function pointsInLiveShare(points:HistoryPoint[],started:string,latest:LocationPoint):HistoryPoint[]|null{
 // Tie the history response to the live snapshot, rather than using a moving latest-history tail.
 const end=points.findIndex(p=>p.occurredAt===latest.occurredAt&&p.receivedAt===latest.receivedAt&&
  p.latitude===latest.latitude&&p.longitude===latest.longitude);
 if(end<0)return null;
 return points.slice(0,end+1).filter(p=>p.occurredAt>=started);
}

export function useLiveShareTrail(token:string,scope:VehicleLocationScope,raw:unknown,v:LocationSnapshot,enabled:boolean,liveDemand=false){
 const {kind,vehicleId,periodId,scopeId}=scope;
 const fleet=kind==='COMPANY'&&scope.fleetUseId!==undefined;
 const started=enabled&&token&&!fleet&&(v.kind==='fresh'||v.kind==='stale')&&v.point?
  (raw as {startedAt:string}).startedAt:null;
 const point=v.point;
 const occurred=point?.occurredAt,received=point?.receivedAt,latitude=point?.latitude,longitude=point?.longitude,accuracy=point?.accuracyMeters;
 const key=started?[kind,vehicleId,periodId,scopeId,started].join(':'):null;
 const lastRead=useRef<{key:string;token:string;at:number}|null>(null);
 const [data,setData]=useState<{token:string;key:string;points:HistoryPoint[]}|null>(null);
 useEffect(()=>{
  if(!key||!started||!occurred||!received||latitude===undefined||longitude===undefined||accuracy===undefined){setData(null);return;}
  const c=new AbortController();
  let timer:number|undefined;
  const requestedScope={kind,vehicleId,periodId,scopeId};
  const load=async()=>{
   if(c.signal.aborted||document.visibilityState!=='visible')return;
   // Marker updates are independent. In demand mode, never redownload the complete
   // history for each new 15s fix; reuse actual existing trail until the next refresh.
   const prior=lastRead.current;
   if(liveDemand&&prior?.key===key&&prior.token===token&&Date.now()-prior.at<60_000){
     timer=window.setTimeout(()=>{timer=undefined;void load();},Math.max(1,60_000-(Date.now()-prior.at)));return;
   }
   lastRead.current={key,token,at:Date.now()};
   try{
    const r=await fetch('/api/vehicles/owner-position-history',{method:'POST',cache:'no-store',
     headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(requestedScope),
     signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
    if(c.signal.aborted)return;
    if(r.status===401||r.status===403||r.status===404){setData(null);return;}
    if(r.ok){
     const all=readPositionHistory(await r.json(),requestedScope);
     const points=all&&pointsInLiveShare(all,started,{occurredAt:occurred,receivedAt:received,latitude,longitude,accuracyMeters:accuracy});
     if(c.signal.aborted)return;
     if(points){setData({token,key,points});return;}
    }
   }catch{/* Retry transient failures only while the map is visible. */}
   if(!c.signal.aborted)timer=window.setTimeout(()=>{timer=undefined;void load();},15_000);
  };
  const visibility=()=>{if(document.visibilityState==='visible'&&timer===undefined)void load();};
  // Snapshot polling refreshes on return to a visible tab. The first history read is demand-driven.
  if(document.visibilityState==='visible')void load();
  else document.addEventListener('visibilitychange',visibility,{once:true});
  return()=>{c.abort();if(timer!==undefined)window.clearTimeout(timer);document.removeEventListener('visibilitychange',visibility);};
 },[token,key,started,kind,vehicleId,periodId,scopeId,occurred,received,latitude,longitude,accuracy,liveDemand]);
 return useMemo(()=>{
  if(!key||data?.key!==key||data.token!==token)return null;
  return {points:data.points,markers:data.points.map(p=>[p.latitude,p.longitude] as [number,number]),lines:historySegments(data.points)};
 },[data,key,token]);
}
