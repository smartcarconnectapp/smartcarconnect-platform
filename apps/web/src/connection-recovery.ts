// Only a read-only availability probe. Never retry a user's operation here.
export type ConnectionState='checking'|'ready'|'retrying'|'unavailable'|'offline';
const delays=[2000,4000,8000];
export function retryDelay(value:string|null){
 if(!value)return 0;
 if(/^\d+$/.test(value))return Number(value)*1000;
 const date=Date.parse(value);
 return Number.isFinite(date)?Math.max(0,date-Date.now()):0;
}
export function observeConnection(report:(state:ConnectionState,revision:string)=>void){
 let dead=false,epoch=0,retries=0,pending:AbortController|undefined;
 let timer:number|undefined,lastProbe=0,notBefore=0;
 function stop(){
  epoch++;
  window.clearTimeout(timer);timer=undefined;
  pending?.abort();pending=undefined;
 }
 function offline(){
  stop();report('offline','');
 }
 function later(wait:number){
  report('retrying','');
  timer=window.setTimeout(()=>{timer=undefined;void probe();},wait);
 }
 async function probe(){
  if(dead||pending||timer!==undefined||document.hidden)return;
  if(!navigator.onLine){offline();return;}
  if(notBefore>Date.now()){if(notBefore-Date.now()<=2147483647)later(notBefore-Date.now());else report('unavailable','');return;}
  const seq=++epoch,ctrl=new AbortController();
  pending=ctrl;lastProbe=Date.now();
  if(!retries)report('checking','');
  const timeout=window.setTimeout(()=>ctrl.abort(),15000);
  let retry=false,delay=0;
  try{
   const r=await fetch('/api/health/ready',{method:'GET',cache:'no-store',signal:ctrl.signal,redirect:'error'});
   if(dead||epoch!==seq)return;
   if(r.ok){
    const data=await r.json();
    if(dead||epoch!==seq||document.hidden)return;
    if(!navigator.onLine){offline();return;}
    if(!ctrl.signal.aborted&&data?.status==='ready'){
     retries=0;notBefore=0;
     report('ready',typeof data.revision==='string'?data.revision.slice(0,12):'');
     return;
    }
    retry=true;
   }else{
    retry=[408,425,429,500,502,503,504].includes(r.status);
    if(retry)delay=retryDelay(r.headers.get('Retry-After'));
   }
  }catch{retry=true;}
  finally{window.clearTimeout(timeout);if(seq===epoch)pending=undefined;}
  if(dead||epoch!==seq||document.hidden)return;
  if(!navigator.onLine){offline();return;}
  if(delay>0)notBefore=Date.now()+delay;
  if(retry&&retries<delays.length&&delay<=60000){
   const wait=Math.max(delay,delays[retries++])+Math.floor(Math.random()*300);
   notBefore=Date.now()+wait;later(wait);
  }else{
   report('unavailable','');
   if(retry){
    // A long outage must recover too. Back off while visible; no retry for an authorization denial.
    const wait=Math.max(delay,60000+Math.floor(Math.random()*5000));
    if(wait<=2147483647)timer=window.setTimeout(()=>{timer=undefined;void probe();},wait);
   }
  }
 }
 function resume(){
  if(dead||document.hidden||pending||timer!==undefined)return;
  retries=0;void probe();
 }
 function visibility(){
  if(document.hidden){stop();return;}
  resume();
 }
 function pageshow(e:PageTransitionEvent){
  if(e.persisted&&Date.now()-lastProbe>1000)resume();
 }
 window.addEventListener('online',resume);
 window.addEventListener('offline',offline);
 document.addEventListener('visibilitychange',visibility);
 window.addEventListener('pageshow',pageshow);
 void probe();
 return ()=>{dead=true;stop();window.removeEventListener('online',resume);window.removeEventListener('offline',offline);
  document.removeEventListener('visibilitychange',visibility);window.removeEventListener('pageshow',pageshow);};
}
