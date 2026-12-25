import {PersonalPhonePilot} from './personal-device-enrollment';
import {B09PersonalDrivePanel,personalDriveEnabled} from './b09-personal-drive';
import {DriverInvitationOwner,driverLinksEnabled} from './driver-invitation-links';
import {OwnerVehicleLocation,OwnerVehicleLocationStatus} from './owner-vehicle-location';
import {OwnerPositionHistory} from './owner-position-history';
import {VehicleLocationTools} from './vehicle-location-tools';
import {InvitedDrivingVehicles,OwnerAndroidDownload} from './owner-android-download';
import {HomeShareCard,homeShareEnabled} from './home-share-card';
import {personalPhoneLink} from './personal-phone-link';
import {PendingCapturePanel,type CaptureTargetKind,type CaptureWork} from './pending-capture';
import {ActivityWorkspaceMenu} from './activity-workspace-menu';
import {FamilyPanel} from './family';
import {findExactOwnedVehicle,type VehicleTarget} from './canonical-vehicle-target';
import {VehicleConnections,PartnerWorkspace} from './partner-ecosystem';
import {OwnerIntakeInbox} from './partner-intake';
import {FleetWorkspace} from './fleet-workspace';
import {CompanyGrantedDrivingVehicles} from './company-access';
import {LifecycleHistory} from './lifecycle-history';
import {VehicleTransferPanel,ReceivedVehicleHistory} from './vehicle-transfer';
import {useContext,useEffect,useRef,useState,type ReactNode} from 'react';
import {NotificationPanel} from './notifications';
import {Bell,CarFront,Plus,Archive,Pencil,RotateCcw,ArrowLeft,ChevronRight,Gauge,Fuel,Wallet,Wrench,CalendarCheck,FileCheck,ShieldCheck,ChartNoAxesCombined,Users,Link2} from 'lucide-react';
import {NavigationContext,useNavigationGuard,readWorkLocation,rememberWorkLocation,clearWorkLocation} from './navigation';
import {Button} from './components/ui/button';
import {clearOwnerDraft} from './owner-draft-recovery';
import {ScreenHeader,ScreenStatus} from './components/ui/screen';
import {VehicleOnboardingFields,normalizeVehicleYear} from './vehicle-onboarding-fields';
import {UsagePanel} from './usage';
import {ExpensePanel} from './expenses';
import {AnalyticsPanel} from './analytics';
import {ServicePanel} from './services';
import {MaintenancePanel} from './maintenance';
import type {CareContext} from './care-context';
import {VehicleSummary} from './vehicle-summary';
import {VehicleTimeline} from './vehicle-timeline';
import {SmartVehicleDashboard} from './smart-vehicle-dashboard';
import {CuratedOffers} from './curated-offers';
import type {GarageAccess} from './identity';
const ownerLiveLocation=(import.meta.env.VITE_SCC_PERSONAL_GPS_PILOT_ENABLED==='true'||import.meta.env.VITE_SCC_OWNER_VEHICLE_LOCATION_ENABLED==='true'||import.meta.env.VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true');
type Details={nickname:string;make:string;model:string;variant:string;engine:string;transmission:string;drivetrain:string;makeId:string;modelId:string;variantId:string;vehicleType:string;modelYear:string};
type Vehicle={id:string;periodId:string;status:'ACTIVE'|'ARCHIVED';nickname:string|null;make:string|null;model:string|null;variant:string|null;engine:string|null;transmission?:string|null;drivetrain?:string|null;makeId?:string|null;modelId?:string|null;variantId?:string|null;catalogMake?:string|null;catalogModel?:string|null;catalogVariant?:string|null;vehicleType:string|null;modelYear:number|null};
type Catalog={makes:{id:string;name:string}[];models:{id:string;makeId:string;name:string}[];variants:{id:string;modelId:string;code:string;market:string;yearFrom:number|null;yearTo:number|null;engine:string|null;transmission:string|null;drivetrain:string|null}[]};
type Snapshot={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:Vehicle[];catalog?:Catalog;privateAvailable?:boolean};
const empty:Details={nickname:'',make:'',model:'',variant:'',engine:'',transmission:'',drivetrain:'',makeId:'',modelId:'',variantId:'',vehicleType:'',modelYear:''};
const noCatalog:Catalog={makes:[],models:[],variants:[]};
const PERSONAL_NOTICES=import.meta.env.VITE_SCC_A07_IN_APP_ENABLED==='true';
const workMenu=[{id:'notifications',label:'แจ้งเตือน',Icon:Bell},{id:'odometer',label:'เลขไมล์',Icon:Gauge},{id:'energy',label:'เติมน้ำมัน / ชาร์จไฟ',Icon:Fuel},{id:'expense',label:'ค่าใช้จ่าย',Icon:Wallet},{id:'analytics',label:'วิเคราะห์ค่าใช้จ่าย',Icon:ChartNoAxesCombined},{id:'service',label:'ซ่อมบำรุง',Icon:Wrench},{id:'plan',label:'แผนดูแลรถ',Icon:CalendarCheck},{id:'tax',label:'ภาษีและ พ.ร.บ.',Icon:FileCheck},{id:'insurance',label:'ประกันภัย',Icon:ShieldCheck},{id:'details',label:'ข้อมูลรถ',Icon:CarFront},{id:'products',label:'สินค้าและอะไหล่',Icon:Wrench},{id:'timeline',label:'ประวัติรถทั้งหมด',Icon:CalendarCheck},{id:'received',label:'ประวัติที่ได้รับ',Icon:FileCheck},{id:'drivers',label:'คนขับและสิทธิ์',Icon:Users},{id:'connections',label:'ผู้ที่เชื่อมโยงกับรถ',Icon:ShieldCheck}] as const;
type Work=typeof workMenu[number]['id'];
type MorePage='menu'|'history'|'transfer'|'fleet'|'partner'|'intake'|'archive'|'legacy-sharing'|'personal-drive'|'invitations';
const knownFuel=(v:Vehicle)=>{const engine=v.engine??'';return /(?:ดีเซล|\bdiesel\b)/i.test(engine)?'ดีเซล':/(?:เบนซิน|\bgasoline\b|\bpetrol\b)/i.test(engine)?'เบนซิน':null;};
const carTitle=(v:Vehicle)=>[v.catalogMake??v.make,v.catalogModel??v.model].filter(Boolean).join(' ')||v.nickname||'รถของฉัน';
export type GarageWorkRequest={id:number;work:Work;target?:VehicleTarget};
export function GaragePanel({access,moreMode=false,drivingInvitations=false,pendingInvitations=0,onScopesChanged,onExitMore,onOpenProfile,onOpenCare,guideWork,onGuideWorkHandled,listHeader}:{access:GarageAccess;moreMode?:boolean;drivingInvitations?:boolean;pendingInvitations?:number;onScopesChanged?:()=>void;onExitMore?:()=>void;onOpenProfile?:()=>void;onOpenCare?:(context:CareContext)=>void;guideWork?:GarageWorkRequest|null;onGuideWorkHandled?:()=>void;listHeader?:(action?:ReactNode)=>ReactNode}){
 const [captureReview,setCaptureReview]=useState(false),[morePage,setMorePage]=useState<MorePage|null>(moreMode?'menu':null);
 const [expenseRevision,setExpenseRevision]=useState(0),[serviceRevision,setServiceRevision]=useState(0),[usageRevision,setUsageRevision]=useState(0);
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null),[message,setMessage]=useState(''),[busy,setBusy]=useState(false),[blocking,setBlocking]=useState(false),[form,setForm]=useState<{id:string;editing:boolean;details:Details}|null>(null),[retry,setRetry]=useState(0),[privateForm,setPrivateForm]=useState<{id:string;registration:string;vin:string}|null>(null);
 const [chosen,setChosen]=useState<string|null>(null),[work,setWork]=useState<Work|null>(null),[pendingGuideWork,setPendingGuideWork]=useState<Work|null>(null);
 const handledGuideRequest=useRef(0);
 // One optional next action after a confirmed first creation; never persisted.
 const [locationCard,setLocationCard]=useState<string|null>(null);
 const [firstCreated,setFirstCreated]=useState<{id:string;periodId:string}|null>(null);
 const {canLeave}=useContext(NavigationContext);
 const [latestActualKm,setLatestActualKm]=useState<number|null>(null);
 // A cancellable list read cannot lose an unsaved record. Keep all writes and private operations guarded.
 useNavigationGuard(blocking||!!form||!!privateForm);
 const scrollTop=()=>window.scrollTo(0,0);
 function openMore(page:MorePage|null){if(canLeave()){if(page===null&&onExitMore){onExitMore();return;}setMorePage(page);scrollTop();}}
 const current=useRef(0),request=useRef<AbortController|null>(null),pending=useRef(false);
 async function call(action:string,id?:string,details?:unknown){
  const seq=++current.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;setBusy(true);setBlocking(action!=='list');setMessage('');pending.current=true;
  try{
   const r=await fetch(action==='list'?'/api/garage':'/api/garage/vehicles/'+action,{method:action==='list'?'GET':'POST',headers:{Authorization:'Bearer '+access.token,...(action==='list'?{}:{'Content-Type':'application/json'})},body:action==='list'?undefined:JSON.stringify({vehicleId:id,details:details??null}),cache:'no-store',signal:ctrl.signal});
   if(seq!==current.current)return false;
   if(!r.ok){if(r.status===401||r.status===403){clearOwnerDraft();setSnapshot(null);}throw Error(r.status===400?'ตรวจสอบข้อมูลรถอีกครั้ง':'ไม่สามารถเข้าถึงโรงรถได้ กรุณาตรวจสอบการเชื่อมต่อ');}
   const data=await r.json() as Snapshot;if(seq!==current.current)return false;
   if(data.status!=='ready'||!Array.isArray(data.vehicles))throw Error('ข้อมูลโรงรถไม่พร้อม');
   if(action==='list'){
    const remembered=moreMode?null:readWorkLocation(access.accountId);
    const match=remembered&&data.vehicles.find(v=>v.id===remembered.vehicleId&&v.periodId===remembered.periodId&&v.id===data.selectedVehicleId&&v.status==='ACTIVE');
    if(match&&remembered&&(remembered.work===null||workMenu.some(w=>w.id===remembered.work&&(w.id!=='notifications'||PERSONAL_NOTICES)))){setChosen(match.id);setWork(remembered.work as Work|null);}
    else{clearOwnerDraft();clearWorkLocation();setChosen(null);setWork(null);}
   }
   if(action==='create'&&snapshot?.vehicles.length===0){const created=data.vehicles.find(v=>v.id===id&&v.status==='ACTIVE'&&v.id===data.selectedVehicleId&&!!v.periodId);if(created)setFirstCreated({id:created.id,periodId:created.periodId});}
   setSnapshot(data);return true;
  }catch(e){if(seq===current.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถตรวจสอบผล กรุณาลองใหม่');return false;}
  finally{if(seq===current.current){pending.current=false;setBusy(false);setBlocking(false);}}
 }
 useEffect(()=>{setSnapshot(null);setPrivateForm(null);void call('list');return()=>{++current.current;request.current?.abort();pending.current=false;};},[access.token,retry]);
 const create=()=>{setFirstCreated(null);setForm({id:crypto.randomUUID(),editing:false,details:{...empty}});};
 function edit(v:Vehicle){setForm({id:v.id,editing:true,details:{nickname:v.nickname??'',make:v.make??'',model:v.model??'',variant:v.variant??'',engine:v.engine??'',transmission:v.transmission??'',drivetrain:v.drivetrain??'',makeId:v.makeId??'',modelId:v.modelId??'',variantId:v.variantId??'',vehicleType:v.vehicleType??'',modelYear:v.modelYear?.toString()??''}});}
 async function save(e:React.FormEvent){e.preventDefault();if(!form||pending.current)return;if(!navigator.onLine){setMessage('ออฟไลน์ กรุณาเชื่อมต่ออินเทอร์เน็ตแล้วกดบันทึกอีกครั้ง ข้อมูลที่กรอกยังอยู่');return;}const {details}=form;
  if(![details.nickname,details.make,details.model,details.makeId].some(v=>v.trim())){setMessage('ระบุชื่อรถ ยี่ห้อ หรือรุ่น อย่างน้อยหนึ่งรายการ');return;}
  const y=normalizeVehicleYear(details.modelYear);if(y&&!/^[0-9]{4}$/.test(y)){setMessage('ระบุปี ค.ศ. เป็นตัวเลขสี่หลัก');return;}
  const payload={...details,makeId:details.makeId||null,modelId:details.modelId||null,variantId:details.variantId||null,vehicleType:details.vehicleType||null,modelYear:y?Number(y):null};
  if(await call(form.editing?'edit':'create',form.id,payload))setForm(null);
 }
 async function privateCall(action:'read'|'write',id:string,details?:{registration:string;vin:string}){
  if(pending.current)return;if(!navigator.onLine){setMessage(action==='write'?'ออฟไลน์ กรุณาเชื่อมต่ออินเทอร์เน็ตแล้วกดบันทึกอีกครั้ง ข้อมูลที่กรอกยังอยู่':'ออฟไลน์ กรุณาเชื่อมต่ออินเทอร์เน็ตแล้วเปิดข้อมูลส่วนตัวอีกครั้ง');return;}
  const seq=++current.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;pending.current=true;setBusy(true);setBlocking(true);setMessage('');
  try{
   const r=await fetch('/api/garage/identifiers/'+action,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId:id,details:details??null}),cache:'no-store',signal:ctrl.signal});
   if(seq!==current.current)return;
   if(!r.ok){if(r.status===401||r.status===403){setPrivateForm(null);setSnapshot(null);}throw Error(r.status===400?'ตรวจสอบทะเบียนรถหรือเลขตัวถังอีกครั้ง':'ยังไม่สามารถเข้าถึงข้อมูลส่วนตัวของรถ');}
   const j=await r.json();if(seq!==current.current)return;
   if(j.status!=='ready'||![j.registration,j.vin].every(v=>v===null||typeof v==='string'))throw Error('ข้อมูลส่วนตัวไม่พร้อม');
   if(action==='read')setPrivateForm({id,registration:j.registration??'',vin:j.vin??''});
   else{setPrivateForm(null);setMessage('บันทึกข้อมูลส่วนตัวแล้ว');}
  }catch(e){if(seq===current.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถตรวจสอบผล กรุณาลองใหม่');}
  finally{if(seq===current.current){pending.current=false;setBusy(false);setBlocking(false);}}
 }
 const selected=snapshot?.vehicles.find(v=>v.id===chosen&&v.id===snapshot.selectedVehicleId&&v.status==='ACTIVE');
 useEffect(()=>{
  if(!guideWork||handledGuideRequest.current===guideWork.id||!snapshot||busy||pending.current||moreMode||morePage!==null)return;
  handledGuideRequest.current=guideWork.id;
  const active=guideWork.target?findExactOwnedVehicle(snapshot.vehicles,guideWork.target):snapshot.vehicles.find(v=>v.id===snapshot.selectedVehicleId&&v.status==='ACTIVE');
  if(active)void choose(active,guideWork.work);else if(!guideWork.target)setPendingGuideWork(guideWork.work);
  onGuideWorkHandled?.();
 },[guideWork?.id,snapshot?.selectedVehicleId,busy,moreMode,morePage]);
 useEffect(()=>{setLatestActualKm(null);if(!selected||work||!navigator.onLine)return;const c=new AbortController();const vehicleId=selected.id,periodId=selected.periodId;void (async()=>{try{const r=await fetch('/api/usage/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list'}}),cache:'no-store',signal:c.signal});if(!r.ok)return;const d=await r.json(),km=d.latestActual?.valueKm;if(!c.signal.aborted&&d.status==='ready'&&d.vehicleId===vehicleId&&d.periodId===periodId&&typeof km==='number'&&Number.isFinite(km)&&km>=0)setLatestActualKm(km);}catch{/* Unknown is not zero. */}})();return()=>c.abort();},[access.token,selected?.id,selected?.periodId,work,usageRevision,expenseRevision]);
 function remember(v:Vehicle,w:Work|null){rememberWorkLocation({accountId:access.accountId,vehicleId:v.id,periodId:v.periodId,work:w});}
 async function choose(v:Vehicle,w?:Work|null){if(!canLeave()||pending.current)return false;if(!snapshot?.vehicles.some(x=>x.id===v.id&&x.periodId===v.periodId&&x.status==='ACTIVE'))return false;if(snapshot.selectedVehicleId!==v.id&&!await call('select',v.id))return false;setLocationCard(null);const destination=w===undefined?(pendingGuideWork??null):w;setFirstCreated(null);remember(v,destination);setChosen(v.id);setWork(destination);setPendingGuideWork(null);scrollTop();return true;}
 function back(){if(!canLeave())return;if(captureReview){return;}if(work&&selected){remember(selected,null);setWork(null);}else{clearWorkLocation();setChosen(null);}scrollTop();}
 const catalog=snapshot?.catalog??noCatalog;
 const inputClass='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm text-foreground';
 function renderOwnedCard(id:string){
  const v=snapshot?.vehicles.find(x=>x.id===id&&x.status==='ACTIVE');
  if(!v)return null;
  const garageId=snapshot?.garageId;
  const header=(control:ReactNode)=><div className="flex min-h-11 min-w-0 items-center gap-1">
    <button type="button" disabled={busy} aria-label={'เลือกรถ '+carTitle(v)} onClick={()=>void choose(v)}
     className="flex min-h-11 min-w-0 flex-1 items-center gap-1.5 rounded-lg text-left after:absolute after:inset-0 after:rounded-2xl after:content-[''] focus-visible:outline-2 focus-visible:outline-offset-2">
     <span role="heading" aria-level={2} className="min-w-0 flex-1 truncate text-base font-semibold sm:text-lg">{carTitle(v)}</span>
     {(v.modelYear||knownFuel(v))&&<span className="hidden shrink-0 text-xs text-muted-foreground sm:inline">{[v.modelYear,knownFuel(v)].filter(Boolean).join(' · ')}</span>}
     <ChevronRight aria-hidden="true" className="shrink-0 text-action-ink" size={15}/>
    </button>
    {garageId&&homeShareEnabled()&&<HomeShareCard key={access.accountId+':'+v.id+':'+v.periodId}
     vehicleName={carTitle(v)} token={access.token} accountId={access.accountId}
     scope={{kind:'PERSONAL',vehicleId:v.id,periodId:v.periodId,scopeId:garageId}}
     offlineStopLink={personalPhoneLink({kind:'PERSONAL',vehicleId:v.id,periodId:v.periodId,scopeId:garageId},'stop')}
     download={<OwnerAndroidDownload onDemand token={access.token} scope={{kind:'PERSONAL',vehicleId:v.id,periodId:v.periodId,scopeId:garageId}}/>}/>}
    {control}</div>;
  return <article key={v.id+':'+v.periodId} className="relative rounded-2xl border border-border bg-surface px-3 pb-2.5 pt-1.5">
   {ownerLiveLocation&&garageId?<OwnerVehicleLocation key={access.accountId+':overview:'+v.id+':'+v.periodId}
    token={access.token} accountId={access.accountId} scope={{kind:'PERSONAL',scopeId:garageId,vehicleId:v.id,periodId:v.periodId}}
    compact={{vehicleName:carTitle(v),open:locationCard===v.periodId,onToggle:()=>setLocationCard(current=>current===v.periodId?null:v.periodId),header}}/>:header(null)}
   <VehicleSummary access={access} vehicleId={v.id} periodId={v.periodId}/>
  </article>;
 }
 return <section aria-label="โรงรถส่วนตัว" data-vehicle-detail={selected?true:undefined} className="space-y-4">
  {selected&&!form&&!privateForm&&<ScreenHeader title={carTitle(selected)} backLabel={captureReview?'ใช้ปุ่มกลับรายการรอบันทึกด้านล่าง':work?'กลับเมนูรถ':'กลับรายการรถ'} disabled={captureReview} onBack={back} action={!work&&!captureReview?<Button type="button" variant="secondary" className="shrink-0 gap-1.5 px-3" disabled={busy} onClick={()=>{if(canLeave()){remember(selected,"connections");setWork("connections");scrollTop();}}}><Link2 size={17} aria-hidden="true"/> เชื่อมโยงรถ</Button>:undefined}/>}
  {message&&<ScreenStatus>{message}</ScreenStatus>}
  {!snapshot&&!selected&&!form&&!privateForm&&!moreMode&&listHeader?.()}
  {!snapshot&&<><ScreenStatus tone={busy?'loading':'error'}>{busy?'กำลังตรวจสอบโรงรถ':'ยังไม่สามารถโหลดโรงรถ'}</ScreenStatus><Button disabled={busy} onClick={()=>setRetry(v=>v+1)}>ตรวจสอบอีกครั้ง</Button></>}
  {snapshot&&privateForm&&<form onSubmit={e=>{e.preventDefault();void privateCall('write',privateForm.id,{registration:privateForm.registration,vin:privateForm.vin});}} className="space-y-3"><h3 className="font-semibold">ข้อมูลส่วนตัวของรถ</h3><p className="text-xs text-muted-foreground">ไม่บังคับ ข้อมูลทะเบียนและเลขตัวถังจัดเก็บแบบเข้ารหัส ไม่แสดงในรายการรถ</p>
   <label className="block space-y-1"><span className="text-sm">ทะเบียนรถ</span><input className={inputClass} autoComplete="off" maxLength={60} disabled={busy} value={privateForm.registration} onChange={e=>setPrivateForm(f=>f?{...f,registration:e.target.value}:null)}/></label>
   <label className="block space-y-1"><span className="text-sm">เลขตัวถัง / VIN</span><input className={inputClass} autoComplete="off" maxLength={32} disabled={busy} value={privateForm.vin} onChange={e=>setPrivateForm(f=>f?{...f,vin:e.target.value}:null)}/></label>
   <Button type="submit" className="w-full" disabled={busy}>บันทึกข้อมูลส่วนตัว</Button><Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>setPrivateForm(null)}>ปิดข้อมูลส่วนตัว</Button>
  </form>}
  {snapshot&&form&&!privateForm&&<form onSubmit={save} className="space-y-3"><h3 className="font-semibold">{form.editing?'แก้ไขข้อมูลรถ':'เพิ่มรถยนต์'}</h3><p className="text-xs text-muted-foreground">ระบุข้อมูลที่ทราบก่อน ข้อมูลที่กรอกเองยังไม่ใช่ข้อมูลสเปกที่ผ่านการยืนยัน</p>
   <VehicleOnboardingFields key={form.id} details={form.details} catalog={catalog} editing={form.editing} disabled={busy} onChange={details=>setForm(f=>f?{...f,details}:null)}/>
   <Button className="w-full" type="submit" disabled={busy}>บันทึกข้อมูลรถ</Button><Button className="w-full bg-surface text-action-ink ring-1 ring-action-ink" type="button" disabled={busy} onClick={()=>setForm(null)}>ยกเลิก</Button>
  </form>}
  {snapshot&&!selected&&!form&&!privateForm&&morePage===null&&<>
   {(()=>{
     const personal=snapshot.vehicles.filter(v=>v.status==='ACTIVE');
     return <div className="space-y-4">
      <InvitedDrivingVehicles key={access.accountId+':assigned-vehicles'} token={access.token} accountId={access.accountId}/>
      <CompanyGrantedDrivingVehicles key={access.accountId+':company-granted-vehicles'} access={access}/>
      {listHeader?listHeader(personal.length>0?<Button disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button>:undefined):<div className="flex items-center justify-between gap-3"><h1 className="text-2xl font-bold">รถส่วนตัว</h1>{personal.length>0&&<Button disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button>}</div>}
      {personal.length===0&&<div className="rounded-2xl bg-accent p-5 space-y-3"><CarFront size={36} className="text-action-ink"/><h3 className="font-semibold">ยังไม่มีรถส่วนตัวของคุณ</h3><p className="text-sm text-muted-foreground">เพิ่มรถด้วยข้อมูลที่คุณทราบ ไม่ต้องกรอกทะเบียนหรือเลขตัวถัง หากไม่พบรุ่นรถสามารถกรอกเองได้</p><Button className="w-full" disabled={busy} onClick={create}><Plus size={17}/> เพิ่มรถ</Button><p className="text-xs text-muted-foreground">หรือสำรวจเมนูเพิ่มเติมและบันทึกลิงก์สินค้าก่อนได้</p></div>}
      {firstCreated&&personal.length===1&&personal[0].id===firstCreated.id&&personal[0].periodId===firstCreated.periodId&&snapshot.selectedVehicleId===firstCreated.id&&<section aria-label="เริ่มใช้งานรถคันแรก" className="space-y-3 rounded-2xl border border-border bg-accent p-4"><h3 className="font-semibold">เพิ่มรถคันแรกแล้ว</h3><p className="text-sm">เริ่มบันทึกข้อมูลจริงที่คุณมี หรือกลับมาใช้งานภายหลังก็ได้</p><div className="grid grid-cols-1 gap-2 sm:grid-cols-2"><Button type="button" disabled={busy} onClick={()=>void choose(personal[0],'odometer')}><Gauge size={18}/> เริ่มบันทึกเลขไมล์</Button><Button type="button" disabled={busy} onClick={()=>void choose(personal[0],'expense')} className="bg-surface text-action-ink ring-1 ring-border"><Wallet size={18}/> เริ่มบันทึกค่าใช้จ่าย</Button></div><button type="button" className="min-h-11 text-sm text-action-ink underline" onClick={()=>setFirstCreated(null)}>ไว้ภายหลัง</button></section>}
      {personalDriveEnabled&&<B09PersonalDrivePanel key={access.accountId+':guest-home'} access={access} onOpenInbox={()=>openMore('personal-drive')}/>}
      {personal.map(v=>renderOwnedCard(v.id))}
     </div>;

   })()}
  </>}
  {snapshot&&!selected&&!form&&!privateForm&&morePage!==null&&<section aria-label="เมนูเพิ่มเติม" className="space-y-4">
   <ScreenHeader title="จัดการ" backLabel={morePage==='menu'?'กลับรายการรถ':'กลับเมนูเพิ่มเติม'} onBack={()=>openMore(morePage==='menu'?null:'menu')}/>
   {morePage==='menu'&&<div className="space-y-5">
    {([{title:'บริษัทและสถานบริการ',items:[{id:'fleet',label:'เพิ่มหรือจัดการบริษัท / หน่วยงาน'},{id:'partner',label:'เพิ่มหรือจัดการสถานบริการ'},{id:'intake',label:'รับข้อมูลรถจากสถานบริการ'}]},{title:'การจัดการรถ',items:[...(drivingInvitations?[{id:'invitations',label:'คำเชิญและสิทธิ์ขับรถ'+(pendingInvitations?' ('+pendingInvitations+')':'')}]:[]),{id:'history',label:'ประวัติการครอบครอง'},{id:'transfer',label:'ส่งต่อรถ / รับรถ'},{id:'legacy-sharing',label:'สิทธิ์แชร์รถเดิม'},...(personalDriveEnabled?[{id:'personal-drive',label:'คำเชิญขับรถ'}]:[]),...(snapshot.vehicles.some(v=>v.status==='ARCHIVED')?[{id:'archive',label:'รถที่เก็บเข้าคลัง'}]:[])]}] as {title:string;items:{id:MorePage;label:string}[] }[]).map(group=><section key={group.title} aria-label={group.title} className="space-y-2"><h2 className="px-1 text-sm font-semibold text-muted-foreground">{group.title}</h2><div className="divide-y divide-border rounded-2xl border border-border bg-surface">{group.items.map(item=><button key={item.id} type="button" onClick={()=>openMore(item.id)} className="flex w-full items-center gap-3 px-4 py-3 text-left text-sm font-medium text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2"><span className="min-w-0 flex-1">{item.label}</span><ChevronRight size={17} className="shrink-0"/></button>)}</div></section>)}
    {onOpenProfile&&<section aria-label="บัญชีและการตั้งค่า" className="space-y-2"><h2 className="px-1 text-sm font-semibold text-muted-foreground">บัญชีและการตั้งค่า</h2><div className="rounded-2xl border border-border bg-surface"><button type="button" onClick={()=>{if(canLeave())onOpenProfile();}} className="flex w-full items-center gap-3 px-4 py-3 text-left text-sm font-medium text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2"><span className="min-w-0 flex-1">โปรไฟล์และบัญชีของฉัน</span><ChevronRight size={17} className="shrink-0"/></button></div></section>}
   </div>}
   {morePage==='history'&&<LifecycleHistory key={access.accountId} access={access}/>}
   {morePage==='transfer'&&<VehicleTransferPanel key={access.accountId} access={access} owned={snapshot.vehicles.filter(v=>v.status==='ACTIVE').map(v=>({id:v.id,periodId:v.periodId,title:carTitle(v)}))} onTransferred={()=>{clearWorkLocation();setChosen(null);setWork(null);setRetry(n=>n+1);}}/>}
   {morePage==='legacy-sharing'&&<FamilyPanel access={access} owned={snapshot.vehicles.filter(v=>v.status==='ACTIVE').map(v=>({id:v.id,title:carTitle(v)}))} renderPersonal={()=>null} renderOwnedCard={()=>null} onAddVehicle={create} legacyOnly/>}
   {morePage==='personal-drive'&&personalDriveEnabled&&<B09PersonalDrivePanel key={access.accountId} access={access}/>}
   {morePage==='invitations'&&<FleetWorkspace key={access.accountId+':invitations'} access={access} invitationOnly onScopesChanged={onScopesChanged}/>}
   {morePage==='fleet'&&<FleetWorkspace key={access.accountId} access={access}/>}
   {morePage==='partner'&&<PartnerWorkspace key={access.accountId} access={access}/>}
   {morePage==='intake'&&<OwnerIntakeInbox key={access.accountId} access={access} owned={snapshot.vehicles.filter(v=>v.status==='ACTIVE').map(v=>({id:v.id,title:carTitle(v)}))} onClaimed={()=>{clearWorkLocation();setChosen(null);setWork(null);setRetry(n=>n+1);}}/>}
   {morePage==='archive'&&<><h2 className="font-semibold">รถที่เก็บเข้าคลัง</h2>{snapshot.vehicles.filter(v=>v.status==='ARCHIVED').map(v=><article key={v.id} className="rounded-xl border border-border bg-surface p-4"><h3 className="font-semibold">{carTitle(v)}</h3><Button disabled={busy} onClick={()=>void call('restore',v.id)}><RotateCcw size={16}/> นำกลับมาใช้</Button></article>)}{!snapshot.vehicles.some(v=>v.status==='ARCHIVED')&&<p className="text-sm text-muted-foreground">ไม่มีรถที่เก็บเข้าคลัง</p>}</>}
  </section>}
  {selected&&!form&&!privateForm&&<div key={selected.id} className="space-y-3">
   <PendingCapturePanel key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id} activity={work&&(['odometer','energy','expense','service','tax','insurance'] as string[]).includes(work)?work as CaptureWork:null} onReviewChange={setCaptureReview} renderEntry={(w,saved)=>{
    const props={access,vehicleId:selected.id,vehicleName:selected.nickname||carTitle(selected),captureEntry:true};
    const notify=(kind:CaptureTargetKind,id?:string)=>{if(id)saved(kind,id);};
    if(w==='odometer'||w==='energy')return <UsagePanel mode={w} refreshRevision={usageRevision} onSaved={(id,kind)=>{setExpenseRevision(n=>n+1);if(kind)notify(kind,id);}} {...props}/>;
    if(w==='expense')return <ExpensePanel refreshRevision={expenseRevision} onSaved={id=>{setServiceRevision(n=>n+1);notify('expense',id);}} {...props}/>;
    if(w==='service')return <ServicePanel refreshRevision={serviceRevision} onSaved={id=>{setExpenseRevision(n=>n+1);setUsageRevision(n=>n+1);notify('service',id);}} {...props}/>;
    return <MaintenancePanel mode={w} refreshRevision={usageRevision+expenseRevision} onSaved={id=>{setExpenseRevision(n=>n+1);notify('compliance',id);}} {...props}/>;
   }}/>
   {!captureReview&&<>
   {!work&&snapshot?.garageId&&<VehicleLocationTools>
   <OwnerPositionHistory showLatest={!ownerLiveLocation} key={access.accountId+':history:'+selected.id+':'+selected.periodId} token={access.token} scope={{kind:'PERSONAL',scopeId:snapshot.garageId,vehicleId:selected.id,periodId:selected.periodId}}/>
   {!homeShareEnabled()&&<OwnerAndroidDownload key={access.accountId+':apk:'+selected.id+':'+selected.periodId} token={access.token} scope={{kind:'PERSONAL',scopeId:snapshot.garageId,vehicleId:selected.id,periodId:selected.periodId}}/>}
   {ownerLiveLocation?<OwnerVehicleLocation hideShareControls={homeShareEnabled()} pilot={import.meta.env.VITE_SCC_PERSONAL_GPS_PILOT_ENABLED==='true'} key={access.accountId+':'+selected.id+':'+selected.periodId} token={access.token} accountId={access.accountId} scope={{kind:'PERSONAL',scopeId:snapshot.garageId,vehicleId:selected.id,periodId:selected.periodId}}/>:(import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED==='true'?null:<OwnerVehicleLocationStatus/>)}
   {!(import.meta.env.VITE_SCC_OWNER_VEHICLE_LOCATION_ENABLED==='true'||import.meta.env.VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true')&&<PersonalPhonePilot key={access.accountId+':'+selected.id+':'+selected.periodId} token={access.token} accountId={access.accountId} scope={{kind:'PERSONAL',scopeId:snapshot.garageId,vehicleId:selected.id,periodId:selected.periodId}}/>}
   </VehicleLocationTools>}
   {!work&&<SmartVehicleDashboard key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id} periodId={selected.periodId} onSelect={id=>{if(canLeave()){remember(selected,id);setWork(id);scrollTop();}}}/>}
   {!work&&<ActivityWorkspaceMenu actions={workMenu.filter(w=>w.id!=='connections'&&(w.id!=='notifications'||PERSONAL_NOTICES)&&(w.id!=='drivers'||driverLinksEnabled||personalDriveEnabled))} latestActualKm={latestActualKm} onSelect={id=>{if(canLeave()){remember(selected,id);setWork(id);scrollTop();}}}/>}

   {(work==='odometer'||work==='energy')&&<UsagePanel key={work} ownedPeriodId={selected.periodId} mode={work} refreshRevision={usageRevision} onSaved={()=>setExpenseRevision(n=>n+1)} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {work==='analytics'&&<AnalyticsPanel key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {work==='expense'&&<ExpensePanel ownedPeriodId={selected.periodId} onSaved={()=>setServiceRevision(n=>n+1)} refreshRevision={expenseRevision} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {work==='service'&&<ServicePanel refreshRevision={serviceRevision} onSaved={()=>{setExpenseRevision(n=>n+1);setUsageRevision(n=>n+1);}} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
   {(work==='plan'||work==='tax'||work==='insurance')&&<MaintenancePanel key={work} ownedPeriodId={selected.periodId} onOpenCare={onOpenCare} mode={work} refreshRevision={usageRevision+expenseRevision} onSaved={()=>{setExpenseRevision(n=>n+1);if(work==="plan"){setUsageRevision(n=>n+1);setServiceRevision(n=>n+1);}}} access={access} vehicleId={selected.id} vehicleName={selected.nickname||carTitle(selected)}/>}
{work==='notifications'&&PERSONAL_NOTICES&&<NotificationPanel key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id} periodId={selected.periodId} vehicleName={carTitle(selected)}/>}
   {work==='connections'&&<VehicleConnections key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id}/>}
   {work==='drivers'&&<>
    {driverLinksEnabled&&<DriverInvitationOwner key={selected.id+":"+selected.periodId} access={access} vehicle={{vehicleId:selected.id,periodId:selected.periodId}}/>}{personalDriveEnabled&&snapshot?.garageId&&(!driverLinksEnabled?<B09PersonalDrivePanel key={access.accountId+':drive:'+selected.id+':'+selected.periodId} access={access} vehicle={{vehicleId:selected.id,periodId:selected.periodId,scopeId:snapshot.garageId}}/>:<details className="rounded-xl border border-border bg-surface p-3"><summary className="cursor-pointer text-sm font-medium">สิทธิ์และคำเชิญเดิม</summary><B09PersonalDrivePanel key={access.accountId+':drive:'+selected.id+':'+selected.periodId} access={access} vehicle={{vehicleId:selected.id,periodId:selected.periodId,scopeId:snapshot.garageId}}/></details>)}</>}
   {work==='timeline'&&<VehicleTimeline key={access.accountId+':'+selected.id+':'+selected.periodId} access={access} vehicleId={selected.id} periodId={selected.periodId} onSelect={id=>{if(canLeave()){remember(selected,id);setWork(id);scrollTop();}}}/>}
   {work==='received'&&<ReceivedVehicleHistory key={selected.id+':'+selected.periodId} access={access} vehicleId={selected.id}/>}
   {work==='products'&&<CuratedOffers key={selected.id} access={access} vehicleId={selected.id}/>}
   {work==='details'&&<section aria-label="ข้อมูลรถ" className="rounded-2xl border border-border bg-surface p-4 space-y-3"><h2 className="text-lg font-semibold">ข้อมูลรถ</h2><p className="text-sm">{[selected.nickname,selected.catalogMake??selected.make,selected.catalogModel??selected.model,selected.modelYear,selected.catalogVariant??selected.variant,selected.engine,selected.transmission,selected.drivetrain].filter(Boolean).join(' · ')}</p><Button className="w-full" disabled={busy} onClick={()=>edit(selected)}><Pencil size={17}/> แก้ไข</Button><Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||!snapshot?.privateAvailable} onClick={()=>void privateCall('read',selected.id)}>ข้อมูลส่วนตัว</Button>{!snapshot?.privateAvailable&&<p className="text-xs text-muted-foreground">ทะเบียนรถและ VIN ยังไม่เปิดจนกว่าระบบเข้ารหัสจะพร้อม</p>}<Button variant="destructive" className="w-full" disabled={busy} onClick={()=>{if(window.confirm('เก็บรถเข้าคลังโดยไม่ลบประวัติ?'))void call('archive',selected.id).then(ok=>{if(ok){clearWorkLocation();setChosen(null);setWork(null);}});}}><Archive size={16}/> เก็บเข้าคลัง</Button></section>}
   </>}
  </div>}
 </section>;
}
