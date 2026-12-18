import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
type Body=Record<string,unknown>;
type Scope={assignmentId:string}|{organizationId:string;vehicleId:string;periodId:string};
type Query=(sql:string,args:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v);
const exact=(b:Body,k:string[])=>Object.keys(b).length===k.length&&k.every(x=>Object.hasOwn(b,x));
const actions=['explanation','request_clarification','corrected','resolved','reopened'];
const labels=['normal_exception','insufficient_evidence','record_corrected','clarification_needed','new_evidence','other'];
export function createB06Store(query:Query){
 return async(subject:string,session:string,scope:Scope,caseId:string|null,action:string,body:Body)=>{
  try {
   let assignment:string|null=null;
   if('assignmentId' in scope)assignment=scope.assignmentId;
   else{
    const r=await query('SELECT scc.b06_driver_assignment($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result',
     [subject,session,scope.organizationId,scope.vehicleId,scope.periodId]);
    if(!uuid(r.rows[0]?.result))return {status:'denied'};
    assignment=r.rows[0].result;
   }
   const r=await query('SELECT scc.b06_route_review_case($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::jsonb) AS result',
    [subject,session,assignment,caseId,action,JSON.stringify(body)]);
   const result=r.rows[0]?.result;
   if(!result||typeof result!=='object'||!('status' in result))return {status:'unavailable'};
   return result as Body&{status:string};
  }catch{return {status:'unavailable'};}
 };
}
export type B06Store=ReturnType<typeof createB06Store>;
export async function handleB06(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B06Store|undefined,
 read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b06/review';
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
  if(!b)return send(400,{status:'invalid'});
  const scope:Scope|null=uuid(b.assignmentId)?{assignmentId:b.assignmentId}:uuid(b.organizationId)&&uuid(b.vehicleId)&&uuid(b.periodId)?
   {organizationId:b.organizationId,vehicleId:b.vehicleId,periodId:b.periodId}:null;
  const action=b.action;
  if(!scope||!(action==='list'||action==='read'||action==='append'))return send(400,{status:'invalid'});
  const k=['action',...Object.keys(scope)];
  let caseId:string|null=null;
  if(action!=='list'){
   if(!uuid(b.caseId))return send(400,{status:'invalid'});
   caseId=b.caseId;k.push('caseId');
  }
  let body:Body={};
  if(action==='append'){
   k.push('expectedVersion','kind','label','note');
   if(typeof b.expectedVersion!=='number'||!Number.isInteger(b.expectedVersion)||b.expectedVersion<0||b.expectedVersion>99||
    typeof b.kind!=='string'||!actions.includes(b.kind)||typeof b.label!=='string'||!labels.includes(b.label)||
    (b.note!==null&&typeof b.note!=='string'))return send(400,{status:'invalid'});
   if('organizationId' in scope&&b.kind!=='explanation')return send(403,{status:'denied'});
   const note=typeof b.note==='string'?b.note.trim().normalize('NFC')||null:null;
   if(note&&([...note].length>500||/[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]/.test(note)))return send(400,{status:'invalid'});
   body={expectedVersion:b.expectedVersion,kind:b.kind,label:b.label,note};
  }
  if(!exact(b,k))return send(400,{status:'invalid'});
  const result=await store(actor.subject,actor.sessionId,scope,caseId,action,body);
  return send(result.status==='ready'?200:result.status==='denied'?403:result.status==='invalid'?400:result.status==='conflict'?409:503,result);
 }catch{return send(503,{status:'unavailable'});}
}
