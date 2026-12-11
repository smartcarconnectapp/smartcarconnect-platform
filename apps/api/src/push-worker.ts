import pg from 'pg';
import {createPrivateKey,createPublicKey,sign,verify,timingSafeEqual,type KeyObject} from 'node:crypto';

export type PushTick={status:'complete'|'busy'|'unavailable';scanned:number;accepted:number;rejected:number;unknown:number;cancelled:number;capacity:number};
export type PushWorker={publicKey:string;authenticate:(header:string|undefined)=>boolean;tick:()=>Promise<PushTick>;close:()=>Promise<void>};
const contact='https://smartcarconnect-platform.vercel.app';
const b64=(v:string|Buffer)=>Buffer.from(v).toString('base64url');
export function parsePushEndpoint(value:string):URL|null{
 try{
  if(value.length>2048||!/^https:\/\/(fcm[.]googleapis[.]com\/fcm\/send\/|updates[.]push[.]services[.]mozilla[.]com\/wpush\/v[0-9]+\/|[a-z0-9.-]+[.]push[.]apple[.]com\/)[A-Za-z0-9_~.!%+=:@/-]+$/.test(value))return null;
  const u=new URL(value);
  if(u.protocol!=='https:'||u.username||u.password||u.port||u.search||u.hash||u.pathname.length<2)return null;
  if(u.hostname==='fcm.googleapis.com'&&u.pathname.startsWith('/fcm/send/')||u.hostname==='updates.push.services.mozilla.com'&&/^\/wpush\/v[0-9]+\/.+/.test(u.pathname)||/^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.push\.apple\.com$/.test(u.hostname))return u;
  return null;
 }catch{return null;}
}
export function loadVapid(jwkText:string,publicKey:string){
 const jwk=JSON.parse(jwkText);
 if(jwk.kty!=='EC'||jwk.crv!=='P-256'||!['x','y','d'].every(k=>typeof jwk[k]==='string'&&/^[A-Za-z0-9_-]{43}$/.test(jwk[k])&&Buffer.from(jwk[k],'base64url').length===32))throw Error('invalid VAPID key');
 const pub=b64(Buffer.concat([Buffer.from([4]),Buffer.from(jwk.x,'base64url'),Buffer.from(jwk.y,'base64url')]));
 if(pub!==publicKey)throw Error('VAPID key mismatch');
 const key=createPrivateKey({key:jwk,format:'jwk'}),probe=Buffer.from('scc-vapid-proof');
 const sig=sign('sha256',probe,{key,dsaEncoding:'ieee-p1363'});
 if(!verify('sha256',probe,{key:createPublicKey({key:{kty:'EC',crv:'P-256',x:jwk.x,y:jwk.y},format:'jwk'}),dsaEncoding:'ieee-p1363'},sig))throw Error('VAPID key mismatch');
 return {key,publicKey:pub};
}
export function vapidAuthorization(endpoint:URL,key:KeyObject,publicKey:string,now=Date.now()){
 const token=b64(JSON.stringify({typ:'JWT',alg:'ES256'}))+'.'+b64(JSON.stringify({aud:endpoint.origin,exp:Math.floor(now/1000)+600,sub:contact}));
 const signature=sign('sha256',Buffer.from(token),{key,dsaEncoding:'ieee-p1363'});
 return 'vapid t='+token+'.'+b64(signature)+', k='+publicKey;
}
// RFC 8030/8292 empty-payload wakeup; the service worker shows a fixed generic message.
// No endpoint, token, key, car details or response body is logged or exposed to a browser.
export async function sendWakeup(raw:string,topic:string,key:KeyObject,publicKey:string,request:typeof fetch=fetch):Promise<number|null>{
 const endpoint=parsePushEndpoint(raw);
 if(!endpoint||!(/^[0-9a-f]{32}$/.test(topic)))return null;
 try{
  const r=await request(endpoint,{method:'POST',headers:{Authorization:vapidAuthorization(endpoint,key,publicKey),TTL:'60',Urgency:'normal',Topic:topic},redirect:'error',signal:AbortSignal.timeout(6000)});
  const status=r.status;try{await r.body?.cancel();}catch{}return status>=100&&status<=599?status:null;
 }catch{return null;}
}
export function createPushWorker(env:NodeJS.ProcessEnv):PushWorker|undefined{
 if(env.SCC_PUSH_CRON_ENABLED!=='true')return undefined;
 try{
  const raw=env.SCC_PUSH_WORKER_DATABASE_URL??'',parsed=new URL(raw),secret=env.SCC_PUSH_CRON_SECRET??'',ca=env.DATABASE_CA_PEM??'';
  if(env.SCC_ENV!=='dev'||!['postgresql:','postgres:'].includes(parsed.protocol)||!/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(parsed.hostname)||parsed.port!=='5432'||parsed.pathname!=='/postgres'||decodeURIComponent(parsed.username)!=='scc_notification_worker.dlgqnjsyseshrsetdvte'||parsed.search||parsed.hash||!ca||!(/^[A-Za-z0-9_-]{43,128}$/.test(secret)))throw Error('invalid worker boundary');
  const {key,publicKey}=loadVapid(env.SCC_PUSH_PRIVATE_JWK??'',env.SCC_PUSH_PUBLIC_KEY??'');
  const pool=new pg.Pool({connectionString:raw,max:1,connectionTimeoutMillis:5000,idleTimeoutMillis:10000,statement_timeout:5000,query_timeout:7000,idle_in_transaction_session_timeout:15000,ssl:{ca,rejectUnauthorized:true}});
  pool.on('error',()=>console.warn('A07 notification worker idle connection failed'));
  let running=false;
  const empty=(status:PushTick['status']):PushTick=>({status,scanned:0,accepted:0,rejected:0,unknown:0,cancelled:0,capacity:0});
  return {publicKey,authenticate(header){if(!header)return false;const actual=Buffer.from(header),expected=Buffer.from('Bearer '+secret);return actual.length===expected.length&&timingSafeEqual(actual,expected);},
   async tick(){
    if(running)return empty('busy');running=true;const counts=empty('complete');
    try{
     // Bounded private DEV: at most four accounts per hourly run, one attempt per account.
     for(let n=0;n<4;n++){
      const claim=(await pool.query('SELECT scc.a07_push_next() AS result')).rows[0]?.result;
      if(claim?.status==='empty')break;
      counts.scanned++;
      if(claim?.status==='capacity'){counts.capacity++;continue;}
      if(claim?.status==='idle')continue;
      if(claim?.status!=='claimed'||typeof claim.deliveryId!=='string'||!(/^[0-9a-f-]{36}$/.test(claim.deliveryId)))throw Error('invalid claim');
      const client=await pool.connect();let committed=false;
      try{
       await client.query('BEGIN');
       const auth=(await client.query('SELECT scc.a07_push_authorize($1::uuid) AS result',[claim.deliveryId])).rows[0]?.result;
       if(auth?.status==='denied'){await client.query('COMMIT');committed=true;counts.cancelled++;continue;}
       if(auth?.status!=='ready'||typeof auth.endpoint!=='string'||typeof auth.topic!=='string')throw Error('invalid authorization');
       const http=await sendWakeup(auth.endpoint,auth.topic,key,publicKey);
       const final=(await client.query('SELECT scc.a07_push_finish($1::uuid,$2::int) AS result',[claim.deliveryId,http])).rows[0]?.result;
       if(final?.status!=='recorded')throw Error('delivery reconciliation required');
       await client.query('COMMIT');committed=true;
       if(final.outcome==='PROVIDER_ACCEPTED')counts.accepted++;else if(final.outcome==='UNKNOWN')counts.unknown++;else counts.rejected++;
      }finally{
       if(!committed){try{await client.query('ROLLBACK');}catch{}client.release(true);}else client.release();
      }
     }
    }catch{counts.status='unavailable';console.warn('A07 bounded worker requires reconciliation');}
    finally{running=false;}
    return counts;
   },close:()=>pool.end()};
 }catch{console.warn('A07 notification worker configuration unavailable');return undefined;}
}
