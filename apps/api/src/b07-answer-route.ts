import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {projectB02} from './b02-visibility.js';
import {evaluateRoutineRoute} from './b04-routine-route.js';
import {buildOperationalAnswer} from './b07-operational-answer.js';
type Body=Record<string,unknown>;
type Query=(sql:string,args:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
type Inputs=Parameters<typeof buildOperationalAnswer>[0];
type Raw={status:string;serverNow:string;visible:unknown;stopped?:boolean;mode?:string;cases?:Array<Omit<Inputs['review'][number],'topic'>>;
 cost?:Omit<NonNullable<Inputs['cost']>,'validUntilMs'>;routing?:{profile:Parameters<typeof evaluateRoutineRoute>[0];
 points:Parameters<typeof evaluateRoutineRoute>[1];exceptions:Parameters<typeof evaluateRoutineRoute>[2];serverNow:string}};
const policy={maxGapMs:420000,minCoverageMs:180000,maxAccuracyMeters:30};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
export function createB07Store(query:Query){
 return async(subject:string,session:string,assignment:string)=>{
  try {
   const {rows}=await query('SELECT scc.b07_owner_answer($1::uuid,$2::uuid,$3::uuid) AS result',[subject,session,assignment]);
   const raw=rows[0]?.result as Raw|undefined;
   if(raw?.status==='denied')return {status:'denied'} as const;
   if(raw?.status!=='ready'||!Number.isFinite(Date.parse(raw.serverNow)))return {status:'unavailable'} as const;
   const now=Date.parse(raw.serverNow),v=projectB02(raw.visible);
   const state=v.status==='ready'&&typeof v.state==='string'?v.state:'unknown';
   const live=v.status==='ready'&&v.state==='current'&&'lastSeen' in v&&v.lastSeen?
      {state:'current' as const,observedAtMs:Date.parse(v.lastSeen.occurredAt),validUntilMs:Date.parse(v.lastSeen.occurredAt)+v.freshnessLimitSeconds*1000}:null;
   const routeMode=raw.mode==='routine'||raw.mode==='free'?raw.mode:'unknown';
   const route=raw.routing?.profile&&Array.isArray(raw.routing.points)&&Array.isArray(raw.routing.exceptions)?
    evaluateRoutineRoute(raw.routing.profile,raw.routing.points,raw.routing.exceptions,policy,Date.parse(raw.routing.serverNow)):null;
   const routeCheck=route?.status==='within'?'within':route?.status==='exception'?'approved_exception':route?.status==='review'?'review':'unknown';
   const review=(raw.cases??[]).filter(c=>typeof c.key==='string'&&uuid.test(c.key)&&['open','awaiting_context','resolved'].includes(c.state))
     .map(c=>({key:c.key,state:c.state,observedAtMs:c.observedAtMs,validUntilMs:c.validUntilMs,topic:'route_review' as const}));
   const r=buildOperationalAnswer({nowMs:now,tracking:raw.stopped&&state==='inactive'?'intentionally_inactive':live?'active':'unknown',
    visibility:live,routeMode,routeCheck,routeValidUntilMs:typeof route?.toMs==='number'?route.toMs+policy.maxGapMs:undefined,
    review,cost:raw.cost?{...raw.cost,validUntilMs:now+30000}:null});
   const deadlines=[30000,...review.map(e=>e.validUntilMs-now).filter(d=>d>0)];
   if(live)deadlines.push(Math.max(0,live.validUntilMs-now));
   if(typeof route?.toMs==='number'&&route.toMs+policy.maxGapMs>now)deadlines.push(route.toMs+policy.maxGapMs-now);
   return {status:'ready',validForMs:Math.min(...deadlines),...r,visibility:state} as const;
  }catch{return {status:'unavailable'} as const;}
 };
}
export type B07Store=ReturnType<typeof createB07Store>;
export async function handleB07(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B07Store|undefined,
 read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b07/owner-answer';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
  if(actor.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  if(!b||Object.keys(b).length!==1||typeof b.assignmentId!=='string'||!uuid.test(b.assignmentId))return send(400,{status:'invalid'});
  const value=await store(actor.subject,actor.sessionId,b.assignmentId);
  return send(value.status==='ready'?200:value.status==='denied'?403:503,value);
 }catch{return send(503,{status:'unavailable'});}
}
