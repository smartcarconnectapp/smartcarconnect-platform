import {createServer} from 'node:http';
import type {Identity} from './identity.js';
import type {AccountIdentity,AccountRequest,DatabaseHealth} from './database.js';
export function createApi(db:{health:()=>Promise<DatabaseHealth>;establishIdentity?:(subject:string,session:string)=>Promise<AccountIdentity>;requestAccountControl?:(subject:string,session:string,kind:'export'|'delete')=>Promise<AccountRequest>},revision:string,identity?:Identity) {
 return createServer(async(req,res)=>{
  res.setHeader('Content-Type','application/json; charset=utf-8');
  res.setHeader('Cache-Control','no-store');
  res.setHeader('X-Content-Type-Options','nosniff');
  const send=(code:number,data:unknown)=>{res.writeHead(code);res.end(JSON.stringify(data));};
  const path=req.url?.split('?')[0];
  const identityMutation=path==='/api/identity/session'||path==='/api/identity/requests/export'||path==='/api/identity/requests/delete';
  if(identityMutation?req.method!=='POST':req.method!=='GET')return send(405,{error:'method_not_allowed'});
  if(identityMutation&&(req.headers['transfer-encoding']||Number(req.headers['content-length']??0)!==0))return send(400,{error:'unexpected_request_body'});
  if(path==='/api/health/live')return send(200,{status:'live',service:'smartcarconnect-api',revision});
  if(path==='/api/health/ready'){
    const result=await db.health().catch(()=>({status:'unavailable'} as const));
    return send(result.status==='ready'?200:503,{status:result.status,service:'smartcarconnect-api',revision});
  }
  if(path==='/api/identity/config'){
    const config=identity?.config();return config?send(200,config):send(503,{error:'identity_unconfigured'});
  }
  if(identityMutation){
    const result=await identity?.verify(req.headers.authorization);
    if(!result||result.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(result.kind!=='verified')return send(401,{error:'identity_required'});
    if(path==='/api/identity/session'){
      const account=await db.establishIdentity?.(result.subject,result.sessionId);
      if(!account||account.status==='unavailable')return send(503,{error:'identity_unavailable'});
      if(account.status!=='active')return send(401,{error:'identity_required'});
      return send(200,{status:'active',accountId:account.accountId,locale:account.locale,timezone:account.timezone,providers:result.providers});
    }
    const kind=path==='/api/identity/requests/export'?'export':'delete';
    const request=await db.requestAccountControl?.(result.subject,result.sessionId,kind);
    if(!request||request.status==='unavailable')return send(503,{error:'identity_unavailable'});
    if(request.status!=='queued')return send(401,{error:'identity_required'});
    return send(202,{status:'queued',requestId:request.requestId});
  }
  return send(404,{error:'not_found'});
 });
}
