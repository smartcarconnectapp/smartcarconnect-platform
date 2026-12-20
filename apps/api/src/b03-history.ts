/**
 * B03 pure, deterministic event-time segmentation; input must already be DB-authorized
 * for one tenant, vehicle and ownership period. No inference across source/session gaps.
 * Distances are phone-derived estimates, not odometer facts.
 */
export type HistoryFix={
 id:string; sourceId:string; sessionId:string; occurredAtMs:number; latitude:number;
 longitude:number; accuracyMeters:number;
};
export type HistoryPolicy={expectedIntervalMs:number;maxGapMs:number;maxAccuracyMeters:number;minMovementMeters:number;maxSpeedMetersPerSecond:number};
export type HistorySlice={
 state:'trip'|'stop'|'unknown'; startMs:number; endMs:number; estimatedMeters:number|null;
 sourceId:string|null; reason:'movement'|'low_displacement'|'ambiguity'|'missing_samples'|'quality'|'source_or_session_change'|'implausible';
};
const valid=(f:HistoryFix)=>Boolean(f.id&&f.sourceId&&f.sessionId)&&Number.isSafeInteger(f.occurredAtMs)&&
 Number.isFinite(f.latitude)&&Math.abs(f.latitude)<=90&&Number.isFinite(f.longitude)&&Math.abs(f.longitude)<=180&&
 Number.isFinite(f.accuracyMeters)&&f.accuracyMeters>0;
const same=(a:HistoryFix,b:HistoryFix)=>a.occurredAtMs===b.occurredAtMs&&a.sessionId===b.sessionId&&
 a.sourceId===b.sourceId&&a.latitude===b.latitude&&a.longitude===b.longitude&&a.accuracyMeters===b.accuracyMeters;
export function phoneDistanceMeters(a:HistoryFix,b:HistoryFix) {
 const rad=Math.PI/180;
 const x=Math.sin((b.latitude-a.latitude)*rad/2)**2+
  Math.cos(a.latitude*rad)*Math.cos(b.latitude*rad)*Math.sin((b.longitude-a.longitude)*rad/2)**2;
 return 12742000*Math.asin(Math.sqrt(Math.max(0,Math.min(1,x))));
}
export function buildVehicleHistory(fixes:readonly HistoryFix[],policy:HistoryPolicy) {
 const {expectedIntervalMs,maxGapMs,maxAccuracyMeters,minMovementMeters,maxSpeedMetersPerSecond}=policy;
 if(!Number.isSafeInteger(expectedIntervalMs)||expectedIntervalMs<=0||!Number.isSafeInteger(maxGapMs)||maxGapMs<expectedIntervalMs||
 ![maxAccuracyMeters,minMovementMeters,maxSpeedMetersPerSecond].every(x=>Number.isFinite(x)&&x>0)||fixes.length>10000)
  throw new RangeError('Invalid history bounds');
 const byId=new Map<string,HistoryFix>(), conflicts=new Set<number>();
 for(const f of fixes){
  if(!valid(f)){
   if(Number.isSafeInteger(f.occurredAtMs))conflicts.add(f.occurredAtMs);
   continue;
  }
  const key=JSON.stringify([f.sourceId,f.id]);
  const existing=byId.get(key);
  if(!existing)byId.set(key,f);
  else if(!same(existing,f)){conflicts.add(existing.occurredAtMs);conflicts.add(f.occurredAtMs);}
 }
 const byTime=new Map<number,HistoryFix[]>();
 for(const f of byId.values()){
  const bucket=byTime.get(f.occurredAtMs)??[];
  bucket.push(f);byTime.set(f.occurredAtMs,bucket);
 }
 const times=[...new Set([...byTime.keys(),...conflicts])].sort((a,b)=>a-b);
 // Detect interleaving parallel sources even if their sample instants differ. Do not mix them
 // or silently select a preferred one; B03 can add an explicitly authorized source policy later.
 const ranges=new Map<string,{first:number;last:number}>();
 for(const f of byId.values()){
  const u=ranges.get(f.sourceId);
  ranges.set(f.sourceId,u?{first:Math.min(u.first,f.occurredAtMs),last:Math.max(u.last,f.occurredAtMs)}:{first:f.occurredAtMs,last:f.occurredAtMs});
 }
 const slices:HistorySlice[]=[];
 let estimatedMeters=0, observedMs=0, unknownMs=0;
 const sortedRanges=[...ranges.values()].sort((a,b)=>a.first-b.first);
 const parallel:Array<{first:number;last:number}>=[];
 let maxEnd=-Infinity;
 for(const range of sortedRanges){
  if(range.first<=maxEnd){
   const last=Math.min(range.last,maxEnd);
   const previous=parallel.at(-1);
   if(previous&&range.first<=previous.last)previous.last=Math.max(previous.last,last);
   else parallel.push({first:range.first,last});
  }
  maxEnd=Math.max(maxEnd,range.last);
 }
 let pi=0;
 for(let i=1;i<times.length;i++){
  const startMs=times[i-1],endMs=times[i],dt=endMs-startMs;
  const left=byTime.get(startMs),right=byTime.get(endMs);
  const a=left?.[0],b=right?.[0];
  let state:HistorySlice['state']='unknown',reason:HistorySlice['reason']='ambiguity',meters:number|null=null;
  while(pi<parallel.length&&parallel[pi].last<startMs)pi++;
  const overlapping=pi<parallel.length&&parallel[pi].first<=endMs;
  const single=!overlapping&&left?.length===1&&right?.length===1&&!conflicts.has(startMs)&&!conflicts.has(endMs)&&a&&b;
  if(single){
   if(a.sourceId!==b.sourceId||a.sessionId!==b.sessionId)reason='source_or_session_change';
   else if(dt>maxGapMs)reason='missing_samples';
   else if(Math.max(a.accuracyMeters,b.accuracyMeters)>maxAccuracyMeters)reason='quality';
   else {
    const distance=phoneDistanceMeters(a,b), uncertainty=a.accuracyMeters+b.accuracyMeters;
    if((distance-uncertainty)/(dt/1000)>maxSpeedMetersPerSecond)reason='implausible';
    else if(distance-uncertainty>minMovementMeters){state='trip';reason='movement';meters=distance;}
    else if(distance+uncertainty<=minMovementMeters&&dt>=expectedIntervalMs/2){state='stop';reason='low_displacement';meters=0;}
    else reason='quality';
   }
  }
  const sourceId=single&&a.sourceId===b.sourceId?a.sourceId:null;
  if(state==='unknown')unknownMs+=dt;else {observedMs+=dt;estimatedMeters+=meters??0;}
  const prev=slices.at(-1);
  if(prev&&prev.state===state&&prev.reason===reason&&prev.sourceId===sourceId&&prev.endMs===startMs){
   prev.endMs=endMs;if(prev.estimatedMeters!==null)prev.estimatedMeters+=meters??0;
  }else slices.push({state,startMs,endMs,estimatedMeters:meters,sourceId,reason});
 }
 return {slices,estimatedMeters:observedMs===0?null:estimatedMeters,observedMs,unknownMs};
}
