import type {HistoryFix} from './b03-history.js';
type Coordinate={latitude:number;longitude:number};
type Route={id:string;coordinates:readonly Coordinate[];toleranceMeters:number};
type Profile={id:string;mode:'routine'|'free';routes:readonly Route[];effectiveFromMs:number;effectiveToMs:number};
type ExceptionWindow={id:string;profileId:string;fromMs:number;toMs:number};
export type RouteFinding={status:'within'|'free_mode'|'exception'|'review'|'unknown';reason:string;fromMs:number|null;toMs:number|null;
 evidenceIds:string[];reviewKey?:string;exceptionId?:string};
const radians=Math.PI/180;
const wrapped=(degrees:number)=>((degrees+540)%360)-180;
const bounded=(p:Coordinate)=>Number.isFinite(p.latitude)&&Math.abs(p.latitude)<=80&&Number.isFinite(p.longitude)&&Math.abs(p.longitude)<=180;
function corridorDistance(fix:Coordinate,a:Coordinate,b:Coordinate):number{
 const m=6371000*radians,cos=Math.cos(fix.latitude*radians);
 const x=wrapped(a.longitude-fix.longitude)*m*cos,y=(a.latitude-fix.latitude)*m;
 // Unwrap the second endpoint relative to the first; never invent a route across the world.
 const dx=wrapped(b.longitude-a.longitude)*m*cos,dy=(b.latitude-a.latitude)*m;
 const l=dx*dx+dy*dy;
 const t=l?Math.max(0,Math.min(1,-(x*dx+y*dy)/l)):0;
 return Math.hypot(x+t*dx,y+t*dy);
}
export function evaluateRoutineRoute(profile:Profile,fixes:readonly HistoryFix[],exceptions:readonly ExceptionWindow[],
 policy:{maxGapMs:number;minCoverageMs:number;maxAccuracyMeters:number},nowMs:number):RouteFinding {
 const unknown=(reason:string):RouteFinding=>({status:'unknown',reason,fromMs:null,toMs:null,evidenceIds:[]});
 if(!profile.id||!Number.isSafeInteger(nowMs)||!Number.isSafeInteger(profile.effectiveFromMs)||
    !Number.isSafeInteger(profile.effectiveToMs)||nowMs<profile.effectiveFromMs||nowMs>=profile.effectiveToMs||
    !Number.isSafeInteger(policy.minCoverageMs)||policy.minCoverageMs<=0||!Number.isSafeInteger(policy.maxGapMs)||
    policy.maxGapMs<policy.minCoverageMs||!Number.isFinite(policy.maxAccuracyMeters)||policy.maxAccuracyMeters<=0||
    fixes.length>500||exceptions.length>100)return unknown('unsupported_input');
 if(profile.mode==='free')return {status:'free_mode',reason:'no_route_rule',fromMs:null,toMs:null,evidenceIds:[]};
 const ids=new Set(profile.routes.map(r=>r.id));
 if(profile.mode!=='routine'||profile.routes.length<1||profile.routes.length>8||ids.size!==profile.routes.length||profile.routes.some(r=>
    !r.id||!Number.isFinite(r.toleranceMeters)||r.toleranceMeters<25||r.toleranceMeters>3000||
    r.coordinates.length<2||r.coordinates.length>2000||r.coordinates.some((p,i)=>!bounded(p)||
    (i>0&&(Math.abs(p.latitude-r.coordinates[i-1].latitude)>.1||Math.abs(wrapped(p.longitude-r.coordinates[i-1].longitude))>.1)))))
    return unknown('invalid_route');
 const seen=new Map<string,HistoryFix>();
 for(const p of fixes){
  if(!p.id||!p.sourceId||!p.sessionId||!Number.isSafeInteger(p.occurredAtMs))return unknown('invalid_evidence');
  const k=JSON.stringify([p.sourceId,p.id]),q=seen.get(k);
  if(q&&(q.sessionId!==p.sessionId||q.occurredAtMs!==p.occurredAtMs||q.latitude!==p.latitude||q.longitude!==p.longitude||
    q.accuracyMeters!==p.accuracyMeters))return unknown('conflicting_sample');
  seen.set(k,p);
 }
 const ordered=[...seen.values()].sort((a,b)=>a.occurredAtMs-b.occurredAtMs);
 const b=ordered.at(-1),a=ordered.at(-2);
 if(!a||!b||!bounded(a)||!bounded(b)||a.sourceId!==b.sourceId||a.sessionId!==b.sessionId||
    ordered.some(x=>x.occurredAtMs>=a.occurredAtMs&&x!==a&&x!==b)||b.occurredAtMs>nowMs||a.occurredAtMs<profile.effectiveFromMs||
    nowMs-b.occurredAtMs>policy.maxGapMs||b.occurredAtMs-a.occurredAtMs<policy.minCoverageMs||
    b.occurredAtMs-a.occurredAtMs>policy.maxGapMs||
    ![a,b].every(x=>Number.isFinite(x.accuracyMeters)&&x.accuracyMeters>0&&x.accuracyMeters<=policy.maxAccuracyMeters))
  return unknown('insufficient_contiguous_phone_evidence');
 const inside=(p:HistoryFix)=>{
  let uncertainty=false;
  for(const route of profile.routes){
   let minimum=Infinity;
   for(let j=1;j<route.coordinates.length;j++)minimum=Math.min(minimum,corridorDistance(p,route.coordinates[j-1],route.coordinates[j]));
   if(minimum+p.accuracyMeters<=route.toleranceMeters)return 'inside';
   // Keep a small guard band for the local metric instead of treating the corridor edge as exact.
   if(minimum-p.accuracyMeters<=route.toleranceMeters+10)uncertainty=true;
  }
  return uncertainty?'unresolved':'outside';
 };
 const left=inside(a),right=inside(b);
 const slice={fromMs:a.occurredAtMs,toMs:b.occurredAtMs,evidenceIds:[a.id,b.id]};
 if(left==='inside'&&right==='inside')return {...slice,status:'within',reason:'eligible_samples_within_approved_corridor'};
 if(left!=='outside'||right!=='outside')return {...slice,status:'unknown',reason:'transition_or_accuracy_overlap'};
 const exception=exceptions.find(e=>e.profileId===profile.id&&e.id&&Number.isSafeInteger(e.fromMs)&&Number.isSafeInteger(e.toMs)&&
    e.fromMs<=a.occurredAtMs&&b.occurredAtMs<e.toMs);
 if(exception)return {...slice,status:'exception',reason:'approved_interval',exceptionId:exception.id};
 // Stable for retransmission of the same evidence; persistence must still coalesce an ongoing incident.
 return {...slice,status:'review',reason:'phone_samples_outside_all_approved_corridors',
    reviewKey:JSON.stringify([profile.id,a.sourceId,a.sessionId,a.id,b.id])};
}


