import type {IncomingMessage,Server,ServerResponse} from 'node:http';
import {performance} from 'node:perf_hooks';
import {wasAdmissionLimited} from './request-admission.js';

type Counts={success2xx:number;client4xx:number;server5xx:number;other:number;aborted:number};
const limits=[10,25,50,100,250,500,1000,2500,5000] as const;
const fresh=()=>({admissionLimited:0,counts:{success2xx:0,client4xx:0,server5xx:0,other:0,aborted:0} satisfies Counts,latency:Array<number>(limits.length+1).fill(0)});
const health=new Set(['/api/health/live','/api/health/ready']);
export function startRequestMetrics(server:Server,emit:(line:string)=>void=console.log):()=>void{
 let current=fresh(),active=true;
 const observed=(req:IncomingMessage,res:ServerResponse)=>{
  if(!active||health.has(req.url?.split('?')[0]??''))return;
  const started=performance.now();
  let recorded=false;
  const finish=()=>record(false);
  const close=()=>record(!res.writableFinished);
  const record=(aborted:boolean)=>{
   if(recorded)return;
   recorded=true;
   res.removeListener('finish',finish);res.removeListener('close',close);
   if(!active)return;
   const code=res.statusCode;
   const key:keyof Counts=aborted?'aborted':code>=200&&code<300?'success2xx':code>=400&&code<500?'client4xx':code>=500&&code<600?'server5xx':'other';
   current.counts[key]++;
   if(!aborted&&wasAdmissionLimited(res))current.admissionLimited++;
   const elapsed=performance.now()-started;
   const bucket=limits.findIndex(limit=>elapsed<=limit);
   current.latency[bucket<0?limits.length:bucket]++;
  };
  res.once('finish',finish);res.once('close',close);
 };
 server.prependListener('request',observed);
 const timer=setInterval(()=>{
  const window=current;current=fresh();
  const total=Object.values(window.counts).reduce((sum,n)=>sum+n,0);
  if(total===0)return;
  try{emit(JSON.stringify({event:'scc_api_request_minute',total,...window.counts,admissionLimited:window.admissionLimited,latencyBucketUpperMs:[...limits,null],latencyCounts:window.latency}));}
  catch{/* Metrics must never change service behavior. */}
 },60_000);
 timer.unref();
 return ()=>{
  if(!active)return;
  active=false;
  clearInterval(timer);server.removeListener('request',observed);current=fresh();
 };
}
