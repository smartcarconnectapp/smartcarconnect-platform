import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
export type FrontContext={kind:'personal'}|{kind:'fleet'|'partner';id:string;name:string;role?:string}|{kind:'invitations'};
type Business=Extract<FrontContext,{kind:'fleet'|'partner'}>;
type Discovery={account:string;contexts:Business[];pending:number;complete:boolean;personalEmpty:boolean};
const personal:FrontContext={kind:'personal'};
const storageKey='scc-front-context-v1';
function readChoice(account:string):string|null{try{const p=JSON.parse(sessionStorage.getItem(storageKey)??'null');return p?.account===account&&typeof p.key==='string'?p.key:null;}catch{return null;}}
function writeChoice(account:string,key:string){try{sessionStorage.setItem(storageKey,JSON.stringify({account,key}));}catch{/* no persistence if storage unavailable */}}
const fleetRoles:Record<string,string>={OWNER:'เจ้าของบริษัท',FLEET_MANAGER:'ผู้จัดการรถ',FINANCE:'ฝ่ายบัญชี',DRIVER:'พนักงานขับรถ'};
export const contextKey=(c:FrontContext)=>c.kind==='fleet'||c.kind==='partner'?c.kind+':'+c.id:c.kind;
export function useFrontOffice(access:GarageAccess|null,enabled:boolean,canLeave:()=>boolean){
 const [data,setData]=useState<Discovery|null>(null),[choice,setChoice]=useState<{account:string;key:string}|null>(null),[retry,setRetry]=useState(0);
 const priorAccount=useRef<string|null>(null), guard=useRef(canLeave);guard.current=canLeave;
 useEffect(()=>{if(priorAccount.current!==(access?.accountId??null)){if(!access||priorAccount.current!==null){try{sessionStorage.removeItem(storageKey);}catch{}}const key=access?readChoice(access.accountId):null;setChoice(access&&key?{account:access.accountId,key}:null);setData(null);priorAccount.current=access?.accountId??null;}},[access?.accountId]);
 const current=data&&data.account===access?.accountId?data:null;
 const choices=current?.contexts??[];
 const selected=choice?.account===access?.accountId?choice?.key:null;
 const automatic=current?.complete&&current.personalEmpty&&current.pending===0&&choices.length===1?choices[0]:personal;
 const context:FrontContext=selected==='personal'?personal:selected==='invitations'?(current?.pending?{kind:'invitations'}:automatic):selected?(choices.find(c=>contextKey(c)===selected)??personal):automatic;
 useEffect(()=>{
  if(!access||!enabled){setData(null);return;}
  const ctrl=new AbortController();let active=true;
  const timer=setTimeout(()=>ctrl.abort(),12000);
  const query=async(path:string,body?:object)=>{
   try{const r=await fetch(path,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+access.token,...(body?{'Content-Type':'application/json'}:{})},body:body?JSON.stringify(body):undefined,cache:'no-store',signal:ctrl.signal});if(!r.ok)return null;const j=await r.json();return j.status==='ready'?j:null;}catch{return null;}
  };
  void (async()=>{
   const [fleet,partner]=await Promise.all([query('/api/fleet/workspace',{action:'workspaces'}),query('/api/partners/workspace',{action:'workspaces'})]);
   const contexts:Business[]=[];
   const valid=(w:unknown):w is {id:string;name:string;role?:string;state?:string}=>!!w&&typeof w==='object'&&typeof (w as {id?:unknown}).id==='string'&&typeof (w as {name?:unknown}).name==='string';
   const fw=Array.isArray(fleet?.workspaces)?fleet.workspaces.filter(valid):[];
   const pw=Array.isArray(partner?.workspaces)?partner.workspaces.filter(valid):[];
   for(const w of fw)if(w.state==='ACTIVE'&&w.role&&Object.hasOwn(fleetRoles,w.role))contexts.push({kind:'fleet',id:w.id,name:w.name,role:w.role});
   for(const w of pw)contexts.push({kind:'partner',id:w.id,name:w.name});
   const pending=fw.filter((w:{state?:string})=>w.state==='PENDING').length;
   let personalEmpty=false;
   if(contexts.length===1&&pending===0&&Array.isArray(fleet?.workspaces)&&Array.isArray(partner?.workspaces)){
    const [garage,family]=await Promise.all([query('/api/garage'),query('/api/family',{action:'list'})]);
    personalEmpty=Array.isArray(garage?.vehicles)&&!garage.vehicles.some((v:{status?:string})=>v.status==='ACTIVE')&&Array.isArray(family?.shared)&&family.shared.length===0&&Array.isArray(family?.incoming)&&family.incoming.length===0;
   }
   if(active){const complete=Array.isArray(fleet?.workspaces)&&Array.isArray(partner?.workspaces);if(complete&&personalEmpty&&contexts.length===1&&pending===0&&!guard.current())setChoice(x=>x?.account===access.accountId?x:{account:access.accountId,key:'personal'});setData({account:access.accountId,contexts,pending,complete,personalEmpty});}
  })().finally(()=>clearTimeout(timer));
  return()=>{active=false;clearTimeout(timer);ctrl.abort();};
 },[access?.accountId,access?.token,enabled,retry]);
 return {context,current,choose:(c:FrontContext)=>{if(access){const key=contextKey(c);setChoice({account:access.accountId,key});writeChoice(access.accountId,key);}},refresh:()=>setRetry(n=>n+1)};
}
export function FrontContextBar({current,context,onChoose,onRefresh}:{current:Discovery|null;context:FrontContext;onChoose:(c:FrontContext)=>void;onRefresh:()=>void}){
 if(!current)return null;
 if(!current.contexts.length&&!current.pending)return current.complete?null:<div className="rounded-xl border border-border bg-surface p-3 text-xs text-muted-foreground">ยังตรวจสอบพื้นที่บริษัทหรือสถานบริการไม่ครบ <button type="button" className="underline text-action-ink" onClick={onRefresh}>ตรวจสอบอีกครั้ง</button></div>;
 return <section aria-label="พื้นที่ทำงานหน้าบ้าน" className="space-y-2 rounded-2xl border border-border bg-surface p-3">
 <label className="block text-xs font-semibold text-muted-foreground">พื้นที่ใช้งาน<select aria-label="พื้นที่ใช้งาน" className="mt-1 w-full rounded-xl border border-border bg-surface px-3 py-2 text-sm text-foreground" value={contextKey(context)} onChange={e=>{const key=e.target.value;const c=key==='personal'?personal:key==='invitations'?{kind:'invitations' as const}:current.contexts.find(x=>contextKey(x)===key);if(c)onChoose(c);}}>
 <option value="personal">รถของฉัน / ครอบครัว</option>{current.contexts.map(c=><option key={contextKey(c)} value={contextKey(c)}>{c.name} · {c.kind==='fleet'?fleetRoles[c.role??'']:'สถานบริการ'}</option>)}{(current.pending>0||context.kind==='invitations')&&<option value="invitations">คำเชิญบริษัท ({current.pending})</option>}</select></label>
 <button type="button" onClick={onRefresh} className="text-xs text-action-ink underline">{current.complete?'อัปเดตสิทธิ์พื้นที่ใช้งาน':'ตรวจสอบพื้นที่เพิ่มเติมอีกครั้ง'}</button>
 </section>;
}
