import {useEffect,useState} from 'react';
import {Gauge,Droplets,CalendarDays,ShieldCheck} from 'lucide-react';
import type {GarageAccess} from './identity';
import {validGpsEstimate,gpsMileageIsApproximate} from './gps-mileage-estimate';

type Usage={status:'ready';vehicleId:string;periodId:string;latestActual:{id?:string;valueKm:number}|null;gpsEstimate?:unknown};
type Oil={code:string;state:string;actualKm:number|null;dueKm:number|null;dueDate:string|null};
type Document={type:string;expiresOn:string|null;effectiveFrom:string|null;superseded:boolean;state:string};
type Maintenance={status:'ready';vehicleId:string;periodId:string;asOf:string;items:Oil[];documents:Document[]};
type Result<T>={kind:'loading'|'unavailable'}|{kind:'ready';value:T};
type Metric={value:string;detail:string;tone:string};
const muted='text-muted-foreground',good='text-action-ink',warn='text-amber-700',bad='text-red-700';
const unknown:Metric={value:'ยังไม่ระบุ',detail:'ยังไม่มีข้อมูลที่ยืนยันได้',tone:muted};
const unavailable:Metric={value:'อ่านไม่ได้',detail:'ยังไม่สามารถตรวจสอบข้อมูลล่าสุด',tone:muted};
const loading:Metric={value:'…',detail:'กำลังตรวจสอบ',tone:muted};
const number=(n:number)=>n.toLocaleString('th-TH');
const validKm=(n:unknown):n is number=>typeof n==='number'&&Number.isFinite(n)&&n>=0;
function day(s:string|null|undefined):number|null{
 if(typeof s!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(s))return null;
 const t=Date.parse(s+'T00:00:00Z');return Number.isFinite(t)&&new Date(t).toISOString().slice(0,10)===s?t/86400000:null;
}
function mileage(r:Result<Usage>):Metric{
 if(r.kind!=='ready')return r.kind==='loading'?loading:unavailable;
 const km=r.value.latestActual?.valueKm;
 const estimate=validGpsEstimate(r.value.gpsEstimate,r.value.latestActual);return validKm(km)?{value:estimate?(gpsMileageIsApproximate(estimate)?'≈ ':'')+number(estimate.estimatedKm)+' กม.':number(km)+' กม.',detail:estimate&&gpsMileageIsApproximate(estimate)?'เลขไมล์ล่าสุดประมาณจาก GPS'+(estimate.missingRounds?' (ข้อมูลบางรอบไม่ครบ)':''):'เลขไมล์ล่าสุดที่บันทึก',tone:muted}:unknown;
}
function oil(r:Result<Maintenance>,usage:Result<Usage>):Metric{
 if(r.kind!=='ready')return r.kind==='loading'?loading:unavailable;
 const x=r.value.items.find(x=>x.code==='ENGINE_OIL');
 if(!x)return unknown;
 const actual=x.actualKm,target=x.dueKm;
 const detail=validKm(target)?'เป้าหมาย '+number(target)+' กม.':'ยังไม่มีเลขไมล์เป้าหมาย';
 if(x.state==='DUE')return {value:'ถึงกำหนด',detail,tone:bad};
 if(!['NOT_DUE','DUE_SOON'].includes(x.state)||!validKm(actual)||!validKm(target))return unknown;
 const remaining=target-actual;
 if(remaining<=0)return {value:'ถึงกำหนด',detail,tone:bad};
 if(usage.kind==='ready'){
  const latest=usage.value.latestActual;
  const gps=validGpsEstimate(usage.value.gpsEstimate,latest);
  // Match the current GPS mileage shown beside this summary without altering the confirmed due target.
  if(gps&&gpsMileageIsApproximate(gps)&&validKm(latest?.valueKm)&&gps.estimatedKm>Math.max(actual,latest.valueKm)){
   const approximateRemaining=target-gps.estimatedKm;
   const approximateDetail=detail+' · ประมาณจาก GPS · ตรวจเลขไมล์จริง';
   return approximateRemaining<=0?{value:'ประมาณถึงกำหนด',detail:approximateDetail,tone:warn}:
    {value:'≈ อีก '+number(approximateRemaining)+' กม.',detail:approximateDetail,tone:x.state==='DUE_SOON'||approximateRemaining<=500?warn:good};
  }
 }
 return {value:'อีก '+number(remaining)+' กม.',detail,tone:x.state==='DUE_SOON'?warn:good};
}
function expiry(r:Result<Maintenance>,type:string):Metric{
 if(r.kind!=='ready')return r.kind==='loading'?loading:unavailable;
 const today=day(r.value.asOf);if(today===null)return unavailable;
 const rows=r.value.documents.filter(x=>x.type===type&&!x.superseded);
 const applicable=rows.filter(x=>x.state!=='FUTURE'&&(x.effectiveFrom===null||(day(x.effectiveFrom)??Infinity)<=today));
 const known=applicable.map(x=>({date:x.expiresOn,n:day(x.expiresOn)})).filter((x):x is {date:string;n:number}=>x.date!==null&&x.n!==null).sort((a,b)=>a.n-b.n);
 if(!known.length)return rows.length&&!applicable.length?{value:'ยังไม่เริ่ม',detail:'ยังไม่มีรายการที่เริ่มมีผล',tone:muted}:unknown;
 const first=known[0],days=first.n-today,detail='หมดอายุ '+new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeZone:'UTC'}).format(new Date(first.n*86400000))+(known.length>1?' (เร็วที่สุดที่ทราบ)':'');
 if(days<0)return {value:'หมดอายุ',detail,tone:bad};
 if(days===0)return {value:'วันนี้',detail,tone:bad};
 return {value:number(days)+' วัน',detail,tone:days<=30?warn:muted};
}
export function VehicleSummary({access,vehicleId,periodId,fleetUseId}:{access:GarageAccess;vehicleId:string;periodId:string;fleetUseId?:string}){
 const [usage,setUsage]=useState<Result<Usage>>({kind:'loading'}),[maintenance,setMaintenance]=useState<Result<Maintenance>>({kind:'loading'});
 useEffect(()=>{
  let current=true,ctrl:AbortController|null=null,gpsEnabled=false;
  const reset=()=>{ctrl?.abort();setUsage({kind:'unavailable'});setMaintenance({kind:'unavailable'});};
  async function load(usageOnly=false){
   ctrl?.abort();if(!navigator.onLine){reset();return;}
   const c=new AbortController();ctrl=c;if(!usageOnly){setUsage({kind:'loading'});setMaintenance({kind:'loading'});}
   async function read<T extends Usage|Maintenance>(path:string,check:(v:T)=>boolean):Promise<Result<T>>{
    try{const res=await fetch(path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list',...(fleetUseId?{fleetUseId}:{})}}),signal:c.signal,cache:'no-store'});if(!res.ok)return {kind:'unavailable'};
     const v=await res.json() as T;return v.status==='ready'&&v.vehicleId===vehicleId&&v.periodId===periodId&&check(v)?{kind:'ready',value:v}:{kind:'unavailable'};
    }catch{return {kind:'unavailable'};}
   }
   const timer=window.setTimeout(()=>c.abort(),15000);
   try{
    const [u,m]=await Promise.all([read<Usage>('/api/usage/list',v=>v.latestActual===null||validKm(v.latestActual?.valueKm)),usageOnly?Promise.resolve(null):read<Maintenance>('/api/maintenance/list',v=>Array.isArray(v.items)&&Array.isArray(v.documents)&&day(v.asOf)!==null)]);
    if(current&&ctrl===c){setUsage(u);gpsEnabled=u.kind==="ready"&&u.value.gpsEstimate!==undefined;if(m)setMaintenance(m);}
   }finally{window.clearTimeout(timer);}
  }
  const online=()=>void load(),offline=()=>{ctrl?.abort();ctrl=null;reset();};
  const gpsRefresh=(e:Event)=>{const x=(e as CustomEvent).detail;if(gpsEnabled&&document.visibilityState==='visible'&&x?.vehicleId===vehicleId&&x?.periodId===periodId)void load(true);};
  const foreground=()=>{if(gpsEnabled&&document.visibilityState==='visible')void load(true);};
  void load();document.addEventListener('visibilitychange',foreground);window.addEventListener('online',online);window.addEventListener('offline',offline);window.addEventListener('scc-mileage-available',gpsRefresh);
  return()=>{current=false;ctrl?.abort();window.removeEventListener('online',online);window.removeEventListener('offline',offline);window.removeEventListener('scc-mileage-available',gpsRefresh);document.removeEventListener('visibilitychange',foreground);};
 },[access.token,vehicleId,periodId,fleetUseId]);
 const metrics=[{label:'เลขไมล์',Icon:Gauge,...mileage(usage)},{label:'น้ำมันเครื่อง',Icon:Droplets,...oil(maintenance,usage)},{label:'ภาษีรถ',Icon:CalendarDays,...expiry(maintenance,'ROAD_TAX')},{label:'ประกันภัย',Icon:ShieldCheck,...expiry(maintenance,'VOLUNTARY_INSURANCE')}];
 return <span className="mt-1 flex flex-wrap items-center justify-between gap-x-2 gap-y-1 text-[11px] leading-5 sm:text-xs">{metrics.map(({label,Icon,value,detail,tone})=><span key={label} data-testid={'vehicle-summary-'+label} title={label+': '+detail} className={'inline-flex shrink-0 items-center gap-0.5 whitespace-nowrap '+tone}><Icon aria-hidden="true" size={12}/><span className="sr-only">{label}: </span><span>{value}</span></span>)}</span>;
}
