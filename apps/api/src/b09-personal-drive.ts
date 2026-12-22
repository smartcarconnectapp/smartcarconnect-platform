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
   ||typeof r.startsAt!=='string'||typeof r.endsAt!=='string'||!(Number.isFinite(Date.parse(r.startsAt))&&(r.endsAt==='infinity'||Date.parse(r.startsAt)<Date.parse(r.endsAt))))return [];
  return [{invitationId:r.invitationId,vehicleId:r.vehicleId,periodId:r.periodId,vehicle:r.vehicle.slice(0,160),
   direction:r.direction,accepted:r.accepted,startsAt:r.startsAt,endsAt:r.endsAt==='infinity'?null:r.endsAt,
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

const linkActions=['link-list','link-create','link-close','link-approve','link-revoke','link-preview','link-request'] as const;
export function createDriverInvitationLinks(mode:unknown,q:Query,companyEnabled=false,directEnabled=false):B09PersonalDrive|undefined{
 if(mode!=='pilot'&&mode!=='all')return;
 return async(subject,session,action,b)=>{
  if(!linkActions.some(x=>x===action))return {status:'invalid'};
  const fn=mode==='all'&&companyEnabled?(directEnabled?'vehicle_driver_invitation_link_direct_action':'vehicle_driver_invitation_link_action'):'driver_invitation_link_action';
  const {rows}=await q('SELECT scc.'+fn+'($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::int,$9::boolean) AS result',
   [subject,session,action.slice(5),b.vehicleId??null,b.periodId??null,b.token??null,b.requestId??null,b.days??null,mode==='pilot']);
  return rows[0]?.result as Body|undefined;
 };
}
const validLinkDays=(days:unknown)=>days===null||typeof days==='number'&&[1,3,7,14,30].includes(days);
export function validDriverInvitationLink(a:unknown,b:Body){
 if(!linkActions.some(x=>x===a))return false;
 const n=Object.keys(b).length;
 if(a==='link-preview'||a==='link-request')return n===2&&uuid(b.token);
 if(!uuid(b.vehicleId)||!uuid(b.periodId))return false;
 if(a==='link-create')return n===4&&validLinkDays(b.days);
 if(a==='link-approve'||a==='link-revoke')return n===4&&uuid(b.requestId);
 return n===3;
}
export async function handleDriverInvitationLinks(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 store:B09PersonalDrive|undefined,read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/vehicles/driver-invitation-links';
 if(req.url?.split('?')[0]!==path)return false;
 const reply=(code:number,b:Body)=>{res.writeHead(code,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(b));return true;};
 if(!store||req.url!==path)return reply(404,{status:'unavailable'});
 if(req.method!=='POST')return reply(405,{status:'invalid'});
 try{
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return reply(503,{status:'unavailable'});
  if(actor.kind!=='verified')return reply(401,{status:'denied'});
  const b=await read(req);
  if(!b||!validDriverInvitationLink(b.action,b))return reply(400,{status:'invalid'});
  const a=String(b.action),r=await store(actor.subject,actor.sessionId,a,b);
  if(r?.status==='denied')return reply(403,{status:'denied'});
  if(r?.status==='conflict')return reply(409,{status:'conflict'});
  if(r?.status==='invalid')return reply(400,{status:'invalid'});
  if(r?.status!=='ready')return reply(503,{status:'unavailable'});
  const ok={status:'ready'};
  if(a==='link-create')return uuid(r.token)?reply(200,{...ok,token:r.token,...(r.direct===true?{direct:true}:{})}):reply(503,{status:'unavailable'});
  if(a==='link-list'){
   if(!Array.isArray(r.requests)||typeof r.open!=='boolean')return reply(503,{status:'unavailable'});
   const requests=(r.requests as Body[]).filter(x=>x&&uuid(x.requestId)&&typeof x.name==='string'&&typeof x.suffix==='string'
    &&/^[0-9a-f]{8}$/i.test(x.suffix)&&(x.state==='pending'||x.state==='approved'))
    .slice(0,50).map(x=>({requestId:x.requestId,name:String(x.name).slice(0,120),suffix:x.suffix,state:x.state,days:validLinkDays(x.days)?x.days:undefined}));
   return reply(200,{...ok,open:r.open,requests,...(r.directEnabled===true?{directEnabled:true,openDirect:r.openDirect===true}:{})});
  }
  if(a==='link-preview'||a==='link-request'){
   if(r.state==='approved'&&uuid(r.invitationId)&&uuid(r.vehicleId)&&uuid(r.periodId)&&(r.endsAt===null||typeof r.endsAt==='string'&&Number.isFinite(Date.parse(r.endsAt))))
    return reply(200,{...ok,state:r.state,invitationId:r.invitationId,vehicleId:r.vehicleId,periodId:r.periodId,endsAt:r.endsAt});
   if((r.state==='new'||r.state==='pending')&&validLinkDays(r.days))
    return reply(200,{...ok,state:r.state,days:r.days,...(r.state==='new'&&r.direct===true?{direct:true}:{})});
   return reply(503,{status:'unavailable'});
  }
  return reply(200,ok);
 }catch{return reply(503,{status:'unavailable'});}
}
