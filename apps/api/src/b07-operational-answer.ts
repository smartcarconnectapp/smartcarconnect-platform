/** B07 read-only policy. Facts must already be authorized for the selected owner and vehicle. */
type Topic='route_review'|'cost_review'|'maintenance'|'coverage';
type Finding={topic:Topic;key:string;state:'open'|'awaiting_context'|'resolved';observedAtMs:number;validUntilMs:number};
type Visibility={state:'current'|'stale'|'unknown'|'inactive'|'ambiguous'|'no_recent_signal';observedAtMs?:number;validUntilMs?:number};
type Cost={periodFromMs:number;periodToMs:number;validUntilMs:number;verifiedCash:boolean;completeDistance:boolean};
type Input={nowMs:number;tracking:'active'|'intentionally_inactive'|'unknown';visibility:Visibility|null;routeMode:'routine'|'free'|'unknown';
 routeCheck:'within'|'approved_exception'|'review'|'unknown';routeValidUntilMs?:number;review:readonly Finding[];cost:Cost|null};
const priority:Record<Topic,number>={route_review:3,maintenance:3,cost_review:2,coverage:1};
const recency=(a:number,b:number)=>b-a;
export function buildOperationalAnswer(input:Input){
 const now=input.nowMs;
 if(!Number.isSafeInteger(now))throw new RangeError('Invalid observation time');
 const byKey=new Map<string,Finding>();
 for(const f of input.review){
  if(!Object.hasOwn(priority,f.topic)||!f.key||!Number.isSafeInteger(f.observedAtMs)||!Number.isSafeInteger(f.validUntilMs)||
   f.observedAtMs>now||f.validUntilMs<=now||f.validUntilMs<=f.observedAtMs)continue;
  const k=JSON.stringify([f.topic,f.key]),old=byKey.get(k);
  if(!old||f.observedAtMs>old.observedAtMs||f.observedAtMs===old.observedAtMs&&f.state==='resolved')byKey.set(k,f);
 }
 const attention=[...byKey.values()].filter(f=>f.state!=='resolved')
  .sort((a,b)=>priority[b.topic]-priority[a.topic]||recency(a.observedAtMs,b.observedAtMs)||a.key.localeCompare(b.key))
  .map(({topic,state,observedAtMs})=>({topic,state,observedAtMs}));
 const recent=input.visibility?.state==='current'&&Number.isSafeInteger(input.visibility.observedAtMs)&&
  Number.isSafeInteger(input.visibility.validUntilMs)&&input.visibility.observedAtMs!<=now&&input.visibility.validUntilMs!>now;
 const routesSatisfied=input.routeMode==='free'||input.routeMode==='routine'&&
  ['within','approved_exception'].includes(input.routeCheck)&&Number.isSafeInteger(input.routeValidUntilMs)&&input.routeValidUntilMs!>now;
 const pendingRoute=input.routeMode==='routine'&&input.routeCheck==='review'&&Number.isSafeInteger(input.routeValidUntilMs)&&input.routeValidUntilMs!>now;
 const operational=attention.length>0||pendingRoute?'attention':
  input.tracking==='intentionally_inactive'?'intentionally_inactive':
  input.tracking==='active'&&recent&&routesSatisfied?'recent_operational_evidence':'unknown';
 const c=input.cost;
 const currentCost=c&&Number.isSafeInteger(c.periodFromMs)&&Number.isSafeInteger(c.periodToMs)&&Number.isSafeInteger(c.validUntilMs)&&
  c.periodFromMs<c.periodToMs&&c.periodToMs<=now&&c.validUntilMs>now&&c.verifiedCash?c:null;
 // Financial completeness is displayed independently. Routine GPS is not evidence of no maintenance issues.
 return {operational,attention,pendingRoute,source:recent?'phone_only':null,
  cost:currentCost?(currentCost.completeDistance?'comparable':'cash_only'):'unknown'} as const;
}
