import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
type Fields=Record<string,unknown>;
type Identity={verify(header:string|undefined):Promise<{kind:string;subject?:string;sessionId?:string}>};
export type HomeShareQuery=(text:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const id=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const handset=/^Bearer (sccad1\.([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\.[A-Za-z0-9_-]{43})$/;
const uuid=(v:unknown):v is string=>typeof v==='string'&&v.length===36&&id.test(v);
const sameKeys=(p:Fields,keys:string[])=>Object.keys(p).length===keys.length&&keys.every(k=>Object.hasOwn(p,k));
type Kind='PERSONAL'|'PERSONAL_GUEST'|'COMPANY';
const kind=(v:unknown):v is Kind=>v==='PERSONAL'||v==='PERSONAL_GUEST'||v==='COMPANY';
const action=(v:unknown):v is 'start'|'stop'=>v==='start'||v==='stop';
export const isAuthorizedCompanyHomeShareEnabled=(env:NodeJS.ProcessEnv=process.env)=>
 env.SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED==='true'&&env.SCC_COMPANY_GRANT_GPS_ENABLED==='true'&&
 env.SCC_B09_COMPANY_PHONE_LOCATION_ENABLED==='true';

/** The allowlisted pilot is the default; expanded access still uses exact SQL authority and a linked device. */
export async function handleHomeShareHandoff(
 req:IncomingMessage,res:ServerResponse,mode:'context'|'issue'|'claim',identity:Identity|undefined,query:HomeShareQuery|undefined,
 readBody:(req:IncomingMessage)=>Promise<Fields|null>,pilotSubject:string|undefined,
 authorizedAccountsEnabled=process.env.SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED==='true',
 companyGrantEnabled=isAuthorizedCompanyHomeShareEnabled(),
 edgeArchiveAllowed:(device:string,vehicle:string)=>boolean=()=>false,
 routineEnabled=false,
){
 function send(status:number,result:Fields){
  res.writeHead(status,{'Cache-Control':'no-store','Content-Type':'application/json; charset=utf-8'});
  res.end(JSON.stringify(result));
 }
 const pilotConfigured=uuid(pilotSubject);
 const authorizedCompany=authorizedAccountsEnabled&&companyGrantEnabled;
 if(!query||(!pilotConfigured&&!authorizedAccountsEnabled)||req.method!=='POST')return send(404,{status:'unavailable'});
 try{
  if(mode==='issue'||mode==='context'){
   if(req.headers.origin!=='https://smartcarconnect.vercel.app')return send(403,{status:'denied'});
   const who=await identity?.verify(req.headers.authorization);
   if(!who||who.kind==='unavailable')return send(503,{status:'unavailable'});
   if(who.kind!=='verified'||!uuid(who.subject)||!uuid(who.sessionId))return send(401,{status:'denied'});
   const isPilot=pilotConfigured&&who.subject===pilotSubject;
   if(!isPilot&&!authorizedAccountsEnabled)return send(403,{status:'denied'});
   const p=await readBody(req);
   if(!isPilot&&p?.kind==='COMPANY'&&!authorizedCompany)return send(403,{status:'denied'});
   const legacyAllowed=isPilot||(authorizedAccountsEnabled&&(p?.kind==='PERSONAL'||p?.kind==='PERSONAL_GUEST'));
   if(mode==='context'){
    if(!p||!sameKeys(p,['kind','vehicleId','periodId','scopeId'])||!kind(p.kind)||!uuid(p.vehicleId)||!uuid(p.periodId)||!uuid(p.scopeId))
      return send(400,{status:'invalid'});
    let c:Fields|null|undefined;
    if(authorizedCompany&&p.kind==='COMPANY'){
      const {rows}=await query('SELECT scc.home_share_company_grant_context($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result',
        [who.subject,who.sessionId,p.vehicleId,p.periodId,p.scopeId]);
      c=rows[0]?.result as Fields|null|undefined;
    }
    if(!c&&legacyAllowed){
      const {rows}=await query('SELECT scc.home_share_context($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid) AS result',
        [who.subject,who.sessionId,p.kind,p.vehicleId,p.periodId,p.scopeId]);
      c=rows[0]?.result as Fields|null|undefined;
    }
    if(!c||c.status!=='ready'||typeof c.recipient!=='string'||c.recipient.length<1||c.recipient.length>120||
       (c.deviceId!==null&&!uuid(c.deviceId))||(p.kind==='PERSONAL_GUEST'?!uuid(c.audienceOwnerId):c.audienceOwnerId!==null)||
       (c.sharingState!=='sharing'&&c.sharingState!=='stopped'&&c.sharingState!=='unavailable'))return send(403,{status:'denied'});
    return send(200,{status:'ready',recipient:c.recipient,deviceId:c.deviceId,audienceOwnerId:c.audienceOwnerId,sharingState:c.sharingState});
   }
   if(!p||!sameKeys(p,['deviceId','kind','vehicleId','periodId','scopeId','action','audienceOwnerId','consent'])||
      !uuid(p.deviceId)||!kind(p.kind)||!uuid(p.vehicleId)||!uuid(p.periodId)||!uuid(p.scopeId)||!action(p.action)||
      (p.kind==='PERSONAL_GUEST'?!uuid(p.audienceOwnerId):p.audienceOwnerId!==null)||
      (p.action==='start'?p.consent!==true:p.consent!==false))return send(400,{status:'invalid'});
   let requestId:unknown;
   if(authorizedCompany&&p.kind==='COMPANY'){
    const {rows}=await query('SELECT scc.home_share_company_grant_issue($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::text,$8::boolean) AS result',
      [who.subject,who.sessionId,p.deviceId,p.vehicleId,p.periodId,p.scopeId,p.action,p.consent]);
    requestId=rows[0]?.result;
   }
   if(!uuid(requestId)&&legacyAllowed){
    const {rows}=await query('SELECT scc.home_share_issue($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::uuid,$7::uuid,$8::text,$9::uuid,$10::boolean) AS result',
     [who.subject,who.sessionId,p.deviceId,p.kind,p.vehicleId,p.periodId,p.scopeId,p.action,p.audienceOwnerId,p.consent]);
    requestId=rows[0]?.result;
   }
   return uuid(requestId)?send(200,{status:'ready',requestId}):send(403,{status:'denied'});
  }
  const auth=req.headers.authorization;
  const match=typeof auth==='string'&&!/[\r\n]/.test(auth)?handset.exec(auth):null;
  if(!match)return send(401,{status:'denied'});
  const p=await readBody(req);
  if(!p||!sameKeys(p,['requestId'])||!uuid(p.requestId))return send(400,{status:'invalid'});
  const digest=createHash('sha256').update(match[1],'utf8').digest('hex');
  let c:Fields|null|undefined;
  if(authorizedCompany){
   const {rows}=await query('SELECT scc.home_share_company_grant_claim($1::uuid,$2::uuid,$3::text) AS result',[p.requestId,match[2],digest]);
   c=rows[0]?.result as Fields|null|undefined;
   if(c&&(c.kind!=='COMPANY'||c.audienceOwnerId!==null))return send(403,{status:'denied'});
  }
  if(!c&&(pilotConfigured||authorizedAccountsEnabled)){
   const {rows}=await query('SELECT scc.home_share_claim($1::uuid,$2::uuid,$3::text) AS result',[p.requestId,match[2],digest]);
   c=rows[0]?.result as Fields|null|undefined;
   // Legacy company requests are only issued by the separately configured pilot.
   if(c?.kind==='COMPANY'&&!pilotConfigured)return send(403,{status:'denied'});
  }
  if(!c||!kind(c.kind)||!uuid(c.vehicleId)||!uuid(c.periodId)||!uuid(c.scopeId)||!action(c.action)||
     (c.kind==='PERSONAL_GUEST'?!uuid(c.audienceOwnerId):c.audienceOwnerId!==null))return send(403,{status:'denied'});
  let routineOffer=false;
  if(routineEnabled&&c.action==='start'&&edgeArchiveAllowed(match[2],c.vehicleId)){
   try{routineOffer=(await query('SELECT scc.gps_routine_claim_offer_v1($1::uuid,$2::uuid,$3::text) AS result',[p.requestId,match[2],digest])).rows[0]?.result===true;}catch{/* Ordinary sharing remains available. */}
  }
  return send(200,{status:'ready',command:{kind:c.kind,vehicleId:c.vehicleId,periodId:c.periodId,scopeId:c.scopeId,action:c.action,audienceOwnerId:c.audienceOwnerId,...(edgeArchiveAllowed(match[2],c.vehicleId)&&c.action==='start'?{edgeArchiveVersion:1}:{}),...(routineOffer?{routineRouteVersion:1}:{})}});
 }catch{return send(503,{status:'unavailable'});}
}
