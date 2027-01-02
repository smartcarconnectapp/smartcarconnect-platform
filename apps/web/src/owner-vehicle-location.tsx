import {locationRequest} from './history-access';
import {useEffect,useRef,useState,type ReactNode} from 'react';
import {MapPin, LocateFixed} from 'lucide-react';
import {VehicleLocationPanel} from './vehicle-location-panel';
import {OwnerRouteWatch} from './owner-route-watch';
import {StationaryPreference} from './stationary-alerts';
import {MissionStops} from './mission-stops';
import {SpeedPreference} from './speed-alerts';
import {OwnerSavedPosition} from './owner-position-history';
import {personalPhoneLink} from './personal-phone-link';
import {ConnectPersonalPhone} from './personal-device-enrollment';
import {readOwnerLocation,type VehicleLocationScope} from './vehicle-location-model';
import {releasePhoneOrigin} from './device-enrollment-link';
type CompactOwnerLocation={vehicleName:string;open:boolean;onToggle:()=>void;header?:(control:ReactNode)=>ReactNode};
const compactLabels={
 pending:'กำลังตรวจสอบ',off:'ไม่ได้แชร์',waiting:'รอพิกัดแรก',
 fresh:'กำลังแชร์',stale:'ยังไม่ได้รับพิกัดใหม่',unavailable:'ตรวจสอบสถานะไม่ได้',
} as const;
const compactTime=new Intl.DateTimeFormat('th-TH',{hour:'2-digit',minute:'2-digit',timeZone:'Asia/Bangkok'});
type Snapshot={scopeKey:string; token:string; at:number; raw:unknown};
const inactiveLabel={
 closed:'ปิดการแชร์ตำแหน่ง',
 pending:'กำลังตรวจสอบสถานะตำแหน่ง',
 unavailable:'ยังตรวจสอบสถานะการแชร์ไม่ได้',
} as const;

