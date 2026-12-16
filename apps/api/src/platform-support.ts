import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
type Query=(text:string,values:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
type Row=Record<string,unknown>;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const obj=(v:unknown):v is Row=>!!v&&typeof v==='object'&&!Array.isArray(v);
const exact=(v:Row,keys:string[])=>Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
const oneOf=(v:unknown,choices:string[])=>typeof v==='string'&&choices.includes(v);
const date=(v:unknown)=>typeof v==='string'&&Number.isFinite(Date.parse(v));
const categories=['ACCOUNT','VEHICLE_APP','COMMERCE','PRIVACY','OTHER'];
const states=['OPEN','IN_PROGRESS','RESOLVED','CLOSED'];
function caseRow(v:unknown,list=false):boolean{
 return obj(v)&&exact(v,['id','category','subject','state','createdAt','updatedAt',...(list?['nextAction']:[])])&&(!list||v.nextAction===null||oneOf(v.nextAction,['claim','resolve','close','recover']))&&typeof v.id==='string'&&uuid.test(v.id)&&oneOf(v.category,categories)&&typeof v.subject==='string'&&v.subject.length<=320&&oneOf(v.state,states)&&date(v.createdAt)&&date(v.updatedAt);
}
export function parsePa03Result(v:unknown,kind:'overview'|'list'|'mutation'|'receipt'):Row{
 if(!obj(v))return {status:'unavailable'};
 if(exact(v,['status'])&&oneOf(v.status,['denied','invalid','conflict','limit','unavailable']))return v;
 if(v.status!=='ready')return {status:'unavailable'};
 if(kind==='receipt'&&exact(v,['status','recorded'])&&typeof v.recorded==='boolean')return v;
 if(kind==='list'&&exact(v,['status','items','truncated'])&&Array.isArray(v.items)&&v.items.length<=100&&v.items.every(x=>caseRow(x,true))&&typeof v.truncated==='boolean'&&(!v.truncated||v.items.length===100))return v;
 if(kind==='mutation'&&exact(v,['status','item'])&&caseRow(v.item))return v;
 if(kind==='overview'&&exact(v,['status','asOf','minimumCohort','partners','truncated','membersWithOpenSupport'])&&date(v.asOf)&&v.minimumCohort===5&&typeof v.truncated==='boolean'&&Array.isArray(v.partners)&&v.partners.length<=200&&(!v.truncated||v.partners.length===200)
 &&(v.membersWithOpenSupport===null||(typeof v.membersWithOpenSupport==='number'&&Number.isSafeInteger(v.membersWithOpenSupport)&&v.membersWithOpenSupport>=5))
 &&v.partners.every(p=>obj(p)&&exact(p,['kind','name','state','verification','insuranceKind'])&&typeof p.name==='string'&&p.name.length<=400&&oneOf(p.kind,['SERVICE_PROVIDER','FLEET_ORGANIZATION','INSURANCE_PARTNER'])&&oneOf(p.state,['DRAFT','ACTIVE','RETIRED'])&&(p.kind==='SERVICE_PROVIDER'?oneOf(p.verification,['UNVERIFIED','VERIFIED','REJECTED']):p.verification===null)&&(p.kind==='INSURANCE_PARTNER'?oneOf(p.insuranceKind,['INSURER','BROKER','OTHER']):p.insuranceKind===null)))return v;
 return {status:'unavailable'};
}
export function createPa03Service(query:Query){
 return {
  overview:async(subject:string,session:string):Promise<Row>=>{try{const r=await query('SELECT scc.platform_partner_overview($1::uuid,$2::uuid) AS result',[subject,session]);return parsePa03Result(r.rows[0]?.result,'overview');}catch{return {status:'unavailable'};}},
  support:async(subject:string,session:string,admin:boolean,payload:Row):Promise<Row>=>{try{const r=await query('SELECT scc.platform_support_case($1::uuid,$2::uuid,$3::boolean,$4::jsonb) AS result',[subject,session,admin,JSON.stringify(payload)]);return parsePa03Result(r.rows[0]?.result,payload.action==='list'?'list':payload.action==='receipt'?'receipt':'mutation');}catch{return {status:'unavailable'};}}
 };
}
export type Pa03Service=ReturnType<typeof createPa03Service>;
async function body(req:IncomingMessage):Promise<Row|null>{
 if(!/^application\/json(?:;|$)/i.test(req.headers['content-type']??''))return null;
 try{const chunks:Buffer[]=[];let size=0;for await(const chunk of req){const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);size+=b.length;if(size>4096)return null;chunks.push(b);}const v:unknown=JSON.parse(Buffer.concat(chunks).toString('utf8'));return obj(v)?v:null;}catch{return null;}
}
function validPayload(v:Row,admin:boolean){
 if(v.action==='list')return exact(v,['action']);
 if(v.action==='receipt')return exact(v,['action','requestId'])&&typeof v.requestId==='string'&&uuid.test(v.requestId);
 if(v.action==='create')return !admin&&exact(v,['action','requestId','category','subject','consent'])&&typeof v.requestId==='string'&&uuid.test(v.requestId)&&oneOf(v.category,categories)&&typeof v.subject==='string'&&v.subject.trim().length>=3&&v.subject.length<=320&&v.consent===true;
 return oneOf(v.action,admin?['claim','resolve','close','recover']:['close'])&&exact(v,['action','requestId','caseId','expectedState'])&&typeof v.requestId==='string'&&uuid.test(v.requestId)&&typeof v.caseId==='string'&&uuid.test(v.caseId)&&oneOf(v.expectedState,states.slice(0,3));
}
// Integration hook: invoke before generic routing; identity and existing bounded DB pool are injected.
export async function handlePa03(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:Pa03Service|undefined):Promise<boolean>{
 const path=req.url?.split('?')[0];if(!['/api/admin/partner-overview','/api/admin/support-cases','/api/support-cases'].includes(path??''))return false;
 const overview=path==='/api/admin/partner-overview',admin=path!=='/api/support-cases';
 const send=(code:number,data:Row)=>{res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('Cache-Control','no-store');res.setHeader('X-Content-Type-Options','nosniff');res.writeHead(code);res.end(JSON.stringify(data));return true;};
 if(req.url!==path)return send(400,{error:'invalid_request'});
 if(req.method!==(overview?'GET':'POST'))return send(405,{error:'method_not_allowed'});
 if(overview&&(req.headers['transfer-encoding']||Number(req.headers['content-length']??0)!==0))return send(400,{error:'invalid_request'});
 try{
  const verified=await identity?.verify(req.headers.authorization);
  if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
  if(verified.kind!=='verified')return send(401,{error:'identity_required'});
  if(!service)return send(503,{error:'support_unavailable'});
  const payload=overview?null:await body(req);
  if(!overview&&(!payload||!validPayload(payload,admin)))return send(400,{error:'invalid_request'});
  const result=overview?await service.overview(verified.subject,verified.sessionId):await service.support(verified.subject,verified.sessionId,admin,payload!);
  const status=result.status;
  if(status==='ready')return send(200,result);
  if(status==='denied')return send(403,{error:'support_denied'});
  if(status==='invalid')return send(400,{error:'invalid_request'});
  if(status==='conflict'||status==='limit')return send(409,{error:status==='limit'?'support_limit':'support_conflict'});
  return send(503,{error:'support_unavailable'});
 }catch{return send(503,{error:'support_unavailable'});}
}
