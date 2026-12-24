import type {LocationPoint} from './vehicle-location-model';
export const mapStepMs=15_000;
export type Frame={point:LocationPoint;shownAt:number;pacing:boolean};
export function samePoint(a:LocationPoint,b:LocationPoint){return a.occurredAt===b.occurredAt&&a.receivedAt===b.receivedAt&&a.latitude===b.latitude&&a.longitude===b.longitude;}
export function immediateFrame(point:LocationPoint,now:number):Frame{return {point,shownAt:now,pacing:false};}
/** Presentation only. Never create samples or alter the authoritative GPS snapshot. */
export function nextMapFrame(frame:Frame,latest:LocationPoint,history:readonly LocationPoint[],now:number):{frame:Frame;wait:number}|null{
 if(latest.occurredAt<frame.point.occurredAt)return null;
 if(latest.occurredAt===frame.point.occurredAt)return samePoint(frame.point,latest)?null:{frame:immediateFrame(latest,now),wait:0};
 // History may still be loading for the latest authorized snapshot. Wait briefly,
 // then fall back to the real latest position instead of freezing the map.
 const tail=history.at(-1);
 if(!tail||!samePoint(tail,latest))return {frame:immediateFrame(latest,now+8_000),wait:8_000};
 const pending=history.filter(p=>p.occurredAt>frame.point.occurredAt)
  .filter((p,i,arr)=>i===0||p.occurredAt!==arr[i-1].occurredAt);
 // Do not replay large catch-up batches or long signal gaps.
 if(pending.length===0||pending.length>4||Date.parse(latest.occurredAt)-Date.parse(frame.point.occurredAt)>120_000)
  return {frame:immediateFrame(latest,now),wait:0};
 if(pending.length===1&&!frame.pacing)return {frame:immediateFrame(latest,now),wait:0};
 const wait=Math.max(0,mapStepMs-(now-frame.shownAt));
 return {frame:{point:pending[0],shownAt:now+wait,pacing:pending.length>1},wait};
}