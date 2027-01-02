import type {Pool} from 'pg';
import type {IdentityResult} from './identity.js';
export const stopPath='/api/identity/requests/stop-recording';
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x);
const record=(v:unknown):v is Record<string,unknown>=>!!v&&typeof v==='object'&&!Array.isArray(v);
const labels=(v:unknown):v is string[]=>Array.isArray(v)&&v.length<=1000&&v.every(x=>typeof x==='string'&&x.length>0&&x.length<=180);
const count=(n:unknown):n is number=>typeof n==='number'&&Number.isInteger(n)&&n>=0&&n<=1000;
export function createStopRecording(pool:Pick<Pool,'query'>){
 return async(who:IdentityResult,body:unknown)=>{
  if(who.kind!=='verified')return {code:who.kind==='unauthorized'?401:503,body:{status:'unavailable'}};
  if(!record(body)||!uuid(body.requestId)||!(body.action==='preview'&&Object.keys(body).length===2||
    body.action==='confirm'&&body.confirmed===true&&uuid(body.challenge)&&Object.keys(body).length===4)){
   return {code:400,body:{status:'invalid'}};
  }
  const {rows}=await pool.query('SELECT scc.account_stop_v1($1,$2,$3,$4,$5) AS result',
    [who.subject,who.sessionId,body.requestId,body.action,body.action==='confirm'?body.challenge:null]);
  const r:unknown=rows[0]?.result;
  if(record(r)&&r.status==='denied')return {code:403,body:{status:'denied'}};
  if(record(r)&&(r.status==='review_required'||r.status==='conflict'))return {code:409,body:{status:r.status}};
  if(!record(r)||r.completed!==false)throw Error('invalid confirmation response');
  const base={requestId:body.requestId,completed:false};
  if(r.status==='stopped'&&count(r.vehicles)&&count(r.drafts)&&r.vehicles+r.drafts>0)
   return {code:200,body:{...base,status:'stopped',vehicles:r.vehicles,drafts:r.drafts}};
  if(body.action==='preview'&&r.status==='preview'&&uuid(r.challenge)&&labels(r.vehicles)&&labels(r.drafts)&&r.vehicles.length+r.drafts.length>0)
   return {code:200,body:{...base,status:'preview',challenge:r.challenge,vehicles:r.vehicles,drafts:r.drafts}};
  throw Error('unknown confirmation result');
 };
}