/** Passive owner UI only: does not request GPS, API data, or map tiles. */
export function OwnerVehicleLocationStatus({state='closed'}:{state?:keyof typeof inactiveLabel}){
 return <section className="space-y-2" aria-label="การแชร์ตำแหน่งรถ">
  <h2 className="inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink">
   <MapPin size={16} aria-hidden="true"/> ตำแหน่งรถ
  </h2>
  <p role="status" className="text-xs text-muted-foreground">{inactiveLabel[state]}</p>
 </section>;
}
export function OwnerVehicleLocation({token,scope,accountId,pilot=false,fromAlert=false,compact,hideShareControls=false}:{token:string;scope:VehicleLocationScope;accountId:string;pilot?:boolean;fromAlert?:boolean;compact?:CompactOwnerLocation;hideShareControls?:boolean}){
 const [expanded,setOpen]=useState(fromAlert);
 const open=compact?.open??expanded,card=Boolean(compact);
 const visibilityRef=useRef<HTMLElement>(null);
 const [visible,setVisible]=useState(false);
 const [mapConfirmed,setMapConfirmed]=useState(false);
 useEffect(()=>{
  const el=visibilityRef.current;
  if(!card||!el)return;
  const observer=new IntersectionObserver(([entry])=>setVisible(entry.isIntersecting));
  observer.observe(el);return()=>observer.disconnect();
 },[card]);
 const [value,setValue]=useState<Snapshot|null>(null);
 const {vehicleId,periodId,scopeId,kind,fleetUseId}=scope.kind==='COMPANY'?scope:{...scope,fleetUseId:undefined};
 const personalGuestCanonical=kind==='PERSONAL'&&import.meta.env.VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true';
 const companyCanonical=kind==='COMPANY'&&import.meta.env.VITE_SCC_B09_COMPANY_OWNER_LOCATION_ENABLED==='true';
 const scopeKey=[kind,scopeId,vehicleId,periodId,fleetUseId??''].join(':');
 useEffect(()=>{
  if(!token||(!open&&(card?!visible:kind!=='PERSONAL')))return;
  let active=true;
  let request:AbortController|undefined,timer:number|undefined;
  const pause=()=>{
    if(timer!==undefined){window.clearTimeout(timer);timer=undefined;}
    request?.abort();request=undefined;
  };
  const load=async()=>{
    if(!active||document.visibilityState!=='visible'||request)return;
    const c=new AbortController();
    request=c;
    let raw:unknown=null;
    try{
     const r=await locationRequest(scope,token,personalGuestCanonical?'/api/vehicles/personal-owner-guest-location':companyCanonical?'/api/vehicles/company-owner-location':'/api/vehicles/owner-location',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json',...(open&&!fleetUseId&&import.meta.env.VITE_SCC_GPS_EDGE_LIVE_ENABLED==='true'?{'X-SCC-Live-View':'1'}:{})},
       body:JSON.stringify({vehicleId,periodId,scopeId}),cache:'no-store',signal:AbortSignal.any([c.signal,AbortSignal.timeout(7000)])});
     if(r.ok)raw=await r.json();
    }catch{/* Report unknown, not fresh data or confirmed sharing off. */}
    if(!active||c.signal.aborted||request!==c)return;
    request=undefined;
    setValue({scopeKey,token,at:Date.now(),raw});
    if(card&&open)setMapConfirmed(true);
    if(document.visibilityState==='visible')timer=window.setTimeout(()=>{timer=undefined;void load();},open?5000:60000);
  };
  const resume=()=>{if(timer!==undefined){window.clearTimeout(timer);timer=undefined;}void load();};
  const conceal=()=>{pause();setValue(null);setMapConfirmed(false);};
  const visibility=()=>document.visibilityState==='visible'?resume():conceal();
  window.addEventListener('pageshow',resume);window.addEventListener('pagehide',conceal);
  document.addEventListener('visibilitychange',visibility);void load();
  return()=>{active=false;pause();window.removeEventListener('pageshow',resume);window.removeEventListener('pagehide',conceal);document.removeEventListener('visibilitychange',visibility);};
 },[open,kind,token,scopeKey,vehicleId,periodId,scopeId,fleetUseId,companyCanonical,personalGuestCanonical,card,visible]);
 const current=value&&value.scopeKey===scopeKey&&value.token===token?value:null;
 const [expiryClock,setExpiryClock]=useState(0);
 const asOf=current?Math.max(current.at,expiryClock):0;
 const state=current?readOwnerLocation(current.raw,scope,asOf):null;
 useEffect(()=>{
  if(!current||!state)return;
  const until=Math.min(state.contactExpiry??Infinity,state.presence==='parked'?Date.parse((current.raw as {parkObservedAt:string}).parkObservedAt)+90000:Infinity);
  if(!Number.isFinite(until))return;
  const timer=window.setTimeout(()=>setExpiryClock(Date.now()),Math.max(1,until-Date.now()+5));
  return()=>window.clearTimeout(timer);
 },[current,state?.presence,state?.contactExpiry]);
 const lastMileageReceipt=useRef<{scope:string;token:string;received:string|null;emitted:number}|null>(null);
 useEffect(()=>{
  if(!state||state.kind==='unavailable')return;
  const received=state.point?.receivedAt??null,previous=lastMileageReceipt.current;
  const same=previous?.scope===scopeKey&&previous.token===token;
  // Follow already-received owner GPS status; no new polling or location data in this event.
  if(same&&received!==previous.received&&(received!==null||state.kind==='off')&&(state.kind==="off"||Date.now()-previous.emitted>=50000)){
   lastMileageReceipt.current={scope:scopeKey,token,received,emitted:Date.now()};
   window.dispatchEvent(new CustomEvent('scc-mileage-available',{detail:{vehicleId,periodId}}));
  }else if(!same)lastMileageReceipt.current={scope:scopeKey,token,received,emitted:0};
 },[scopeKey,token,vehicleId,periodId,state?.kind,state?.point?.receivedAt]);
 const freshOwner=state!==null&&state.kind!=='unavailable';
 const on=state?.kind==='waiting'||state?.kind==='fresh'||state?.kind==='stale';
 // Only a valid, exact-scope owner snapshot in the off state may fall back to saved history.
 // A denied, aborted, or unavailable live response must never reveal a saved point here.
 const showSaved=!fromAlert&&state?.kind==='off'&&!fleetUseId&&import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED==='true';
 const reporter=current?.raw&&typeof current.raw==='object'&&'reporterRole' in current.raw?current.raw.reporterRole:null;
 const guestSharing=personalGuestCanonical&&on&&reporter==='guest';
 const canLink=!hideShareControls&&!card&&!fromAlert&&freshOwner&&!guestSharing&&kind==='PERSONAL'&&location.origin===releasePhoneOrigin&&/Android/i.test(navigator.userAgent)&&(pilot||import.meta.env.VITE_SCC_PERSONAL_ANDROID_LINK_ENABLED==='true');
 const appLink=canLink?personalPhoneLink(scope,on?'stop':'start'):null;
 const button='inline-flex min-h-11 items-center gap-1.5 rounded-lg border border-border px-3 py-2 text-sm font-medium text-action-ink';
 const panel=showSaved?<OwnerSavedPosition key={scopeKey} token={token} scope={scope}/>:
    current?<VehicleLocationPanel key={scopeKey} snapshot={current.raw} scope={scope} now={asOf} token={token}/>:<p role="status">กำลังตรวจสอบสถานะตำแหน่ง</p>;
 if(compact){
  const control=<button type="button" className={'relative z-10 inline-flex size-11 shrink-0 items-center justify-center rounded-lg text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2'+(open?' bg-accent':'')} aria-label={open?'ปิดแผนที่':'ตำแหน่งรถ'} title={open?'ปิดแผนที่':'ตำแหน่งรถ'} aria-expanded={open} onClick={()=>{setMapConfirmed(false);compact.onToggle();}}>
   <MapPin size={18} aria-hidden="true"/>
  </button>;
  return <section ref={visibilityRef} className="relative z-10 space-y-1" aria-label={'สถานะตำแหน่ง '+compact.vehicleName}>
   {compact.header?compact.header(control):<div className="flex justify-end">{control}</div>}
   {state?.kind!=='off'&&<p className={'text-xs '+(state?.kind==='stale'&&!state.presence?'text-error':'text-muted-foreground')} role="status">
    {state?.contactLabel?state.contactLabel:state?.presence==='parked'?'จอดอยู่ · ออนไลน์':state?.presence==='unknown'?'ยังยืนยันสถานะรถไม่ได้':compactLabels[state?.kind??'pending']}
    {state?.kind==='fresh'&&state.point&&<> · พิกัด <time dateTime={state.point.occurredAt}>{compactTime.format(new Date(state.point.occurredAt))}</time></>}
   </p>}
   {open&&(mapConfirmed?panel:<p role="status">กำลังตรวจสอบสถานะตำแหน่ง</p>)}
  </section>;
 }
 if(pilot&&!freshOwner)return <OwnerVehicleLocationStatus state={current?'unavailable':'pending'}/>;
 return <section className="space-y-2" aria-label="การแชร์ตำแหน่งรถ">
   <div className="flex flex-wrap items-center gap-2">
    <button type="button" className={button} aria-expanded={open} onClick={()=>setOpen(o=>!o)}><MapPin size={16} aria-hidden="true"/> ตำแหน่งรถ</button>
    {!pilot&&canLink&&<ConnectPersonalPhone key={scopeKey} scope={scope} accountId={accountId}/>}
    {appLink&&<a className={button+(on?' bg-accent':'')} href={appLink} rel="noreferrer" referrerPolicy="no-referrer"><LocateFixed size={16} aria-hidden="true"/>{on?'ปิดแชร์ตำแหน่ง':'เปิดแชร์ตำแหน่ง'}</a>}
   </div>
   {!hideShareControls&&kind==='PERSONAL'&&state?.kind!=='unavailable'&&state&&<p className="text-xs text-muted-foreground">{on?'เปิดแชร์ตำแหน่งอยู่':'ปิดแชร์ตำแหน่งอยู่'}</p>}
   {!fromAlert&&import.meta.env.VITE_SCC_OWNER_ROUTE_WATCH_ENABLED==='true'&&<OwnerRouteWatch key={scopeKey+':'+accountId} scope={scope} token={token} point={state?.point??null} onOpenMap={()=>setOpen(true)}/>}
   {!pilot&&!fromAlert&&!fleetUseId&&freshOwner&&<><SpeedPreference token={token} scope={scope}/><StationaryPreference token={token} scope={scope}/><MissionStops key={scopeKey} token={token} scope={scope} point={state?.point??null}/></>}
   {!open&&state?.contactLabel&&<p role="status">{state.contactLabel}</p>}
   {!open&&!state?.contactLabel&&state?.presence&&<p role="status">{state.presence==='parked'?'จอดอยู่ · โทรศัพท์ออนไลน์':'ยังยืนยันสถานะรถไม่ได้'}</p>}
   {!open&&!state?.contactLabel&&!state?.presence&&state?.kind==='stale'&&<p role="alert" className="text-sm text-error">ยังไม่ได้รับตำแหน่งใหม่จากโทรศัพท์</p>}
   {open&&panel}
 </section>;
}
