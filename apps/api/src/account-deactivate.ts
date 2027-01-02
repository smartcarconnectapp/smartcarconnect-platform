import type {Pool} from 'pg';
import type {Identity,IdentityResult} from './identity.js';
type DB=Pick<Pool,'query'>;
export const deactivatePath='/api/identity/requests/deactivate';
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x);
const object=(x:unknown):x is Record<string,unknown>=>x!==null&&typeof x==='object'&&!Array.isArray(x);
export function createDeactivation(db:DB){
 return {
  wrap:(identity:Identity):Identity=>({...identity,verify:async header=>{
   const who=await identity.verify(header);
   if(who.kind!=='verified')return who;
   try{
    const {rows}=await db.query('SELECT scc.session_account_enabled_v1($1,$2) AS enabled',[who.subject,who.sessionId]);
    return rows.length===1&&rows[0]?.enabled===true?who:{kind:'unauthorized'};
   }catch{return {kind:'unavailable'};}
  }}),
  act:async(who:IdentityResult,b:unknown)=>{
   if(who.kind!=='verified')return {code:who.kind==='unauthorized'?401:503,body:{status:'unavailable'}};
   const gps=object(b)&&Object.hasOwn(b,'clearServerGps')&&b.clearServerGps===true;
   const extra=gps?1:0;
   if(!object(b)||!((b.action==='preview'&&Object.keys(b).length===1+extra)||
    (b.action==='confirm'&&b.confirmed===true&&uuid(b.challenge)&&Object.keys(b).length===3+extra)))
    return {code:400,body:{status:'invalid'}};
   const {rows}=await db.query('SELECT scc.account_deactivate_v1($1,$2,$3,$4) AS result',
     [who.subject,who.sessionId,gps?b.action+'_gps':b.action,b.action==='confirm'?b.challenge:null]);
   const result:unknown=rows[0]?.result;
   if(!object(result)||rows.length!==1)throw Error('deactivation unavailable');
   if(result.status==='denied')return {code:403,body:{status:'denied'}};
   if(result.status==='conflict')return {code:409,body:{status:'conflict'}};
   if(result.status==='review'&&['organization','vehicles','processing'].includes(String(result.reason)))
    return {code:409,body:{status:'review',reason:String(result.reason)}};
   if(result.status==='preview'&&result.deleted===false&&b.action==='preview'&&uuid(result.challenge))
    return {code:200,body:{status:'preview',challenge:result.challenge,deleted:false}};
   if(result.status==='disabled'&&result.deleted===false&&b.action==='confirm')
    return {code:200,body:{status:'disabled',deleted:false}};
   throw Error('unexpected status');
  }
 };
}
