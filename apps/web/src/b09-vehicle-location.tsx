import {DurableEnrollmentControl,durableEnrollmentEnabled} from './b09-durable-enrollment';
import { useEffect, useId, useRef, useState, type MouseEvent, type ReactNode } from 'react';
import { B09OwnerLiveMap } from './b09-owner-live-map';
import {missingDeliveryCopy,readDeliveryHealth,type DeliveryHealth} from './b09-delivery-alert';
import { MapPin, RefreshCw } from 'lucide-react';
import { Button } from './components/ui/button';
import {OwnerVehicleInstallCard,saveAuthorizedApk} from './b09-vehicle-install';
import {OwnerPhoneSetupInVehicle,announceOwnerPhoneCard,beginOwnerPhoneAttempt,sameScope,type OwnerSetup} from './b09-owner-handoff';
import { isStale, isValidScope, matchingTrial, readLocation, type LocationScope } from './b09-location-model';

const devOrigin = 'https://smartcarconnect-platform.vercel.app';
const appOpen = 'https://smartcarconnect-platform.onrender.com/b09/owner-open';
const endpoint = '/api/b09/owner-trial/';
const dateFormat = new Intl.DateTimeFormat('th-TH', { dateStyle:'medium', timeStyle:'short', timeZone:'Asia/Bangkok' });
type Props = { token: string; scope: LocationScope; heading?:ReactNode; contextHeading?:ReactNode; ownerSetup?:OwnerSetup|null; onCancelOwnerSetup?:()=>void };
type State = { status:'loading'|'offline'|'unavailable'|'disabled'|'no-trial' } |
  ({ status:'ready'; time:number; accessToken:string; trialId:string; health:DeliveryHealth|null; stopPending:boolean; pairingOnly:boolean; canControl:boolean; locationRestricted:boolean; viewerRole:'OWNER'|'DRIVER' } & ReturnType<typeof readLocation>);
function mapURL(lat:number,lng:number) {
  return 'https://www.google.com/maps/search/?api=1&query='+encodeURIComponent(lat.toFixed(5)+','+lng.toFixed(5));
}

export function B09VehicleLocationCard(props:Props) {
  const trialEnabled=import.meta.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED==='true';
  const installEnabled=import.meta.env.VITE_SCC_B09_OWNER_INSTALL_ENABLED==='true';
  if(window.location.origin!==devOrigin||!isValidScope(props.scope)||(!trialEnabled&&!installEnabled))return <>{props.heading}</>;
  return <VehicleGpsMenu key={JSON.stringify(props.scope)} {...props} trialEnabled={trialEnabled} installEnabled={installEnabled}/>;
}

export function B09DriverLocationCard(props:Props){
  const enabled=import.meta.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED==='true';
  if(!enabled||window.location.origin!==devOrigin||props.scope.kind!=='COMPANY'||!isValidScope(props.scope))return <>{props.heading}</>;
  return <LocationScopeCard key={JSON.stringify(props.scope)} {...props}
    audience="DRIVER" panelId="driver-sharing-panel" panelVisible installEnabled={false}
    renderMenu={control=><div className="flex flex-wrap items-center justify-between gap-2">
      <div className="min-w-0 flex-1">{props.heading}</div>{control}
    </div>}/>;
}

