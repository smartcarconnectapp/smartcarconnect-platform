import type {IncomingMessage, ServerResponse} from 'node:http';
import type {Identity} from './identity.js';

type Point={id:string;occurredAt:string;receivedAt:string;latitude:number;longitude:number;accuracyMeters:number|null};
type Query=(text:string,args:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
type Body=Record<string,unknown>;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const clock=(v:unknown)=>typeof v==='string'?Date.parse(v):NaN;
function point(v:unknown,now:number):Point|null {
 if(!v||typeof v!=='object')return null;
 const p=v as Point, at=clock(p.occurredAt), received=clock(p.receivedAt);
 if(typeof p.id!=='string'||!uuid.test(p.id)||!(at<=received&&received<=now)||
    !Number.isFinite(p.latitude)||Math.abs(p.latitude)>90||!Number.isFinite(p.longitude)||Math.abs(p.longitude)>180||
    (p.accuracyMeters!==null&&(!Number.isFinite(p.accuracyMeters)||!(p.accuracyMeters>0))))return null;
 return {id:p.id,occurredAt:p.occurredAt,receivedAt:p.receivedAt,latitude:p.latitude,longitude:p.longitude,accuracyMeters:p.accuracyMeters};
}
export function projectB02(raw:unknown) {
 if(!raw||typeof raw!=='object')return {status:'unavailable'} as const;
 const r=raw as Body;
 if(r.status==='denied')return {status:'denied'} as const;
 const now=clock(r.serverNow);
 if(r.status!=='ready'||!Number.isFinite(now))return {status:'unavailable'} as const;
 const base={status:'ready',source:'personal_phone',motion:'unknown',serverNow:r.serverNow} as const;
 if(r.authority==='unknown'||r.authority==='inactive'||r.authority==='ambiguous')return {...base,state:r.authority};
 const cadence=r.cadenceSeconds;
 if(r.authority!=='active'||typeof cadence!=='number'||!Number.isInteger(cadence)||cadence<=0||!Array.isArray(r.points)||r.points.length>2)return {status:'unavailable'} as const;
 const p=point(r.points[0],now);
 if(!p || p.accuracyMeters===null)return {...base,state:'unknown'} as const;
 const {id:_,...lastSeen}=p;
 const ageSeconds=(now-clock(p.occurredAt))/1000;
 // A freshly received offline upload never becomes live solely because it arrived recently.
 const grace=Math.min(120,Math.max(30,Math.floor(cadence/5)));
 const freshnessLimitSeconds=cadence+grace;
 const state=ageSeconds>2*freshnessLimitSeconds?'no_recent_signal':ageSeconds>freshnessLimitSeconds?'stale':'current';
 const prev=point(r.points[1],now);
 let motion='unknown';
 // Phone motion is an estimate, never a claim about the vehicle. Require overlapping time authority
 // (this SQL only returns one session), adjacent samples and a useful accuracy envelope.
 if(state==='current'&&prev&&prev.id!==p.id&&prev.accuracyMeters!==null&&p.accuracyMeters<=25&&prev.accuracyMeters<=25){
  const dt=(clock(p.occurredAt)-clock(prev.occurredAt))/1000;
  if(dt>=cadence/2&&dt<=freshnessLimitSeconds){
   const rad=Math.PI/180;
   const a=Math.sin((p.latitude-prev.latitude)*rad/2)**2+Math.cos(p.latitude*rad)*Math.cos(prev.latitude*rad)*Math.sin((p.longitude-prev.longitude)*rad/2)**2;
   const distance=12742000*Math.asin(Math.sqrt(Math.max(0,Math.min(1,a))));
   const uncertainty=p.accuracyMeters+prev.accuracyMeters;
   if(distance-uncertainty>50)motion='estimated_moving';
   else if(distance+uncertainty<=30)motion='estimated_stationary';
  }
 }
 return {...base,state,motion,ageSeconds,freshnessLimitSeconds,lastSeen};
}
export type B02Store=ReturnType<typeof createB02Store>;
export function createB02Store(query:Query){
 return async(subject:string,session:string,assignment:string)=>{
  try{
   const {rows}=await query('SELECT scc.b02_android_visibility($1::uuid,$2::uuid,$3::uuid) AS result',[subject,session,assignment]);
   return projectB02(rows[0]?.result);
  }catch{return {status:'unavailable'} as const;}
 };
}
export async function handleB02(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 store:B02Store|undefined,readBody:(req:IncomingMessage)=>Promise<Body|null>){
 if(req.url?.split('?')[0]!=='/api/b02/android/visibility')return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const reply=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!=='/api/b02/android/visibility')return reply(404,{status:'unavailable'});
 if(req.method!=='POST')return reply(405,{status:'invalid'});
 try {
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return reply(503,{status:'unavailable'});
  if(actor.kind!=='verified')return reply(401,{status:'denied'});
  const body=await readBody(req);
  if(!body||Object.keys(body).length!==1||typeof body.assignmentId!=='string'||!uuid.test(body.assignmentId))return reply(400,{status:'invalid'});
  const result=await store(actor.subject,actor.sessionId,body.assignmentId);
  return reply(result.status==='ready'?200:result.status==='denied'?403:503,result);
 }catch{return reply(503,{status:'unavailable'});}
}
