import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
type Body=Record<string,unknown>;
type Query=(text:string,args:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const uuid=(s:unknown):s is string=>typeof s==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(s);
const instant=(s:unknown):s is string=>typeof s==='string'&&/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(s)&&Number.isFinite(Date.parse(s))&&new Date(s).toISOString()===s;
export function createB09PersonalDrive(q:Query){
 return async(subject:string,session:string,action:string,b:Body)=>{
  const {rows}=await q('SELECT scc.b09_personal_drive_invitation_action($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,NULL,$8::timestamptz,$9::uuid) AS result',
   [subject,session,action,b.invitationId??null,b.vehicleId??null,b.scopeId??null,b.inviteeId??null,b.endsAt??null,b.periodId??null]);
  return rows[0]?.result as Body|undefined;
 };
}
export type B09PersonalDrive=ReturnType<typeof createB09PersonalDrive>;
/** Separate production gate; wider dev mutations are never used in a scoped trial. */
export function createEmployeeInvitationTrial(env:NodeJS.ProcessEnv,q:Query):B09PersonalDrive|undefined{
 if(!['dev','production'].includes(env.SCC_ENV??'')||env.SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED!=='true'||env.SCC_B09_PERSONAL_DRIVE_ENABLED==='true')return;
 return async(subject,session,action,b)=>{
  if(!['list','issue','accept','revoke'].includes(action))return {status:'denied'};
  const {rows}=await q('SELECT scc.android_employee_invitation_action($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::timestamptz,$9::uuid) AS result',
   [subject,session,action,b.invitationId??null,b.vehicleId??null,b.scopeId??null,b.inviteeId??null,b.endsAt??null,b.periodId??null]);
  return rows[0]?.result as Body|undefined;
 };
}
function safeInvitations(value:unknown){
 if(!Array.isArray(value))return null;
 return (value as unknown[]).slice(0,100).flatMap(x=>{
  if(!x||typeof x!=='object')return [];
  const r=x as Body;
  if(!uuid(r.invitationId)||!uuid(r.vehicleId)||!uuid(r.periodId)||typeof r.vehicle!=='string'
   ||(r.direction!=='incoming'&&r.direction!=='outgoing')||typeof r.accepted!=='boolean'
   ||typeof r.startsAt!=='string'||typeof r.endsAt!=='string'||!(Date.parse(r.startsAt)<Date.parse(r.endsAt)))return [];
  return [{invitationId:r.invitationId,vehicleId:r.vehicleId,periodId:r.periodId,vehicle:r.vehicle.slice(0,160),
   direction:r.direction,accepted:r.accepted,startsAt:r.startsAt,endsAt:r.endsAt,
   ...(r.direction==='outgoing'&&typeof r.recipientSuffix==='string'&&/^[0-9a-f]{8}$/i.test(r.recipientSuffix)?{recipientSuffix:r.recipientSuffix}:{})}];
 });
}
export async function handleB09PersonalDrive(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 store:B09PersonalDrive|undefined,read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b09/personal-drive';
 if(req.url?.split('?')[0]!==path)return false;
 const reply=(code:number,b:Body)=>{res.writeHead(code,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(b));return true;};
 if(!store||req.url!==path)return reply(404,{status:'unavailable'});
 if(req.method!=='POST')return reply(405,{status:'invalid'});
 try{
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return reply(503,{status:'unavailable'});
  if(actor.kind!=='verified')return reply(401,{status:'denied'});
  const b=await read(req),a=b?.action;
  if(!b||!(a==='list'||a==='issue'||a==='accept'||a==='revoke'))return reply(400,{status:'invalid'});
  const keys=Object.keys(b);
  if(a==='list'?keys.length!==1:
    a==='issue'?(keys.length!==7||!uuid(b.invitationId)||!uuid(b.vehicleId)||!uuid(b.scopeId)||!uuid(b.periodId)||!uuid(b.inviteeId)||!instant(b.endsAt)):
     keys.length!==2||!uuid(b.invitationId))return reply(400,{status:'invalid'});
  const payload=a==='list'?b:{...b,invitationId:String(b.invitationId).toLowerCase()};
  const r=await store(actor.subject,actor.sessionId,a,payload);
  if(r?.status==='denied')return reply(403,{status:'denied'});
  if(r?.status==='conflict')return reply(409,{status:'conflict'});
  if(r?.status==='invalid')return reply(400,{status:'invalid'});
  if(r?.status!=='ready')return reply(503,{status:'unavailable'});
  if(a==='list'){
   const invitations=safeInvitations(r.invitations);
   const scope=r.issuerScope as Body|null|undefined;
   const issuerScope=scope&&uuid(scope.vehicleId)&&uuid(scope.periodId)&&uuid(scope.scopeId)?
    {vehicleId:scope.vehicleId,periodId:scope.periodId,scopeId:scope.scopeId}:null;
   return invitations?reply(200,{status:'ready',invitations,...(Object.hasOwn(r,'issuerScope')?{issuerScope}:{})}):reply(503,{status:'unavailable'});
  }
  if(r.invitationId!==payload.invitationId)return reply(503,{status:'unavailable'});
  return reply(200,{status:'ready',invitationId:r.invitationId});
 }catch{return reply(503,{status:'unavailable'});}
}
