import {useEffect,useMemo,useState} from 'react';
import {immediateFrame,nextMapFrame,samePoint,type Frame} from './map-point-playback';
import type {LocationPoint} from './vehicle-location-model';
import type {HistoryPoint} from './owner-position-history';
type ScopedFrame=Frame&{key:string;token:string};
export function useMapPointPlayback(key:string|null,token:string,point:LocationPoint|null,history:HistoryPoint[]|undefined){
 const latest=useMemo(()=>point,[point?.occurredAt,point?.receivedAt,point?.latitude,point?.longitude,point?.accuracyMeters]);
 const [stored,setStored]=useState<ScopedFrame|null>(null);
 const frame=key&&stored?.key===key&&stored.token===token?stored:null;
 useEffect(()=>{
  if(!key||!latest){setStored(null);return;}
  const snap=()=>setStored({...immediateFrame(latest,Date.now()),key,token});
  if(!frame||!history){if(!frame||!samePoint(frame.point,latest)||frame.pacing)snap();return;}
  const next=nextMapFrame(frame,latest,history,Date.now());
  let timer:number|undefined;
  const cancel=()=>{if(timer!==undefined)window.clearTimeout(timer);timer=undefined;};
  const resume=()=>{cancel();snap();};
  if(document.visibilityState==='visible'&&next){
   const advance=()=>setStored(current=>current===frame?{...next.frame,shownAt:Date.now(),key,token}:current);
   if(next.wait===0)advance();else timer=window.setTimeout(advance,next.wait);
  }
  const visibility=()=>{cancel();if(document.visibilityState==='visible')snap();};
  document.addEventListener('visibilitychange',visibility);
  window.addEventListener('pagehide',cancel);window.addEventListener('pageshow',resume);
  return()=>{cancel();document.removeEventListener('visibilitychange',visibility);window.removeEventListener('pagehide',cancel);window.removeEventListener('pageshow',resume);};
 },[key,token,latest,history,frame]);
 const shown=key&&history&&frame?frame.point:latest;
 return {point:shown,behind:!!(key&&shown&&latest&&shown.occurredAt<latest.occurredAt),
  showLatest:()=>{if(key&&latest)setStored({...immediateFrame(latest,Date.now()),key,token});}};
}