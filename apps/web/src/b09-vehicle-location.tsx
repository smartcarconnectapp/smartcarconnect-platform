import { useEffect, useId, useState, type ReactNode } from 'react';
import { MapPin, RefreshCw } from 'lucide-react';
import { Button } from './components/ui/button';
import {OwnerVehicleInstallCard,saveAuthorizedApk} from './b09-vehicle-install';
import {OwnerPhoneSetupInVehicle,sameScope,type OwnerSetup} from './b09-owner-handoff';
import { isStale, isValidScope, matchingTrial, readLocation, type LocationScope } from './b09-location-model';

const devOrigin = 'https://smartcarconnect-platform.vercel.app';
const appOpen = 'https://smartcarconnect-platform.onrender.com/b09/owner-open';
const endpoint = '/api/b09/owner-trial/';
const dateFormat = new Intl.DateTimeFormat('th-TH', { dateStyle:'medium', timeStyle:'short', timeZone:'Asia/Bangkok' });
type Props = { token: string; scope: LocationScope; heading?:ReactNode; contextHeading?:ReactNode; ownerSetup?:OwnerSetup|null; onCancelOwnerSetup?:()=>void };
type State = { status:'loading'|'offline'|'unavailable'|'disabled'|'no-trial' } |
  ({ status:'ready'; time:number; trialId:string } & ReturnType<typeof readLocation>);
function mapURL(lat:number,lng:number) {
  return 'https://www.google.com/maps/search/?api=1&query='+encodeURIComponent(lat.toFixed(5)+','+lng.toFixed(5));
}

export function B09VehicleLocationCard(props:Props) {
  const trialEnabled=import.meta.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED==='true';
  const installEnabled=import.meta.env.VITE_SCC_B09_OWNER_INSTALL_ENABLED==='true';
  if(window.location.origin!==devOrigin||!isValidScope(props.scope)||(!trialEnabled&&!installEnabled))return <>{props.heading}</>;
  return <VehicleGpsMenu key={JSON.stringify(props.scope)} {...props} trialEnabled={trialEnabled} installEnabled={installEnabled}/>;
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
  return <div className="space-y-2">
    <div className="flex min-w-0 items-center gap-2">
      {(heading??contextHeading)&&<div className="min-w-0 flex-1">{heading??contextHeading}</div>}
      <button type="button" className="inline-flex size-11 shrink-0 items-center justify-center rounded-xl border border-border bg-surface text-action-ink hover:bg-accent focus-visible:outline-2 focus-visible:outline-offset-2"
        title="GPS" aria-label="เมนู GPS" aria-expanded={visible} aria-controls={panelId} onClick={toggle}>
        <MapPin size={18} aria-hidden="true"/>
      </button>
    </div>
    <div id={panelId} hidden={!visible}>
      {visible&&<section aria-label="เมนู GPS ของรถ" className="space-y-2">
        {installEnabled&&<OwnerVehicleInstallCard token={props.token} scope={props.scope}/>}
        {trialEnabled&&<LocationScopeCard {...props} showTrialInstall={!installEnabled}/>}
      </section>}
    </div>
  </div>;
}

