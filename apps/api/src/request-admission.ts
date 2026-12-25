import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {performance} from 'node:perf_hooks';

// Process-local overload backpressure, NOT authentication or a DDoS firewall.
// No IP buckets: proxy headers are untrusted and company/mobile NAT shares IPs.
// Only hashed bearer keys are retained in bounded in-flight counters and
// short-lived rate buckets; no retry queues, identity cache, raw tokens, IPs,
// URLs or GPS coordinates are stored/logged. Rate keys are not identity proof.
type Lane='web'|'phone'|'public'|'ready';
type Limit={concurrent:number;burst:number;perSecond:number;perCredential:number;credentialBurst?:number;credentialPerSecond?:number};
const limits:Record<Lane,Limit>={
 web:{concurrent:32,burst:120,perSecond:60,perCredential:12,credentialBurst:60,credentialPerSecond:10},
 phone:{concurrent:24,burst:120,perSecond:60,perCredential:4,credentialBurst:12,credentialPerSecond:1},
 public:{concurrent:8,burst:40,perSecond:15,perCredential:0},
 ready:{concurrent:2,burst:4,perSecond:1,perCredential:0}
};
const gpsPaths=new Set(['/api/vehicles/personal-phone-location','/api/vehicles/company-phone-location','/api/vehicles/personal-guest-phone-location','/api/b09/durable-device/verify','/api/b09/durable-device/rotate','/api/vehicles/owner-edge-archive-claim']);
const handset=/^sccad1\.[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\.[A-Za-z0-9_-]{43}$/;
const jwt=/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const legacy=/^\/api\/b01\/android\/(verify|start|permit|ingest|stop|rotate|withdraw)$/;
const historyCap=2048,historyIdleMs=300_000;
type Rate={tokens:number;last:number};
const limitedResponses=new WeakSet<ServerResponse>();
export const wasAdmissionLimited=(res:ServerResponse)=>limitedResponses.has(res);
function reject(req:IncomingMessage,res:ServerResponse,status:413|503){
 if(status===503){limitedResponses.add(res);res.setHeader('Retry-After','2');}
 // No draining an attacker-controlled upload after a refusal; close this HTTP/1 connection.
 res.shouldKeepAlive=false;
 res.writeHead(status,{'Connection':'close','Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
 res.end(JSON.stringify(status===503?{status:'unavailable',error:'temporarily_busy'}:{status:'invalid',error:'request_too_large'}));
}
export function createRequestAdmission(clock:()=>number=()=>performance.now()){
 const initial=clock();
 const lanes=Object.fromEntries(Object.entries(limits).map(([k,v])=>[k,{active:0,tokens:v.burst,last:initial,keys:new Map<string,number>(),history:new Map<string,Rate>()}])) as Record<Lane,{active:number;tokens:number;last:number;keys:Map<string,number>;history:Map<string,Rate>}>;
 function enter(req:IncomingMessage,res:ServerResponse):(()=>void)|null{
  const length=Number(req.headers['content-length']??0);
  // Largest existing JSON reader is the 710,000-byte odometer evidence upload.
  if(length>710_000){reject(req,res,413);return null;}
  const path=req.url?.split('?')[0]??'';
  if(req.method==='GET'&&!req.headers['transfer-encoding']&&length===0&&(path==='/api/health/live'||path==='/api/identity/config'))return ()=>{};
  const raw=req.headers.authorization;
  const bearer=typeof raw==='string'&&raw.length<=12007?raw.match(/^Bearer ([^\s]+)$/i)?.[1]:undefined;
  const normal=Boolean(bearer&&jwt.test(bearer));
  const phone=Boolean(req.method==='POST'&&bearer&&((gpsPaths.has(path)&&handset.test(bearer))||(legacy.test(path)&&bearer.length<=128)));
  const lane:Lane=path==='/api/health/ready'&&req.method==='GET'?'ready':phone?'phone':normal?'web':'public';
  const l=limits[lane],s=lanes[lane];
  const now=Math.max(s.last,clock());s.tokens=Math.min(l.burst,s.tokens+(now-s.last)*l.perSecond/1000);s.last=now;
  if(s.active>=l.concurrent||s.tokens<1){reject(req,res,503);return null;}
  const key=l.perCredential&&bearer?createHash('sha256').update(bearer).digest('hex'):null;
  if(key&&(s.keys.get(key)??0)>=l.perCredential){reject(req,res,503);return null;}
  if(key&&l.credentialBurst&&l.credentialPerSecond){
   // LRU bounded to 2,048 fingerprints per credential lane. Rotating tokens
   // cannot grow memory or bypass the lane-wide cap; never evict active counts.
   for(let i=0;i<8;i++){const oldest=s.history.entries().next().value;if(!oldest||now-oldest[1].last<historyIdleMs)break;s.history.delete(oldest[0]);}
   const previous=s.history.get(key);
   const rate={tokens:previous?Math.min(l.credentialBurst,previous.tokens+Math.max(0,now-previous.last)*l.credentialPerSecond/1000):l.credentialBurst,last:now};
   if(previous)s.history.delete(key);else if(s.history.size>=historyCap){const oldest=s.history.keys().next().value;if(oldest!==undefined)s.history.delete(oldest);}
   s.history.set(key,rate);
   if(rate.tokens<1){reject(req,res,503);return null;}
   rate.tokens--;
  }
  s.tokens--;s.active++;
  if(key)s.keys.set(key,(s.keys.get(key)??0)+1);
  let finished=false;
  return ()=>{if(finished)return;finished=true;s.active--;if(key){const n=(s.keys.get(key)??1)-1;if(n===0)s.keys.delete(key);else s.keys.set(key,n);}};
 }
 return {enter};
}
