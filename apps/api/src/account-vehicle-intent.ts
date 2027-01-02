import type {Pool} from 'pg';
import type {IdentityResult} from './identity.js';

export const vehicleIntentPath='/api/identity/requests/vehicles';
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x);
const record=(v:unknown):v is Record<string,unknown>=>!!v&&typeof v==='object'&&!Array.isArray(v);
const action=(v:unknown)=>v==='transfer'||v==='stop_recording';
const revision=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0&&v<2147483647;
export function createVehicleIntent(pool:Pick<Pool,'query'>){
 return async(who:IdentityResult,body:unknown)=>{
  if(who.kind!=='verified')return {code:who.kind==='unauthorized'?401:503,body:{status:'unavailable'}};
  if(!record(body)||!uuid(body.requestId))return {code:400,body:{status:'invalid'}};
  const save=Object.keys(body).length!==1;
  if(save&&(Object.keys(body).length!==4||!uuid(body.periodId)||!action(body.choice)||!revision(body.revision))){
   return {code:400,body:{status:'invalid'}};
  }
  const {rows}=await pool.query('SELECT scc.account_vehicle_intent_v1($1,$2,$3,$4,$5,$6) AS result',
   [who.subject,who.sessionId,body.requestId,save?body.periodId:null,save?body.choice:null,save?body.revision:null]);
  const r:unknown=rows[0]?.result;
  if(record(r)&&r.status==='denied')return {code:403,body:{status:'denied'}};
  if(record(r)&&r.status==='conflict')return {code:409,body:{status:'conflict'}};
  if(!record(r)||r.status!=='review'||r.completed!==false||r.executionAllowed!==false||
     !revision(r.transferred)||!revision(r.unresolved)||r.retentionReviewRequired!==true||typeof r.historyReview!=='boolean'||
     !Array.isArray(r.vehicles)||r.vehicles.length>1000)throw Error('not available');
  const receipt=r.receipt;
  if(receipt!=null&&(!record(receipt)||!revision(receipt.vehicles)||!revision(receipt.drafts)||
      Number(receipt.vehicles)+Number(receipt.drafts)===0))throw Error('invalid receipt');
  const seen=new Set<string>();
  const vehicles=r.vehicles.map((v:unknown)=>{
   if(!record(v)||typeof v.awaitingAcceptance!=='boolean'||!uuid(v.periodId)||seen.has(v.periodId)||typeof v.label!=='string'||v.label.length>180||
      !['PERSONAL','ORGANIZATION'].includes(v.kind as string)||!revision(v.revision)||
      (v.revision===0?v.choice!==null:!action(v.choice)))throw Error('invalid review');
   seen.add(v.periodId);
   return {periodId:v.periodId,label:v.label,kind:v.kind,choice:v.choice,revision:v.revision,awaitingAcceptance:v.awaitingAcceptance};
  });
  return {code:200,body:{status:'review',requestId:body.requestId,receipt:record(receipt)?{vehicles:receipt.vehicles,drafts:receipt.drafts}:null,vehicles,transferred:r.transferred,unresolved:r.unresolved,historyReview:r.historyReview,retentionReviewRequired:true,executionAllowed:false,completed:false}};
 };
}
