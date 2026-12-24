import {useEffect,useState} from 'react';
import {Gauge,Wallet,ChevronRight,RefreshCw,CalendarCheck} from 'lucide-react';
import type {GarageAccess} from './identity';
import {validGpsEstimate,gpsMileageIsApproximate} from './gps-mileage-estimate';

type Work='odometer'|'expense'|'plan'|'tax'|'insurance';
type Total={currency:string;amount:string;count:number};
type Item={code:string;name?:string;state:string;dueDate?:string|null;dueKm?:number|null};
type Doc={type:string;state:string;expiresOn:string|null;effectiveFrom:string|null;superseded:boolean};
type Usage={latestActual:{id?:string;valueKm:number}|null;gpsEstimate?:unknown};
type Maintenance={asOf:string;items:Item[];documents:Doc[]};
type Expenses={count:number;totals:Total[]};
type Read<T>={kind:'loading'|'unavailable'}|{kind:'ready';value:T};
type Data={accountId:string;token:string;vehicleId:string;periodId:string;month:string;usage:Read<Usage>;maintenance:Read<Maintenance>;expenses:Read<Expenses>};
const loading={kind:'loading'} as const, unavailable={kind:'unavailable'} as const;
const monthNow=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit'}).format(new Date());
const km=(x:unknown):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=0;
const whole=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0;
const day=(s:unknown):number|null=>{if(typeof s!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(s))return null;const n=Date.parse(s+'T00:00:00Z');return Number.isFinite(n)&&new Date(n).toISOString().slice(0,10)===s?n/86400000:null;};
const money=(s:string)=>{const [a,b='']=s.split('.');return a.replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+b.padEnd(2,'0');};
const localDate=(n:number)=>new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeZone:'UTC'}).format(new Date(n*86400000));
const taskNames:Record<string,string>={ENGINE_OIL:'เปลี่ยนน้ำมันเครื่อง',OIL_FILTER:'ไส้กรองน้ำมันเครื่อง',AIR_FILTER:'ไส้กรองอากาศ',TIRE_ROTATION:'สลับยาง',BRAKE_SERVICE:'ระบบเบรก',BATTERY_REPLACEMENT:'แบตเตอรี่'};
const docNames:Record<string,string>={ROAD_TAX:'ภาษีรถ',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย',INSPECTION:'ตรวจสภาพรถ'};
type Attention={id:string;label:string;detail:string;work:Work;urgent:boolean};
function attention(m:Maintenance):Attention[]{
 const now=day(m.asOf);if(now===null)return [];
 const tasks:Attention[]=m.items.filter(x=>['DUE','DUE_SOON'].includes(x.state)).map(x=>{
  const date=day(x.dueDate),target=km(x.dueKm)?x.dueKm.toLocaleString('th-TH')+' กม.':null;
  return {id:'task-'+x.code,label:taskNames[x.code]??x.name??x.code,detail:[x.state==='DUE'?'ถึงกำหนด':'ใกล้ถึงกำหนด',date!==null?localDate(date):null,target].filter(Boolean).join(' · '),work:'plan',urgent:x.state==='DUE'};
 });
 for(const [type,label] of Object.entries(docNames)){
  const active=m.documents.filter(d=>d.type===type&&d.superseded===false&&d.state!=='FUTURE'&&(d.effectiveFrom===null||(day(d.effectiveFrom)??Infinity)<=now));
  const known=active.map(d=>({d,n:day(d.expiresOn)})).filter((x):x is {d:Doc;n:number}=>x.n!==null).sort((a,b)=>a.n-b.n);
  const x=known[0];if(!x||!['EXPIRED','EXPIRING'].includes(x.d.state))continue;
  const remaining=x.n-now;
  tasks.push({id:'doc-'+type,label,detail:(remaining<0?'หมดอายุ':remaining===0?'ครบกำหนดวันนี้':'เหลือ '+remaining+' วัน')+' · '+localDate(x.n),work:type==='VOLUNTARY_INSURANCE'?'insurance':'tax',urgent:remaining<=0});
 }
 return tasks.sort((a,b)=>Number(b.urgent)-Number(a.urgent)||a.id.localeCompare(b.id));
}
export function SmartVehicleDashboard({access,vehicleId,periodId,onSelect,showMileage=true}:{access:GarageAccess;vehicleId:string;periodId:string;onSelect:(work:Work)=>void;showMileage?:boolean}){
 const [data,setData]=useState<Data|null>(null),[refresh,setRefresh]=useState(0),[month,setMonth]=useState(monthNow),[expanded,setExpanded]=useState(false);
 useEffect(()=>{
  let active=true,controller:AbortController|null=null,gpsEnabled=false,fullPending=false;
  const blank=(kind:typeof loading|typeof unavailable):Data=>({accountId:access.accountId,token:access.token,vehicleId,periodId,month,usage:kind,maintenance:kind,expenses:kind});
  function load(usageOnly=false){
   controller?.abort();if(!navigator.onLine){setData(blank(unavailable));return;}
   const c=new AbortController();controller=c;if(!usageOnly){fullPending=true;setData(blank(loading));}
   async function read<T>(key:'usage'|'maintenance'|'expenses',details:Record<string,string>,check:(v:any)=>boolean){
    let result:Read<T>=unavailable;
    try{
     const response=await fetch('/api/'+key+'/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details}),signal:c.signal,cache:'no-store'});
     if(response.ok){const v=await response.json();if(v?.status==='ready'&&v.vehicleId===vehicleId&&v.periodId===periodId&&check(v))result={kind:'ready',value:v as T};}
    }catch{/* Show unavailable, not guessed values. */}
    if(active&&controller===c){if(key==="usage")gpsEnabled=result.kind==="ready"&&(result.value as Usage).gpsEstimate!==undefined;setData(d=>d?{...d,[key]:result}:d);}
   }
   const timer=window.setTimeout(()=>c.abort(),15000);
   void Promise.all([
    showMileage?read<Usage>('usage',{action:'list'},v=>v.latestActual===null||km(v.latestActual?.valueKm)):Promise.resolve(),
    usageOnly?Promise.resolve():read<Maintenance>('maintenance',{action:'list'},v=>day(v.asOf)!==null&&Array.isArray(v.items)&&v.items.every((x:any)=>x&&typeof x.code==='string'&&typeof x.state==='string')&&Array.isArray(v.documents)&&v.documents.every((x:any)=>x&&typeof x.type==='string'&&typeof x.state==='string')),
    usageOnly?Promise.resolve():read<Expenses>('expenses',{action:'list',period:month,scope:'vehicle'},v=>v.period===month&&v.scope==='vehicle'&&whole(v.count)&&Array.isArray(v.totals)&&v.totals.every((x:any)=>x&&typeof x.currency==='string'&&/^[A-Z]{3}$/.test(x.currency)&&typeof x.amount==='string'&&/^-?\d+(\.\d{1,2})?$/.test(x.amount)&&whole(x.count))&&new Set(v.totals.map((x:Total)=>x.currency)).size===v.totals.length&&v.totals.reduce((n:number,x:Total)=>n+x.count,0)===v.count)
   ]).finally(()=>{window.clearTimeout(timer);if(controller===c)fullPending=false;});
  }
  const online=()=>{const next=monthNow();if(next!==month)setMonth(next);else load();};
  const offline=()=>{controller?.abort();controller=null;setData(blank(unavailable));};
  const foreground=()=>{if(document.visibilityState==='visible'){const next=monthNow();if(next!==month)setMonth(next);else if(gpsEnabled&&!fullPending)load(true);}};
  const gpsRefresh=(e:Event)=>{const x=(e as CustomEvent).detail;if(gpsEnabled&&!fullPending&&document.visibilityState==='visible'&&x?.vehicleId===vehicleId&&x?.periodId===periodId)load(true);};
  load();window.addEventListener('online',online);window.addEventListener('offline',offline);document.addEventListener('visibilitychange',foreground);window.addEventListener('scc-mileage-available',gpsRefresh);
  return()=>{active=false;controller?.abort();window.removeEventListener('online',online);window.removeEventListener('offline',offline);document.removeEventListener('visibilitychange',foreground);window.removeEventListener('scc-mileage-available',gpsRefresh);};
 },[access.accountId,access.token,vehicleId,periodId,month,refresh,showMileage]);
 // Scope fence also applies during the render before the new effect runs.
 const d=data&&data.accountId===access.accountId&&data.token===access.token&&data.vehicleId===vehicleId&&data.periodId===periodId&&data.month===month?data:null;
 const u=d?.usage??loading,e=d?.expenses??loading,m=d?.maintenance??loading;
 const todo=m.kind==='ready'?attention(m.value):[];const estimate=u.kind==='ready'?validGpsEstimate(u.value.gpsEstimate,u.value.latestActual):null;
 if(estimate&&m.kind==='ready')for(const x of m.value.items){
  if(!km(x.dueKm)||x.state==='DUE'||estimate.estimatedKm<x.dueKm-500||estimate.estimatedKm<=estimate.baselineKm)continue;
  const prior=todo.find(a=>a.id==='task-'+x.code);
  if(prior){prior.detail+=' · '+(estimate.estimatedKm>=x.dueKm?'ประมาณถึงกำหนด':'ประมาณใกล้กำหนด')+'จาก GPS';continue;}
  todo.push({id:'estimated-'+x.code,label:x.name??taskNames[x.code]??x.code,detail:(estimate.estimatedKm>=x.dueKm?'ประมาณถึงกำหนด':'ประมาณใกล้กำหนด')+'จาก GPS · ตรวจเลขไมล์จริง',work:'plan',urgent:false});
 }
 const incomplete=m.kind==='ready'&&(
  !m.value.items.length||m.value.items.some(x=>x.state==='UNKNOWN')||
  Object.keys(docNames).filter(t=>t!=='INSPECTION').some(t=>!m.value.documents.some(x=>x.type===t&&x.superseded===false&&x.state!=='UNKNOWN'&&x.state!=='FUTURE'&&day(x.expiresOn)!==null))
 );
 const state=(r:Read<unknown>)=>r.kind==='loading'?'กำลังตรวจสอบ…':'อ่านข้อมูลไม่ได้';
 const currentMonthLabel=new Intl.DateTimeFormat('th-TH',{month:'long',year:'numeric',timeZone:'Asia/Bangkok'}).format(new Date(month+'-15T00:00:00Z'));
 const metric='min-w-0 rounded-xl bg-accent/60 p-3 text-left focus-visible:outline-2 focus-visible:outline-offset-2';
 return <section aria-label="สรุปสถานะรถ" className="rounded-2xl border border-border bg-surface p-3 space-y-3">
  <header className="flex items-center justify-between gap-2"><h2 className="text-base font-semibold">ภาพรวมรถของคุณ</h2><button type="button" aria-label="อัปเดตสรุปสถานะรถ" className="grid size-11 shrink-0 place-items-center rounded-xl text-action-ink focus-visible:outline-2" onClick={()=>{setMonth(monthNow());setRefresh(n=>n+1);}}><RefreshCw size={18} aria-hidden="true"/></button></header>
  <div className={'grid gap-2 '+(showMileage?'grid-cols-2':'grid-cols-1')}>
   {showMileage&&<button type="button" aria-label={estimate&&gpsMileageIsApproximate(estimate)?"ดูเลขไมล์ล่าสุด":"ดูเลขไมล์จริงล่าสุด"} title={estimate&&gpsMileageIsApproximate(estimate)?"เลขไมล์ล่าสุดประมาณจาก GPS"+(estimate.missingRounds?" · ข้อมูลบางรอบไม่ครบ":""):undefined} className={metric} onClick={()=>onSelect('odometer')}><span className="flex items-center gap-1 text-xs text-muted-foreground"><Gauge size={15} aria-hidden="true"/>เลขไมล์ล่าสุด</span><strong className="block break-words text-base mt-1">{estimate?(gpsMileageIsApproximate(estimate)?'≈ ':'')+estimate.estimatedKm.toLocaleString('th-TH')+' กม.':u.kind==='ready'?(u.value.latestActual?u.value.latestActual.valueKm.toLocaleString('th-TH')+' กม.':'ยังไม่ระบุ'):state(u)}</strong></button>}
   <button type="button" aria-label="ดูค่าใช้จ่ายเดือนนี้" className={metric} onClick={()=>onSelect('expense')}><span className="flex items-center gap-1 text-xs text-muted-foreground"><Wallet size={15} aria-hidden="true"/>ค่าใช้จ่ายเดือนนี้</span>{e.kind==='ready'?e.value.count===0?<strong className="block text-base mt-1">ยังไม่มีค่าใช้จ่าย</strong>:e.value.totals.map(t=><strong key={t.currency} className="block break-words text-base mt-1">{money(t.amount)} {t.currency==='THB'?'บาท':t.currency}</strong>):<strong className="block text-sm mt-1">{state(e)}</strong>}<span className="block text-xs text-muted-foreground mt-1">{currentMonthLabel}</span></button>
  </div>
  <div className="space-y-1"><h3 className="flex items-center gap-2 text-sm font-semibold"><CalendarCheck size={17} aria-hidden="true"/>สิ่งที่ควรดูแล</h3>
   {m.kind!=='ready'?<p className="text-sm text-muted-foreground">{state(m)}</p>:<>
    {todo.length===0&&<p className="text-sm text-muted-foreground">{incomplete?'ยังไม่มีรายการถึงกำหนดที่ยืนยันได้':'ไม่พบรายการถึงกำหนดจากข้อมูลที่มี'}</p>}
    {(expanded?todo:todo.slice(0,3)).map(x=><button type="button" key={x.id} className="flex min-h-12 w-full items-center gap-2 rounded-lg px-2 py-2 text-left focus-visible:outline-2" onClick={()=>onSelect(x.work)}><span className={'size-2 shrink-0 rounded-full '+(x.urgent?'bg-red-700':'bg-amber-600')} aria-hidden="true"/><span className="min-w-0 flex-1"><span className="block text-sm font-medium break-words">{x.label}</span><span className={'block text-xs break-words '+(x.urgent?'text-red-700':'text-amber-700')}>{x.detail}</span></span><ChevronRight size={17} aria-hidden="true"/></button>)}
    {todo.length>3&&<button type="button" className="min-h-11 text-sm font-medium text-action-ink" aria-expanded={expanded} onClick={()=>setExpanded(v=>!v)}>{expanded?'แสดงน้อยลง':'ดูอีก '+(todo.length-3)+' รายการ'}</button>}
    {incomplete&&<p className="text-xs text-muted-foreground">ข้อมูลกำหนดดูแลยังไม่ครบ ระบบไม่คาดเดาแทน</p>}
   </>}
  </div>
 </section>;
}