function LocationScopeCard({token,scope,ownerSetup,onCancelOwnerSetup,showTrialInstall}:Props&{showTrialInstall:boolean}) {
  const [result,setResult]=useState<State>({status:'loading'});
  const [copy,setCopy]=useState('');
  const [revision,setRevision]=useState(0);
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
        if(!list){setResult({status:'disabled'});return;}
        const trialId=matchingTrial(list.vehicles,selected,Date.now());
        if(!trialId){setResult({status:'no-trial'});return;}
        const data=await post('latest',{trialId},current.signal);
        if(alive){const time=Date.now();setResult({status:'ready',time,trialId,...readLocation(data,time)});}
      } catch {
        if(alive)setResult({status:navigator.onLine?'unavailable':'offline'});
      } finally {if(timer)clearTimeout(timer);running=false;}
    }
    void refresh();
    const scheduled=setInterval(()=>void refresh(),30_000);
    const offline=()=>{ctrl?.abort();setResult({status:'offline'});};
    const visible=()=>{if(document.visibilityState==='visible')void refresh();else setResult({status:'loading'});};
    document.addEventListener('visibilitychange',visible);
    window.addEventListener('online',refresh);
    window.addEventListener('offline',offline);
    return ()=>{
      alive=false;ctrl?.abort();if(timer)clearTimeout(timer);clearInterval(scheduled);
      document.removeEventListener('visibilitychange',visible);
      window.removeEventListener('online',refresh);window.removeEventListener('offline',offline);
    };
  },[token,scope.kind,scope.vehicleId,scope.periodId,scopeId,fleetUseId,revision]);

  if(result.status==='disabled')return null;
  const current=result.status==='ready'?result:null;
  const point=current?.point;
  const stale=!!point&&isStale(point,Date.now());
  const isAndroid=/Android/i.test(navigator.userAgent);
  const stop=current?.state==='sharing';
  const setup=ownerSetup&&current&&ownerSetup.request.trialId===current.trialId&&sameScope(ownerSetup.scope,scope)&&current.phoneLinked!==true?ownerSetup:null;
  const action=stop?'stop':current?.phoneLinked===false?'setup':'start';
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
  return <section aria-label="ตำแหน่งจากมือถือ" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h3 className="flex items-center gap-2 font-semibold"><MapPin size={20} aria-hidden="true"/> ตำแหน่งล่าสุดจากมือถือ</h3>
      {result.status!=='loading'&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{setResult({status:'loading'});setRevision(x=>x+1);}}><RefreshCw size={16} aria-hidden="true"/> รีเฟรช</Button>}
    </div>
    <div role="status" className="space-y-1 text-sm">
      {result.status==='loading'&&<p>กำลังตรวจสถานะตำแหน่ง…</p>}
      {result.status==='offline'&&<p>ออฟไลน์ ยังยืนยันตำแหน่งล่าสุดไม่ได้</p>}
      {result.status==='unavailable'&&<p>ดูตำแหน่งไม่ได้ในขณะนี้ สิทธิ์หรือรอบทดสอบอาจเปลี่ยนไป</p>}
      {(result.status==='offline'||result.status==='unavailable')&&<p>ถ้ากำลังแชร์อยู่ กดหยุดได้จากการแจ้งเตือน SmartCarConnect</p>}
      {result.status==='no-trial'&&<p>รถคันนี้ยังไม่มีรอบแชร์ตำแหน่งที่เปิดให้บัญชีนี้</p>}
      {current?.state==='not_started'&&<p className="font-medium">ยังไม่ได้เริ่มแชร์ตำแหน่ง</p>}
      {current?.state==='sharing'&&<p className="font-medium">เริ่มแชร์จากแอปแล้ว</p>}
      {current?.state==='stopped'&&<p className="font-medium">หยุดแชร์ตำแหน่งแล้ว</p>}
      {current&&!point&&<p>ยังไม่ได้รับตำแหน่งจากมือถือ</p>}
      {point&&<>
        {stale&&<p className="font-medium">ยังไม่ได้รับตำแหน่งตามรอบล่าสุด</p>}
        <p>เวลาของพิกัด: <time dateTime={point.occurredAt}>{dateFormat.format(new Date(point.occurredAt))} น.</time> (เวลาไทย)</p>
        <p>ความแม่นยำประมาณ {new Intl.NumberFormat('th-TH',{maximumFractionDigits:1}).format(point.accuracyMeters)} ม.</p>
        <p className="text-muted-foreground">เป็นพิกัดที่มือถือส่งล่าสุด ไม่ยืนยันตำแหน่งปัจจุบันของรถ</p>
      </>}
    </div>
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
    {setup&&onCancelOwnerSetup&&<OwnerPhoneSetupInVehicle key={setup.request.state} setup={setup} token={token} onCancel={onCancelOwnerSetup}/> }
    {current&&!setup&&<div className="space-y-2 rounded-xl border border-border p-3 text-sm">
      <h4 className="font-medium">แชร์ตำแหน่งจากโทรศัพท์</h4>
      {isAndroid?<a className="inline-flex min-h-11 items-center font-medium text-action-ink underline" href={appOpen+'#action='+action+'&trial='+current.trialId} target="_blank" rel="noopener noreferrer" referrerPolicy="no-referrer">{stop?'หยุดงาน':current.phoneLinked===false?'เชื่อมโทรศัพท์':'เริ่มงาน'}</a>:
        <p>เปิดหน้ารถนี้บนโทรศัพท์ Android ที่จะส่งตำแหน่ง</p>}
      <p className="text-muted-foreground">แชร์ตำแหน่งเมื่อกดเริ่มงาน และหยุดเมื่อกดหยุดงาน ยืนยันบนโทรศัพท์เครื่องนี้</p>
      {isAndroid&&showTrialInstall&&<details className="space-y-2"><summary className="cursor-pointer py-1 font-medium">ติดตั้งแอปครั้งแรก</summary>
        {current.apkAvailable?<Button type="button" disabled={download==='busy'} onClick={()=>void downloadApk()}>{download==='busy'?'กำลังดาวน์โหลด…':'ดาวน์โหลดแอป SmartCarConnect สำหรับ Android'}</Button>:<p>ยังไม่มีไฟล์ติดตั้งพร้อมดาวน์โหลดจากหน้ารถนี้</p>}
        {current.apkAvailable&&<p className="text-muted-foreground">ติดตั้งจากไฟล์นี้ครั้งแรก แล้วกลับมาที่หน้ารถเพื่อเริ่มงาน</p>}
        {download==='error'&&<p role="status">ดาวน์โหลดไม่สำเร็จ กรุณาตรวจสิทธิ์และลองใหม่</p>}
      </details>}
    </div>}
  </section>;
}