/**
 * One open review per already-authorized vehicle + profile. Caller must use transaction locking
 * and a scoped uniqueness constraint; a pure decision by itself cannot deduplicate concurrent writes.
 */
export type RouteIncident={id:string;profileId:string;openedAtMs:number;lastEvidenceAtMs:number;clearSinceMs:number|null};
export type RouteIncidentDecision=
 | {action:'none'}
 | {action:'open';evidenceIds:string[];reviewKey:string;atMs:number}
 | {action:'update';id:string;lastEvidenceAtMs:number;clearSinceMs:number|null}
 | {action:'resolve';id:string;atMs:number;reason:'returned_to_corridor'};
export function decideRouteIncident(profileId:string,current:RouteIncident|null,finding:RouteFinding,clearAfterMs:number):RouteIncidentDecision{
 const end=finding.toMs;
 if(!profileId||end===null||!Number.isSafeInteger(end)||!Number.isSafeInteger(clearAfterMs)||clearAfterMs<=0||
    (current&&(current.profileId!==profileId||end<=current.lastEvidenceAtMs)))return {action:'none'};
 if(!current){
  if(finding.status==='review'&&finding.reviewKey&&finding.evidenceIds.length===2)
   return {action:'open',evidenceIds:[...finding.evidenceIds],reviewKey:finding.reviewKey,atMs:end};
  return {action:'none'};
 }
 if(finding.status==='review')return {action:'update',id:current.id,lastEvidenceAtMs:end,clearSinceMs:null};
 if(finding.status==='within'){
  const since=current.clearSinceMs!==null&&finding.fromMs!==null&&finding.fromMs<=current.lastEvidenceAtMs?current.clearSinceMs:end;
  if(end-since>=clearAfterMs)return {action:'resolve',id:current.id,atMs:end,reason:'returned_to_corridor'};
  return {action:'update',id:current.id,lastEvidenceAtMs:end,clearSinceMs:since};
 }
 // Unknown and authorized exceptions never resolve an incident or trigger a new alert.
 // Reset the qualifying return run so an evidence gap cannot be counted as continuous normal use.
 return {action:'update',id:current.id,lastEvidenceAtMs:end,clearSinceMs:null};
}