function VehicleGpsMenu({heading,contextHeading,trialEnabled,installEnabled,...props}:Props&{trialEnabled:boolean;installEnabled:boolean}){
  const setup=trialEnabled&&props.ownerSetup&&sameScope(props.ownerSetup.scope,props.scope)?props.ownerSetup.request.state:null;
  const [open,setOpen]=useState(false);
  const [dismissedSetup,setDismissedSetup]=useState<string|null>(null);
  const visible=open||(!!setup&&dismissedSetup!==setup);
  const panelId=useId();
  function toggle(){
    if(visible){setOpen(false);if(setup)setDismissedSetup(setup);}
    else setOpen(true);
  }
  function renderMenu(control:ReactNode){
    return <div className="flex min-w-0 flex-wrap items-center gap-2">
      {(heading??contextHeading)&&<div className="min-w-0 flex-1">{heading??contextHeading}</div>}
      <div className="ml-auto inline-flex shrink-0 items-center gap-2">
        {control}
        <button type="button" className="inline-flex size-11 shrink-0 items-center justify-center rounded-xl border border-border bg-surface text-action-ink hover:bg-accent focus-visible:outline-2 focus-visible:outline-offset-2"
          title="ดูตำแหน่ง" aria-label="เมนู GPS" aria-expanded={visible} aria-controls={panelId} onClick={toggle}>
          <MapPin size={18} aria-hidden="true"/>
        </button>
      </div>
    </div>;
  }
  if(trialEnabled)return <LocationScopeCard {...props} audience="OWNER" panelId={panelId} panelVisible={visible}
    installEnabled={installEnabled} renderMenu={renderMenu}/>;
  const closedOnAndroid=/Android/i.test(navigator.userAgent)?
    <span className="inline-flex min-h-11 shrink-0 items-center rounded-xl border border-border bg-surface px-2 text-xs font-medium text-muted-foreground">ยังไม่เปิดให้เชื่อม</span>:null;
  return <div className="space-y-2">{renderMenu(durableEnrollmentEnabled()&&/Android/i.test(navigator.userAgent)?<DurableEnrollmentControl scope={props.scope}/>:closedOnAndroid)}
    <div id={panelId} hidden={!visible}>{visible&&installEnabled&&<OwnerVehicleInstallCard token={props.token} scope={props.scope}/>}</div>
  </div>;
}

