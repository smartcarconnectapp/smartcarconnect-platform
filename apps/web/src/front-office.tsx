import {companyAccessEnabled} from './company-access';
import {companyDriverGrantChanged} from './driver-invitation-links';
import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
export type FrontContext={kind:'personal'}|{kind:'fleet'|'partner';id:string;name:string;role?:string}|{kind:'invitations'};
type Business=Extract<FrontContext,{kind:'fleet'|'partner'}>;
type Discovery={account:string;contexts:Business[];pending:number;driving:number;complete:boolean};
const personal:FrontContext={kind:'personal'};
const storageKey='scc-front-context-v1';
function readChoice(account:string):string|null{try{const p=JSON.parse(sessionStorage.getItem(storageKey)??'null');return p?.account===account&&typeof p.key==='string'?p.key:null;}catch{return null;}}
function writeChoice(account:string,key:string){try{sessionStorage.setItem(storageKey,JSON.stringify({account,key}));}catch{/* no persistence if storage unavailable */}}
const fleetRoles:Record<string,string>={OWNER:'เจ้าของบริษัท',FLEET_MANAGER:'ผู้จัดการรถ',FINANCE:'ฝ่ายบัญชี',DRIVER:'พนักงานขับรถ'};
export const contextKey=(c:FrontContext)=>c.kind==='fleet'||c.kind==='partner'?c.kind+':'+c.id:c.kind;
export function useFrontOffice(access:GarageAccess|null,enabled:boolean){
 const [data,setData]=useState<Discovery|null>(null),[choice,setChoice]=useState<{account:string;key:string}|null>(null),[retry,setRetry]=useState(0);
 const priorAccount=useRef<string|null>(null);
 useEffect(()=>{if(priorAccount.current!==(access?.accountId??null)){if(!access||priorAccount.current!==null){try{sessionStorage.removeItem(storageKey);}catch{}}const key=access?readChoice(access.accountId):null;setChoice(access&&key?{account:access.accountId,key}:null);setData(null);priorAccount.current=access?.accountId??null;}},[access?.accountId]);
 useEffect(()=>{const refresh=()=>setRetry(n=>n+1);window.addEventListener(companyDriverGrantChanged,refresh);return()=>window.removeEventListener(companyDriverGrantChanged,refresh);},[]);
 const current=data&&data.account===access?.accountId?data:null;
 const choices=current?.contexts??[];
 const selected=choice?.account===access?.accountId?choice?.key:null;
 const automatic=personal;
 const context:FrontContext=selected==='personal'?personal:selected==='invitations'?((current?.pending||current?.driving||companyAccessEnabled)?{kind:'invitations'}:automatic):selected?(choices.find(c=>contextKey(c)===selected)??personal):automatic;
 useEffect(()=>{
  if(!access||!enabled){setData(null);return;}
  const ctrl=new AbortController();let active=true;
  const timer=setTimeout(()=>ctrl.abort(),12000);
  const query=async(path:string,body?:object)=>{
   try{const r=await fetch(path,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+access.token,...(body?{'Content-Type':'application/json'}:{})},body:body?JSON.stringify(body):undefined,cache:'no-store',signal:ctrl.signal});if(!r.ok)return null;const j=await r.json();return j.status==='ready'?j:null;}catch{return null;}
  };
  void (async()=>{
   const [fleet,partner,driver]=await Promise.all([query('/api/fleet/workspace',{action:'workspaces'}),query('/api/partners/workspace',{action:'workspaces'}),companyAccessEnabled?query('/api/fleet/workspace',{action:'company-driver-mine'}):null]);
   const contexts:Business[]=[];
   const valid=(w:unknown):w is {id:string;name:string;role?:string;state?:string}=>!!w&&typeof w==='object'&&typeof (w as {id?:unknown}).id==='string'&&typeof (w as {name?:unknown}).name==='string';
   const fw=Array.isArray(fleet?.workspaces)?fleet.workspaces.filter(valid):[];
   const pw=Array.isArray(partner?.workspaces)?partner.workspaces.filter(valid):[];
   for(const w of fw)if(w.state==='ACTIVE'&&w.role&&Object.hasOwn(fleetRoles,w.role))contexts.push({kind:'fleet',id:w.id,name:w.name,role:w.role});
   for(const w of pw)contexts.push({kind:'partner',id:w.id,name:w.name});
   const driving=Array.isArray(driver?.items)?driver.items.length:0;
   const pending=fw.filter((w:{state?:string})=>w.state==='PENDING').length+(Array.isArray(driver?.items)?driver.items.filter((x:{state?:string})=>x.state==='PENDING').length:0);
   if(active)setData({account:access.accountId,contexts,pending,driving,complete:Array.isArray(fleet?.workspaces)&&Array.isArray(partner?.workspaces)});
  })().finally(()=>clearTimeout(timer));
  return()=>{active=false;clearTimeout(timer);ctrl.abort();};
 },[access?.accountId,access?.token,enabled,retry]);
 return {context,current,choose:(c:FrontContext)=>{if(access){const key=contextKey(c);setChoice({account:access.accountId,key});writeChoice(access.accountId,key);}},refresh:()=>setRetry(n=>n+1)};
}
export function FrontContextBar({current,context,onChoose,onRefresh}:{current:Discovery|null;context:FrontContext;onChoose:(c:FrontContext)=>void;onRefresh:()=>void}){
 if(!current)return null;
 if(!current.contexts.length&&!current.pending&&!current.driving&&!companyAccessEnabled)return current.complete?null:<div className="rounded-xl border border-border bg-surface p-3 text-xs text-muted-foreground">ยังตรวจสอบพื้นที่บริษัทหรือสถานบริการไม่ครบ <button type="button" className="underline text-action-ink" onClick={onRefresh}>ตรวจสอบอีกครั้ง</button></div>;
 const fleets=current.contexts.filter(c=>c.kind==='fleet');
 const partners=current.contexts.filter(c=>c.kind==='partner');
 const tabs=[{label:'รถส่วนตัว',context:personal},...(fleets.length?[{label:fleets.every(x=>x.role==='DRIVER')?'รถที่ได้รับมอบหมาย':'รถบริษัท',context:fleets[0]}]:[]),...(partners.length?[{label:'รถลูกค้า',context:partners[0]}]:[])];
 const choices=context.kind==='fleet'?fleets:context.kind==='partner'?partners:[];
 return <section aria-label="พื้นที่ทำงานหน้าบ้าน" className="scc-home-only space-y-2 rounded-2xl border border-border bg-surface p-3">
 {tabs.length>1&&<nav aria-label="มุมมองรถ" className="flex flex-wrap gap-2">{tabs.map(tab=><button key={tab.context.kind}
   type="button" aria-current={tab.context.kind===context.kind?'page':undefined}
   className="min-h-11 flex-1 rounded-xl border border-border px-3 py-2 text-sm font-medium aria-[current=page]:bg-accent aria-[current=page]:text-action-ink"
   onClick={()=>{if(context.kind!==tab.context.kind)onChoose(tab.context);}}>{tab.label}</button>)}</nav>}
 {choices.length>1&&<label className="block text-xs font-semibold text-muted-foreground">{context.kind==='fleet'?'เลือกบริษัท':'เลือกสถานบริการ'}
 <select className="mt-1 w-full rounded-xl border border-border bg-surface px-3 py-2 text-sm text-foreground" value={contextKey(context)} onChange={e=>{const c=choices.find(x=>contextKey(x)===e.target.value);if(c)onChoose(c);}}>
 {choices.map(c=><option key={contextKey(c)} value={contextKey(c)}>{c.name}</option>)}</select></label>}
 {(current.pending>0||current.driving>0||companyAccessEnabled)&&<button type="button" aria-current={context.kind==='invitations'?'page':undefined} className="min-h-11 px-2 text-xs text-action-ink underline" onClick={()=>onChoose(context.kind==='invitations'?personal:{kind:'invitations'})}>{context.kind==='invitations'?'กลับรถส่วนตัว':current.pending?'คำเชิญบริษัท ('+current.pending+')':'คำเชิญและสิทธิ์ขับรถ'}</button>}
 {!current.complete&&<button type="button" onClick={onRefresh} className="min-h-11 px-2 text-xs text-action-ink underline">ตรวจสอบพื้นที่เพิ่มเติมอีกครั้ง</button>}
 </section>;
}
