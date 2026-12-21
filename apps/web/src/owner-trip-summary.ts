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

/** Group recorded stretches, not inferred ignition trips: segmentStart can also be a GPS gap. */
export function recordingWindows(points:readonly TripSample[]){
 const result:{start:number;end:number;totals:TripLeg;roundTrip:ReturnType<typeof summarizeTrip>}[]=[];
 for(let start=0;start<points.length;){
  let end=start;
  while(end+1<points.length&&!points[end+1].segmentStart)end++;
  const totals=end===start?{elapsedSeconds:0,distanceMeters:null,missingIntervals:0}:summarizeLeg(points,start,end);
  const a=points[start],b=points[end];
  let roundTrip:null|ReturnType<typeof summarizeTrip>=null;
  // A return is only suggested when there are good samples in both directions,
  // a substantial excursion, and a last position near the first.
  if(end-start>=4&&totals.missingIntervals===0&&distance(a,b)<=150){
   const offsets=points.slice(start,end+1).map(point=>distance(a,point));
   const furthest=Math.max(...offsets),mid=offsets.indexOf(furthest);
   if(mid>=2&&mid<=end-start-2&&furthest>=500&&offsets[mid-1]>=150&&offsets[mid+1]>=150){
    const trend=(from:number,to:number,sign:number)=>{
     for(let i=from+1;i<=to;i++)if(sign*(offsets[i]-offsets[i-1]) < -Math.max(100,furthest*.25))return false;
     return true;
    };
    if(trend(0,mid,1)&&trend(mid,end-start,-1))roundTrip=summarizeTrip(points,[start,start+mid,end]);
   }
  }
  result.push({start,end,totals,roundTrip});
  start=end+1;
 }
 return result.reverse();
}

/** Total only recorded intervals; the elapsed round is measured by server share events. */
export function confirmedRoundSummary(points:readonly TripSample[],startedAt:string,endedAt:string|null){
 const total:TripLeg=points.length>=2?summarizeLeg(points,0,points.length-1):{elapsedSeconds:0,distanceMeters:null,missingIntervals:0};
 const windows=recordingWindows(points);
 return {
  ...total,
  elapsedSeconds:endedAt===null?null:Math.max(0,(Date.parse(endedAt)-Date.parse(startedAt))/1000),
  roundTrip:endedAt!==null&&windows.length===1?windows[0].roundTrip:null,
 };
}
