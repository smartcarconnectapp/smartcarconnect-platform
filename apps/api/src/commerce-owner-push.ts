import {createPrivateKey,createPublicKey,sign} from 'node:crypto';
export type PushOutcome='accepted'|'retry'|'expired'|'rejected';
export type CommercePushTransport={publicKey:string;send:(endpoint:string)=>Promise<PushOutcome>};
export function commercePushEndpoint(value:unknown):string|null{
 if(typeof value!=='string'||value.length>2048||!/^https:\/\/[A-Za-z0-9.]+\/[A-Za-z0-9_:/.-]+$/.test(value))return null;
 try{const u=new URL(value);if(u.href!==value||u.username||u.password||u.port||u.search||u.hash)return null;
  if(u.hostname==='fcm.googleapis.com'&&u.pathname.startsWith('/fcm/send/')&&u.pathname.length>10)return value;
  if(u.hostname==='updates.push.services.mozilla.com'&&u.pathname.startsWith('/wpush/v2/')&&u.pathname.length>10)return value;
  if(u.hostname==='web.push.apple.com'&&u.pathname.length>1)return value;
 }catch{}return null;
}
const b64=(s:string)=>Buffer.from(s).toString('base64url');
// RFC 8030/8292: an empty body avoids sending member data, listing IDs, URLs or counts.
export function createCommercePush(env:NodeJS.ProcessEnv,transport:typeof fetch=fetch):CommercePushTransport|undefined{
 return env.SCC_PA02_PUSH_ENABLED==='true'?createEmptyWebPush(env.SCC_PA02_PUSH_PRIVATE_KEY,env.SCC_PA02_PUSH_SUBJECT,'scc-commerce',transport):undefined;
}
export function createEmptyWebPush(privateKey:string|undefined,subject:string|undefined,topic:'scc-commerce'|'scc-route'|'scc-renewal'|'scc-speed'|'scc-stop'|'scc-routine'|'scc-maintenance',transport:typeof fetch=fetch):CommercePushTransport|undefined{
 if(!privateKey||!subject)return undefined;
 if(!/^mailto:[^@\s]+@[^@\s]+\.[^@\s]+$/.test(subject)&&!/^https:\/\/[A-Za-z0-9.-]+(?:\/[A-Za-z0-9_./-]*)?$/.test(subject))return undefined;
 try{
  const key=createPrivateKey(privateKey.replace(/\\n/g,'\n'));
  const jwk=createPublicKey(key).export({format:'jwk'});
  if(jwk.kty!=='EC'||jwk.crv!=='P-256'||!jwk.x||!jwk.y)return undefined;
  const publicKey=Buffer.concat([Buffer.from([4]),Buffer.from(jwk.x,'base64url'),Buffer.from(jwk.y,'base64url')]).toString('base64url');
  return {publicKey,send:async endpoint=>{
   const valid=commercePushEndpoint(endpoint);if(!valid)return 'rejected';
   try{
    const claims=b64(JSON.stringify({typ:'JWT',alg:'ES256'}))+'.'+b64(JSON.stringify({aud:new URL(valid).origin,exp:Math.floor(Date.now()/1000)+3600,sub:subject}));
    const jwt=claims+'.'+sign('sha256',Buffer.from(claims),{key,dsaEncoding:'ieee-p1363'}).toString('base64url');
    const response=await transport(valid,{method:'POST',headers:{Authorization:'vapid t='+jwt+', k='+publicKey,TTL:'300',Urgency:'normal',Topic:topic},redirect:'error',signal:AbortSignal.timeout(5000)});
    const status=response.status;await response.body?.cancel().catch(()=>{});
    if(status===404||status===410)return 'expired';if(status===429||status>=500)return 'retry';
    return status>=200&&status<300?'accepted':'rejected';
   }catch{return 'retry';}
  }};
 }catch{return undefined;}
}
export async function deliverCommerceNotices(push:CommercePushTransport,raw:unknown,finish:(id:string,outcome:PushOutcome)=>Promise<unknown>){
 if(!raw||typeof raw!=='object')return;
 const tasks=(raw as {pushTasks?:unknown}).pushTasks;if(!Array.isArray(tasks))return;
 await Promise.allSettled(tasks.slice(0,3).map(async t=>{
  if(!t||typeof t.claimId!=='string'||!/^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.test(t.claimId))return;
  const endpoint=commercePushEndpoint(t.endpoint);
  const outcome=endpoint?await push.send(endpoint).catch(()=> 'retry' as const):'rejected';
  await finish(t.claimId,outcome);
 }));
}
