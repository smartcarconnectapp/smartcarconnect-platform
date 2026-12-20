import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
type Body=Record<string,unknown>;
export type PersonalNotifications=(subject:string,session:string,vehicle:string,details:Body)=>Promise<unknown>;
const uuid=(value:unknown):value is string=>typeof value==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(value);
const row=(x:unknown):Body|null=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Body:null;
const paths=new Set(['/api/notifications/list','/api/notifications/record']);
const detailFields=new Set(['action','category','enabled','daysBefore','quietStart','quietEnd','expectedRevision','reminderId']);

export async function handlePersonalNotifications(req:IncomingMessage,res:ServerResponse,identity:Pick<Identity,'verify'>|undefined,store:PersonalNotifications|undefined,readBody:(req:IncomingMessage)=>Promise<unknown>){
 const path=req.url?.split('?')[0];
 if(!path||!paths.has(path))return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:Body)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const verified=await identity?.verify(req.headers.authorization);
  if(!verified||verified.kind==='unavailable')return send(503,{status:'unavailable'});
  if(verified.kind!=='verified')return send(401,{status:'denied'});
  const body=row(await readBody(req)), details=row(body?.details);
  if(!body||Object.keys(body).length!==3||!uuid(body.vehicleId)||!uuid(body.periodId)||!details||Object.keys(details).some(key=>!detailFields.has(key)))return send(400,{status:'invalid'});
  const action=details.action;
  if(path.endsWith('/list')?action!=='list'||Object.keys(details).length!==1:action!=='setPreference'&&action!=='ack')return send(400,{status:'invalid'});
  const result=row(await store(verified.subject,verified.sessionId,body.vehicleId,{...details,periodId:body.periodId.toLowerCase()}));
  if(result?.status==='denied')return send(403,{status:'denied'});
  if(result?.status==='invalid')return send(400,{status:'invalid'});
  if(result?.status!=='ready'||result.channel!=='IN_APP'||result.vehicleId!==body.vehicleId.toLowerCase()||result.periodId!==body.periodId.toLowerCase()||!Array.isArray(result.preferences)||!Array.isArray(result.reminders))return send(503,{status:'unavailable'});
  return send(200,{status:'ready',channel:'IN_APP',vehicleId:result.vehicleId,periodId:result.periodId,asOf:result.asOf,preferences:result.preferences,reminders:result.reminders});
 }catch{return send(503,{status:'unavailable'});}
}