function LocationScopeCard({token,scope,ownerSetup,onCancelOwnerSetup,panelId,panelVisible,installEnabled,renderMenu,audience}:Props&
 {audience:"OWNER"|"DRIVER";panelId:string;panelVisible:boolean;installEnabled:boolean;renderMenu:(control:ReactNode)=>ReactNode}) {
  const driverMode=audience==='DRIVER';
  const [result,setResult]=useState<State>({status:'loading'});
  const [copy,setCopy]=useState('');
  const establishedLink=useRef(false);
  const [revision,setRevision]=useState(0);
 const [toggle,setToggle]=useState<{trialId:string;enabled:boolean;until:number}|null>(null);
 const [toggleError,setToggleError]=useState('');
 const [requestId,setRequestId]=useState(()=>crypto.randomUUID());
  const [download,setDownload]=useState<'idle'|'busy'|'error'>('idle');
  const scopeId=scope.kind==='PERSONAL' ? scope.scopeId : scope.organizationId;
  const fleetUseId=scope.kind==='COMPANY' ? scope.fleetUseId : undefined;
  useEffect(()=>{
    let alive=true,running=false,ctrl:AbortController|undefined,timer:ReturnType<typeof setTimeout>|undefined;
    const post=async(path:string,body:object,signal:AbortSignal)=>{
      const r=await fetch(endpoint+path,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(body),cache:'no-store',redirect:'error',signal});
      if (r.status===404&&path==='vehicles') return null;
      if(!r.ok)throw Error('Location unavailable');
      const data=await r.json();
      if(data?.status!=='ready')throw Error('Location unavailable');
      return data;
    };
    async function refresh() {
      if(!alive||running||document.visibilityState==='hidden')return;
      setCopy('');
      if(!navigator.onLine){setResult({status:'offline'});return;}
      running=true;
      const current=new AbortController();ctrl=current;timer=setTimeout(()=>current.abort(),10_000);
      const selected:LocationScope=scope.kind==='PERSONAL'?{kind:'PERSONAL',scopeId,vehicleId:scope.vehicleId,periodId:scope.periodId}:
        {kind:'COMPANY',organizationId:scopeId,fleetUseId,vehicleId:scope.vehicleId,periodId:scope.periodId};
      try {
        const list=await post('vehicles',{},current.signal);
        if(!alive)return;
        if(!list){establishedLink.current=false;setResult({status:'disabled'});return;}
        const trialId=matchingTrial(list.vehicles,selected,Date.now());
        if(!trialId){establishedLink.current=false;setResult({status:'no-trial'});return;}
        const details=panelVisible&&!driverMode;
        const data=await post(details?'latest':'status',{trialId},current.signal);
        if(alive&&data){
          const time=Date.now();
          if(data.viewerRole!==audience){establishedLink.current=false;setResult({status:'no-trial'});return;}
          establishedLink.current=data.phoneLinked===true;
          setResult({status:'ready',time,accessToken:token,trialId,health:readDeliveryHealth(data.deliveryHealth),stopPending:data.switchOffPending===true,
            pairingOnly:data.pairingOnly===true,canControl:data.canControl===true,locationRestricted:data.locationRestricted===true,viewerRole:data.viewerRole,
            ...readLocation(details?data:{...data,latest:null},time)});

        }
      } catch {
        if(alive)setResult({status:navigator.onLine?'unavailable':'offline'});
      } finally {if(timer)clearTimeout(timer);running=false;}
    }
    void refresh();
    const scheduled=setInterval(()=>void refresh(),toggle?2_000:10_000);
    const offline=()=>{ctrl?.abort();setResult({status:'offline'});};
    const visible=()=>{if(document.visibilityState==='visible')void refresh();};
    document.addEventListener('visibilitychange',visible);
    window.addEventListener('online',refresh);
    window.addEventListener('offline',offline);
    return ()=>{
      alive=false;ctrl?.abort();if(timer)clearTimeout(timer);clearInterval(scheduled);
      document.removeEventListener('visibilitychange',visible);
      window.removeEventListener('online',refresh);window.removeEventListener('offline',offline);
    };
  },[token,scope.kind,scope.vehicleId,scope.periodId,scopeId,fleetUseId,revision,toggle,panelVisible,driverMode,audience]);

  const current=result.status==='ready'&&result.accessToken===token?result:null;
  useEffect(()=>{
    if(!toggle)return;
    if(current?.trialId===toggle.trialId&&
        (toggle.enabled?current.state==='sharing':current.state==='stopped')){
      setToggle(null);return;
    }
    const wait=setTimeout(()=>{
      setToggle(null);
      setToggleError('ยังไม่ได้รับการยืนยันจากโทรศัพท์');
    },Math.max(0,toggle.until-Date.now()));
    return ()=>clearTimeout(wait);
  },[current?.trialId,current?.state,toggle]);
  const point=panelVisible&&!driverMode&&current?.viewerRole==='OWNER'&&!current.locationRestricted&&!current.pairingOnly
    ?current.point:undefined;
  const stale=!!point&&isStale(point,Date.now());
  const mapActive=!!point&&current?.state==='sharing'&&!current.stopPending&&toggle?.enabled!==false;
  const mapFresh=mapActive&&!stale&&current?.health?.state==='receiving';
  const isAndroid=/Android/i.test(navigator.userAgent);
  const stop=current?.state==='sharing';
  const [phoneAttempt,setPhoneAttempt]=useState(()=>globalThis.crypto?.randomUUID?.()??'');
  const [phoneSetupError,setPhoneSetupError]=useState(false);
  const returnSetup=ownerSetup?.viewerRole===audience&&ownerSetup&&current?.canControl&&ownerSetup.request.trialId===current.trialId&&sameScope(ownerSetup.scope,scope)?ownerSetup:null;
  const setup=current?.phoneLinked===true?null:returnSetup;
  const returnAttempt=panelVisible?returnSetup?.request.attemptId:undefined;
  const card=useRef<HTMLElement|null>(null);
  const handledReturn=useRef<string|null>(null);
  useEffect(()=>{
    if(!returnAttempt||handledReturn.current===returnAttempt)return;
    // Lazy company/personal routes finish mounting before scrolling the verified card.
    const frame=window.requestAnimationFrame(()=>{
      const panel=card.current;
      if(!panel)return;
      handledReturn.current=returnAttempt;
      panel.focus({preventScroll:true});
      panel.scrollIntoView({block:'start',behavior:'instant'});
      announceOwnerPhoneCard(returnAttempt);
    });
    return()=>window.cancelAnimationFrame(frame);
  },[returnAttempt]);
  function sendToggle(e:MouseEvent<HTMLAnchorElement>){
    if(!current?.canControl||current.pairingOnly||current.stopPending||toggle||e.button!==0||e.altKey||e.ctrlKey||e.metaKey||e.shiftKey){
      e.preventDefault();return;
    }
    const trialId=current.trialId, enabled=!stop, id=requestId;
    setToggleError('');setToggle({trialId,enabled,until:Date.now()+22_000});
    // Allow the direct gesture to launch the app link. The UUID is correlation
    // only. Native waits for the independently authenticated request below.
    setTimeout(()=>setRequestId(crypto.randomUUID()),0);
    void fetch(endpoint+'switch',{method:'POST',
      headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify({trialId,requestId:id,enabled}),cache:'no-store',redirect:'error',keepalive:true})
      .then(r=>{if(!r.ok)throw Error();}).catch(()=>{
        setToggle(v=>v?.trialId===trialId&&v.enabled===enabled?null:v);
        setToggleError('ยังเปลี่ยนสถานะไม่ได้ กรุณาตรวจการเชื่อมต่อแล้วลองอีกครั้ง');
      });
  }
  async function copyPoint() {
    if(!point)return;
    try{await navigator.clipboard.writeText(point.latitude.toFixed(5)+', '+point.longitude.toFixed(5));setCopy('คัดลอกพิกัดแล้ว');}
    catch{setCopy('คัดลอกไม่ได้ เลือกข้อความพิกัดเพื่อคัดลอกได้');}
  }
  async function downloadApk() {
    if(!current?.apkAvailable||download==='busy')return;
    setDownload('busy');
    try{
      await saveAuthorizedApk(endpoint+'apk',token,{trialId:current.trialId},AbortSignal.timeout(120_000));
      setDownload('idle');
    }catch{setDownload('error');}
  }
  const pending=current?.stopPending||toggle?.enabled===false?'กำลังปิด…':toggle?'กำลังเปิด…':null;
  const confirmed=stop?'เปิด':'ปิด';
  const labels=<span className="text-left text-xs leading-tight"><span className="block">แชร์ตำแหน่ง</span>
    <span className="block font-semibold">{pending??confirmed}</span></span>;
  const pairControl=!setup&&isAndroid&&current?.canControl&&current.phoneLinked===false?
    <a className={driverMode?"inline-flex min-h-11 items-center font-medium text-action-ink underline":"inline-flex min-h-11 shrink-0 items-center justify-center whitespace-nowrap rounded-xl border border-border bg-surface px-3 text-xs font-semibold text-action-ink hover:bg-accent focus-visible:outline-2 focus-visible:outline-offset-2"}
        href={appOpen+'#action=setup&trial='+current.trialId+'&attempt='+phoneAttempt} referrerPolicy="no-referrer" onClick={e=>{
          if(!beginOwnerPhoneAttempt(current.trialId,phoneAttempt)){e.preventDefault();setPhoneSetupError(true);return;}
          setPhoneSetupError(false);window.setTimeout(()=>setPhoneAttempt(globalThis.crypto?.randomUUID?.()??''),400);
        }}>{driverMode?"เชื่อมโทรศัพท์เครื่องนี้":"เชื่อมโทรศัพท์"}</a>:null;
  const closedControl=!driverMode&&isAndroid&&(result.status==='disabled'||result.status==='no-trial')?
    <span className="inline-flex min-h-11 shrink-0 items-center rounded-xl border border-border bg-surface px-2 text-xs font-medium text-muted-foreground">ยังไม่เปิดให้เชื่อม</span>:null;
  const control=setup?null:!driverMode&&pairControl?pairControl:current?.phoneLinked===true&&current.state!=='unknown'?
    isAndroid&&current.canControl?(current.pairingOnly?
      <button type="button" role="switch" aria-label="แชร์ตำแหน่ง" aria-checked={false} disabled
        className="flex min-h-11 shrink-0 items-center rounded-xl border border-border bg-surface px-2 text-muted-foreground">{labels}</button>:
      <a role="switch" aria-label="แชร์ตำแหน่ง" aria-checked={stop} aria-disabled={!!pending}
        className="inline-flex min-h-11 shrink-0 items-center gap-2 rounded-xl border border-border bg-surface px-2 text-action-ink hover:bg-accent focus-visible:outline-2 focus-visible:outline-offset-2"
        href={appOpen+'#action='+(stop?'stop':'start')+'&trial='+current.trialId+'&request='+requestId}
        target="_blank" rel="noopener noreferrer" referrerPolicy="no-referrer" onClick={sendToggle}
        onKeyDown={e=>{if(e.key===' '){e.preventDefault();e.currentTarget.click();}}}>
        {labels}
        <span aria-hidden="true" className={'relative h-5 w-9 rounded-full '+(stop?'bg-emerald-700':'bg-slate-500')}>
          <span className={'absolute top-0.5 size-4 rounded-full bg-white '+(stop?'right-0.5':'left-0.5')}/>
        </span>
      </a>):<span className="text-xs">แชร์ตำแหน่ง: {pending??confirmed}</span>:
    establishedLink.current&&(result.status==='offline'||result.status==='unavailable'||current?.state==='unknown')?
      <span className="text-xs text-muted-foreground">ยังตรวจสถานะการแชร์ไม่ได้</span>:closedControl;
  const enrollment=<>
    {setup&&onCancelOwnerSetup&&<OwnerPhoneSetupInVehicle key={setup.request.state} setup={setup} token={token} onCancel={onCancelOwnerSetup}/> }
    {current&&!setup&&<div className="space-y-2 rounded-xl border border-border p-3 text-sm">
      {isAndroid&&current.phoneLinked===true&&<p>เชื่อมโทรศัพท์แล้ว</p>}
      {current.pairingOnly&&current.phoneLinked===true&&<p>รอบนี้ทดสอบเฉพาะการเชื่อมโทรศัพท์</p>}
      {driverMode&&pairControl}
      {!isAndroid&&<p>เปิดหน้ารถนี้บนโทรศัพท์ Android ที่จะส่งตำแหน่ง</p>}
      {driverMode&&phoneSetupError&&<p role="status">เปิดการเชื่อมไม่ได้ กรุณาอนุญาตให้เบราว์เซอร์บันทึกข้อมูลเว็บไซต์แล้วลองใหม่</p>}
      {isAndroid&&!installEnabled&&(!driverMode||current.apkAvailable)&&<details className="space-y-2"><summary className="cursor-pointer py-1 font-medium">ติดตั้งแอปครั้งแรก</summary>
        {current.apkAvailable?<Button type="button" disabled={download==='busy'} onClick={()=>void downloadApk()}>{download==='busy'?'กำลังดาวน์โหลด…':'ดาวน์โหลดแอป SmartCarConnect สำหรับ Android'}</Button>:<p>ยังไม่มีไฟล์ติดตั้งพร้อมดาวน์โหลดจากหน้ารถนี้</p>}
        {current.apkAvailable&&<p className="text-muted-foreground">ติดตั้งจากไฟล์นี้ครั้งแรก แล้วกลับมาที่หน้ารถเพื่อเริ่มงาน</p>}
        {download==='error'&&<p role="status">ดาวน์โหลดไม่สำเร็จ กรุณาตรวจสิทธิ์และลองใหม่</p>}
      </details>}
    </div>}
  </>;
  if(driverMode)return <section ref={card} tabIndex={-1} aria-label="แชร์ตำแหน่งสำหรับคนขับ" className="scroll-mt-4 space-y-3 rounded-xl border border-border bg-surface p-3">
    {renderMenu(control)}
    <p className="text-sm text-muted-foreground">โทรศัพท์จะส่งตำแหน่งเมื่อคุณเปิดแชร์ เจ้าของรถที่มีสิทธิ์ดูตำแหน่งได้</p>
    {result.status==='loading'&&<p role="status">กำลังตรวจสอบสิทธิ์ของรถ…</p>}
    {(result.status==='no-trial'||result.status==='disabled')&&<p>การแชร์ตำแหน่งยังไม่เปิดสำหรับงานรถคันนี้</p>}
    {(result.status==='offline'||result.status==='unavailable')&&<p role="status">ยังยืนยันสถานะไม่ได้ หากกำลังแชร์อยู่ คุณหยุดได้จากการแจ้งเตือน SmartCarConnect</p>}
    {pending&&<p role="status" className="sr-only">{pending}</p>}
    {toggleError&&<p role="status">{toggleError}</p>}
    {current?.state==='sharing'&&!current.stopPending&&toggle?.enabled!==false&&current.health?.state==='stale'&&
      <p role="alert" className="rounded-md bg-amber-50 px-2 py-1 text-sm font-medium text-amber-950">ยังส่งตำแหน่งไม่ได้ ตรวจอินเทอร์เน็ตและให้แอปทำงานพื้นหลัง</p>}
    {enrollment}
    {isAndroid&&current?.canControl&&<details className="text-sm text-muted-foreground">
      <summary className="cursor-pointer py-2">แชร์ขณะล็อกจอ</summary>
      <p>ถ้าต้องแชร์ขณะล็อกจอ ให้อนุญาตให้ SmartCarConnect ทำงานพื้นหลังในการตั้งค่าโทรศัพท์</p>
    </details>}
  </section>;
  return <div className="space-y-2">
   {renderMenu(control)}
   {phoneSetupError&&<p role="status" className="text-sm text-muted-foreground">เปิดการเชื่อมไม่ได้ กรุณาอนุญาตให้เบราว์เซอร์บันทึกข้อมูลเว็บไซต์แล้วลองใหม่</p>}
   {pending&&<p role="status" className="sr-only">{pending}</p>}
   {toggleError&&<p role="status" className="text-sm text-muted-foreground">{toggleError}</p>}
   {!panelVisible&&current?.state==='sharing'&&!current.stopPending&&toggle?.enabled!==false&&current.health?.state==='stale'&&
    <p role="alert" className="rounded-md bg-amber-50 px-2 py-1 text-sm font-medium text-amber-950">{missingDeliveryCopy}</p>}
   <div id={panelId} hidden={!panelVisible} className="space-y-2">
    {panelVisible&&installEnabled&&<OwnerVehicleInstallCard token={token} scope={scope}/>}
    {panelVisible&&result.status!=='disabled'&&<section ref={card} tabIndex={-1} aria-label="ตำแหน่งจากมือถือ" className="scroll-mt-4 space-y-3 rounded-2xl border border-border bg-surface p-4">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h3 className="flex items-center gap-2 font-semibold"><MapPin size={20} aria-hidden="true"/> ตำแหน่งล่าสุดจากมือถือ</h3>
      {(result.status==='offline'||result.status==='unavailable')&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{setResult({status:'loading'});setRevision(x=>x+1);}}><RefreshCw size={16} aria-hidden="true"/> ลองใหม่</Button>}
    </div>
    <div role="alert" aria-atomic="true">
      {current?.state==='sharing'&&!current.stopPending&&toggle?.enabled!==false&&current.health?.state==='stale'&&
        <div className="space-y-1 rounded-xl border border-amber-600/40 bg-amber-50 p-3 text-sm text-amber-950">
          <p className="font-semibold">{missingDeliveryCopy}</p>
          <p>{current.health.lastFreshAt
            ?<>อัปเดตสดล่าสุด <time dateTime={current.health.lastFreshAt}>{dateFormat.format(new Date(current.health.lastFreshAt))} น.</time></>
            :'เปิดแชร์มาอย่างน้อย 5 นาทีแล้ว แต่ยังไม่มีพิกัดสด'}</p>
        </div>}
    </div>
    <div role="status" className="space-y-1 text-sm">
      {result.status==='loading'&&<p>กำลังตรวจสถานะตำแหน่ง…</p>}
      {result.status==='offline'&&<p>ออฟไลน์ ยังยืนยันตำแหน่งล่าสุดไม่ได้</p>}
      {result.status==='unavailable'&&<p>ดูตำแหน่งไม่ได้ในขณะนี้ สิทธิ์หรือรอบทดสอบอาจเปลี่ยนไป</p>}
      {(result.status==='offline'||result.status==='unavailable')&&<p>ถ้ากำลังแชร์อยู่ กดหยุดได้จากการแจ้งเตือน SmartCarConnect</p>}
      {result.status==='no-trial'&&<p>รถคันนี้ยังไม่มีรอบแชร์ตำแหน่งที่เปิดให้บัญชีนี้</p>}
      {current?.state==='not_started'&&<p className="font-medium">ยังไม่ได้เริ่มแชร์ตำแหน่ง</p>}
      {current?.state==='sharing'&&!current.stopPending&&toggle?.enabled!==false&&current.health?.state!=='stale'&&<p className="font-medium">{current.health?.state==='receiving'?'กำลังได้รับตำแหน่ง':'เปิดแชร์แล้ว รอตำแหน่งจากโทรศัพท์'}</p>}
      {current?.state==='stopped'&&<p className="font-medium">หยุดแชร์ตำแหน่งแล้ว</p>}
      {current&&!point&&<p>{current.locationRestricted?'การใช้รถร่วมกับบริษัทไม่รวมสิทธิ์ดูพิกัดละเอียด':'ยังไม่ได้รับตำแหน่งจากมือถือ'}</p>}
      {point&&<>
        {stale&&current?.health?.state!=='stale'&&<p className="font-medium">พิกัดที่แสดงเป็นข้อมูลย้อนหลัง</p>}
        <p>เวลาของพิกัด: <time dateTime={point.occurredAt}>{dateFormat.format(new Date(point.occurredAt))} น.</time> (เวลาไทย)</p>
        <p>ความแม่นยำประมาณ {new Intl.NumberFormat('th-TH',{maximumFractionDigits:1}).format(point.accuracyMeters)} ม.</p>
        <p className="text-muted-foreground">เป็นพิกัดที่มือถือส่งล่าสุด ไม่ยืนยันตำแหน่งปัจจุบันของรถ</p>
      </>}
    </div>
    {point&&mapActive&&<B09OwnerLiveMap point={point} fresh={mapFresh}/>}
    {point&&<div className="space-y-2 rounded-xl bg-accent p-3 text-sm">
      <p className="tabular-nums" aria-label="ละติจูดและลองจิจูด">{point.latitude.toFixed(5)}, {point.longitude.toFixed(5)}</p>
      <div className="flex flex-wrap gap-2">
        <Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void copyPoint()}>คัดลอกพิกัด</Button>
        <Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{
          if(window.confirm('เปิดใน Google Maps จะส่งพิกัดนี้ให้ Google และเปิดแท็บใหม่ ต้องการเปิดหรือไม่?'))
            window.open(mapURL(point.latitude,point.longitude),'_blank','noopener,noreferrer');
        }}>เปิดใน Google Maps</Button>
      </div>
      {copy&&<p role="status">{copy}</p>}
    </div>}
    {enrollment}
    </section>}
   </div>
  </div>;
}
