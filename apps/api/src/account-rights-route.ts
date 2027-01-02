import {createDeactivation,deactivatePath} from './account-deactivate.js';
import {stopPath,createStopRecording} from './account-stop.js';
import {createVehicleIntent,vehicleIntentPath} from './account-vehicle-intent.js';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Pool} from 'pg';
import type {Identity} from './identity.js';
import {accountRequestStatusPath,accountRequestCancelPath,createAccountRequestStatus,createAccountRequestCancel,handleAccountRequestStatus,handleAccountRequestCancel} from './account-request-status.js';
import {accountRightsPreparationPath,createAccountRightsPreparation,handleAccountRightsPreparation} from './account-rights-preparation.js';

// Use the existing application pool; never open a second connection or expose internal history.
export function createAccountRightsService(pool:Pick<Pool,'query'>,enableIntent=false,enableStop=false,enableDisable=false){
 return {disable:enableDisable?createDeactivation(pool):undefined,stop:enableIntent&&enableStop?createStopRecording(pool):undefined,intent:enableIntent?createVehicleIntent(pool):undefined,read:createAccountRequestStatus(pool),cancel:createAccountRequestCancel(pool),prepare:createAccountRightsPreparation(pool)};
}
export type AccountRightsService=ReturnType<typeof createAccountRightsService>;
const paths=new Set([accountRequestStatusPath,accountRequestCancelPath,accountRightsPreparationPath]);
// Mount before the shared generic GET/POST gate. Keep the shared bounded JSON reader.
export async function handleAccountRightsRoute(req:IncomingMessage,res:ServerResponse,identity:Pick<Identity,'verify'>|undefined,service:AccountRightsService|undefined,readBody:(req:IncomingMessage)=>Promise<unknown>):Promise<boolean>{
 const path=req.url?.split('?')[0];
 if(!path||(!paths.has(path)&&!(path===deactivatePath&&service?.disable)&&!(path===stopPath&&service?.stop)&&!(path===vehicleIntentPath&&service?.intent)))return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 const expected=path===accountRequestStatusPath?'GET':'POST';
 if(req.method!==expected)return send(405,{error:'method_not_allowed'});
 if(expected==='GET'&&(req.headers['transfer-encoding']||Number(req.headers['content-length']??0)!==0))return send(400,{error:'unexpected_request_body'});
 if(!identity||!service)return send(503,{error:'identity_unavailable'});
 const verify=(header:string|undefined)=>identity.verify(header);
 const body=()=>readBody(req);
 try{
  if(path===deactivatePath&&service.disable){
   const who=await verify(req.headers.authorization);
   const result=await service.disable.act(who,who.kind==='verified'?await body():null);
   return send(result.code,result.body);
  }
  if(path===stopPath&&service.stop){
   const who=await verify(req.headers.authorization);
   const out=await service.stop(who,who.kind==='verified'?await body():null);
   return send(out.code,out.body);
  }
  if(path===vehicleIntentPath&&service.intent){
   const who=await verify(req.headers.authorization);
   const out=await service.intent(who,who.kind==='verified'?await body():null);
   return send(out.code,out.body);
  }
  const result=path===accountRequestStatusPath?await handleAccountRequestStatus(req.method,req.headers.authorization,{verify,read:service.read}):
   path===accountRequestCancelPath?await handleAccountRequestCancel(req.method,req.headers.authorization,{verify,readBody:body,cancel:service.cancel}):
   await handleAccountRightsPreparation(req.method,req.headers.authorization,{verify,readBody:body,prepare:service.prepare});
  return send(result.code,result.body);
 }catch{return send(503,{error:'request_status_unavailable'});}
}
