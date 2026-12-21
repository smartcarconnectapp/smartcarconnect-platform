import type {LocationPoint} from './vehicle-location-model';

export type TripSample=LocationPoint&{segmentStart:boolean};
export type TripLeg={elapsedSeconds:number;distanceMeters:number|null;missingIntervals:number};
const rad=Math.PI/180;
const gapMs=420_000; // Match the owner history's segment boundary.
function distance(a:TripSample,b:TripSample){
 const h=Math.sin((b.latitude-a.latitude)*rad/2)**2+
  Math.cos(a.latitude*rad)*Math.cos(b.latitude*rad)*Math.sin((b.longitude-a.longitude)*rad/2)**2;
 return 12_742_000*Math.asin(Math.sqrt(Math.max(0,Math.min(1,h))));
}
export function selectTripPoint(points:readonly TripSample[],selection:number[],index:number):number[]{
 if(selection.length>=3||!Number.isInteger(index)||index<0||index>points.length-3+selection.length)return selection;
 const prev=selection.at(-1);
 if(prev!==undefined&&(index<=prev||Date.parse(points[index].occurredAt)<=Date.parse(points[prev].occurredAt)))return selection;
 return [...selection,index];
}
function summarizeLeg(points:readonly TripSample[],first:number,last:number):TripLeg{
 const elapsedSeconds=(Date.parse(points[last].occurredAt)-Date.parse(points[first].occurredAt))/1000;
 let distanceMeters=0,usable=0,missingIntervals=0;
 for(let i=first+1;i<=last;i++){
  const a=points[i-1],b=points[i],dt=Date.parse(b.occurredAt)-Date.parse(a.occurredAt);
  if(b.segmentStart||dt<=0||dt>gapMs||a.accuracyMeters>100||b.accuracyMeters>100){missingIntervals++;continue;}
  usable++;
  const d=distance(a,b);
  // Exclude small changes indistinguishable from GPS drift.
  if(d>Math.max(20,a.accuracyMeters,b.accuracyMeters))distanceMeters+=d;
 }
 return {elapsedSeconds,distanceMeters:usable?distanceMeters:null,missingIntervals};
}
export function summarizeTrip(points:readonly TripSample[],selected:number[]){
 if(selected.length!==3)return null;
 const valid=selected.reduce<number[]>((out,i)=>selectTripPoint(points,out,i),[]);
 if(valid.length!==3)return null;
 const [start,turn,end]=valid;
 return {outbound:summarizeLeg(points,start,turn),returning:summarizeLeg(points,turn,end)};
}
