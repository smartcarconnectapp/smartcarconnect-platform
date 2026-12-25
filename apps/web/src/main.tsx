import {EvidenceWorkQueue} from './evidence-work-queue';
import {AccountantInviteEntry} from './accountant-invitation';
import React,{useEffect,useState,useRef,useCallback} from 'react';
import {createRoot} from 'react-dom/client';
import {CarFront,ShieldCheck,WifiOff,RefreshCw,Home,ArrowLeft,Bookmark,Ellipsis,CircleHelp,Bell,Settings} from 'lucide-react';
import type {GuideAction} from './quick-guide';
import type {GarageWorkRequest} from './garage';
import {Button} from './components/ui/button';
import {ScreenHeader,ScreenStatus,SkipToContent} from './components/ui/screen';
import {IdentityPanel,type GarageAccess,type Phase} from './identity';
import {usePersonalPhoneEnrollmentReturn} from './personal-device-enrollment';
import {RouteLoading} from './route-loading';
import {useFrontOffice,FrontContextBar,frontInvitationAvailable,contextKey,type FrontContext} from './front-office';
import {clearSavedProductPending} from './saved-product-pending';
import type {CareContext} from './care-context';
import {AdminEntryShortcut,discoverWorkspaceRole,roleName,type Role} from './admin-access';
import {clearAdminReturn,clearWorkspaceChoice,personalChosen,choosePersonal,workspaceSession} from './admin-return';
import {NavigationContext,clearWorkLocation} from './navigation';
import {registerPwa} from './pwa';
import {hasOwnerDraft} from './owner-draft-recovery';
import {InstallApp} from './install-app';
import {B01Pairing,readB01PairSetup} from './b01-pairing';
import {StationaryInbox} from './stationary-alerts';
import {OwnerRoutePush} from './owner-route-push';
import {PushDefaults} from './push-defaults';
import {hasOwnerProviderShare} from './owner-provider-share-token';
import {hasProviderOwnerInvitation} from './provider-owner-invite-token';
import {DriverInvitationEntry} from './driver-invitation-links';
import './style.css';
const SavedProducts=React.lazy(()=>import('./saved-products').then(m=>({default:m.SavedProducts})));
const AdminWorkspace=React.lazy(()=>import('./admin-workspace').then(m=>({default:m.AdminWorkspace})));
const QuickGuide=React.lazy(()=>import('./quick-guide').then(m=>({default:m.QuickGuide})));
const MaintenanceMileageInbox=React.lazy(()=>import('./maintenance-mileage-inbox').then(m=>({default:m.MaintenanceMileageInbox})));
const RenewalNoticeInbox=React.lazy(()=>import('./renewal-notice').then(m=>({default:m.RenewalNoticeInbox})));
const OwnerProviderShareEntry=React.lazy(()=>import('./owner-provider-share').then(m=>({default:m.OwnerProviderShareEntry})));
const ProviderOwnerInvitationEntry=React.lazy(()=>import('./provider-owner-invitation').then(m=>({default:m.ProviderOwnerInvitationEntry})));
const FleetWorkspace=React.lazy(()=>import('./fleet-workspace').then(m=>({default:m.FleetWorkspace})));
const PartnerWorkspace=React.lazy(()=>import('./partner-ecosystem').then(m=>({default:m.PartnerWorkspace})));
const GaragePanel=React.lazy(()=>import('./garage').then(m=>({default:m.GaragePanel})));
const SupportCases=React.lazy(()=>import('./support-cases').then(m=>({default:m.SupportCases})));
type Status='checking'|'ready'|'unavailable'|'offline';
// Both ordinary and privileged accounts use the same verified login entry.
const adminPath=/^\/admin\/?$/.test(window.location.pathname);
// Only the dedicated share fragment is consumed; OAuth callback fragments remain untouched.
const shareFragment=window.location.hash.startsWith('#scc-share=')||window.location.hash==='#scc-share-error=1';
let initialShare='';let shareError=false;
if(!adminPath&&shareFragment){try{if(window.location.hash.startsWith('#scc-share='))initialShare=decodeURIComponent(window.location.hash.slice(11));else shareError=true;}catch{shareError=true;}history.replaceState(history.state,'',window.location.pathname+window.location.search);}

type Entry={session:string;state:'checking'|'personal'|'choice'|'error';role?:Role};
function App(){
 const [status,setStatus]=useState<Status>('checking'),[revision,setRevision]=useState(''),[waiting,setWaiting]=useState<ServiceWorker|null>(null),[attempt,setAttempt]=useState(0),[profileOpen,setProfileOpen]=useState(false),[savedOpen,setSavedOpen]=useState(shareFragment&&!adminPath),[moreOpen,setMoreOpen]=useState(false),[sharedUrl,setSharedUrl]=useState(initialShare),[sharedError,setSharedError]=useState(shareError);
 const [alertsOpen,setAlertsOpen]=useState(false);
 const [careContext,setCareContext]=useState<CareContext|null>(null);
 const [guideOpen,setGuideOpen]=useState(false),[installGuideSignal,setInstallGuideSignal]=useState(0),[guideWork,setGuideWork]=useState<GarageWorkRequest|null>(null);
 const guideRequestId=useRef(0);
 const [identityPhase,setIdentityPhase]=useState<Phase>('loading');
 const [ownerInvitePending,setOwnerInvitePending]=useState(hasProviderOwnerInvitation);
 const [ownerInviteOpened]=useState(hasProviderOwnerInvitation);
 const [providerShareOpened,setProviderShareOpened]=useState(hasOwnerProviderShare);
 const [providerShareSearch,setProviderShareSearch]=useState<{id:string;query:string}|null>(null);
 const [updateActive,setUpdateActive]=useState(false),[updateNotice,setUpdateNotice]=useState('');
 const updateRequested=useRef(false);
 const [alertHistoryTarget,setAlertHistoryTarget]=useState<HTMLDivElement|null>(null);
 const [garageAccess,setGarageAccess]=useState<GarageAccess|null>(null);
 const phoneEnrollmentStatus=usePersonalPhoneEnrollmentReturn(garageAccess?.accountId??null,garageAccess?.token??null);
 const [homeRevision,setHomeRevision]=useState(0),[navNotice,setNavNotice]=useState('');
 const screenKey=profileOpen?'profile':savedOpen?'saved':moreOpen?'more':alertsOpen?'alerts':'home';
 const lastScreen=useRef(screenKey);
 useEffect(()=>{if(lastScreen.current!==screenKey){lastScreen.current=screenKey;document.getElementById('main-content')?.focus({preventScroll:true});}},[screenKey]);
 const guards=useRef(new Set<()=>boolean>());
 const register=useCallback((check:()=>boolean)=>{guards.current.add(check);return()=>{guards.current.delete(check);};},[]);
 const canLeave=useCallback(()=>{if([...guards.current].some(check=>check())){setNavNotice('กรุณาบันทึก ตรวจสอบรายการเดิม หรือยกเลิกก่อนออกจากหน้านี้');return false;}setNavNotice('');return true;},[]);
 const navigate=(open:boolean,home=false)=>{if(!canLeave())return;setCareContext(null);setProfileOpen(open);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(false);setSharedUrl('');setSharedError(false);if(home){clearWorkLocation();setHomeRevision(n=>n+1);}window.scrollTo(0,0);};
 function runGuideAction(action:GuideAction){
  if(!canLeave())return false;
  setGuideOpen(false);
  if(action.type==='work'){
   if(garageAccess)front.choose({kind:'personal'});
   setGuideWork({id:++guideRequestId.current,work:action.work});setCareContext(null);setProfileOpen(false);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(false);window.scrollTo(0,0);return true;
  }
  if(action.type==='more'){
   clearWorkLocation();setHomeRevision(n=>n+1);setCareContext(null);setProfileOpen(false);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(true);window.scrollTo(0,0);return true;
  }
  if(action.type==='alerts'){
   openAlerts();return true;
  }
  if(action.type==='saved'){
   setCareContext(null);setProfileOpen(false);setMoreOpen(false);setAlertsOpen(false);setSavedOpen(true);window.scrollTo(0,0);return true;
  }
  if(action.type==='profile'||action.type==='help'){
   setCareContext(null);setProfileOpen(true);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(false);window.scrollTo(0,0);return true;
  }
  setCareContext(null);setProfileOpen(false);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(false);
  if(action.type==='home'){clearWorkLocation();setHomeRevision(n=>n+1);}
  if(action.type==='install')setInstallGuideSignal(n=>n+1);
  window.scrollTo(0,0);return true;
 }
 const [entry,setEntry]=useState<Entry|null>(null),[entryRetry,setEntryRetry]=useState(0),[personalOverride,setPersonalOverride]=useState<string|null>(null);
 // Stable session key avoids re-prompting during normal access-token rotation.
 const sessionKey=garageAccess?(workspaceSession(garageAccess)??garageAccess.accountId+':'+garageAccess.token):null;
 const activeEntry=entry&&entry.session===sessionKey?entry:null;
 const activeCare=garageAccess&&savedOpen&&careContext?.accountId===garageAccess.accountId?careContext:null;
 function openCare(context:CareContext){if(!garageAccess||context.accountId!==garageAccess.accountId||!canLeave())return;setCareContext(context);setProfileOpen(false);setMoreOpen(false);setAlertsOpen(false);setSavedOpen(true);window.scrollTo(0,0);}
 useEffect(()=>{clearAdminReturn();},[]);
 useEffect(()=>{
  if(adminPath||!garageAccess||!sessionKey)return;
  const access=garageAccess,key=sessionKey,ctrl=new AbortController();let active=true;
  setEntry({session:key,state:'checking'});
  const timer=setTimeout(()=>ctrl.abort(),15000);
  void discoverWorkspaceRole(access,ctrl.signal).then(role=>{if(active)setEntry({session:key,state:role&&!personalChosen(access)&&personalOverride!==key?'choice':'personal',...(role?{role}:{})});}).catch(()=>{if(active)setEntry({session:key,state:'error'});}).finally(()=>clearTimeout(timer));
  return()=>{active=false;clearTimeout(timer);ctrl.abort();};
 },[sessionKey,entryRetry]);
 function enterPersonal(){if(!garageAccess||!sessionKey||!canLeave())return;choosePersonal(garageAccess);setPersonalOverride(sessionKey);setEntry(e=>e&&e.session===sessionKey?{...e,state:'personal'}:{session:sessionKey,state:'personal'});}
 function enterAdmin(){if(!garageAccess||!activeEntry?.role||!canLeave())return;clearWorkspaceChoice();window.location.assign('/admin');}
 const selectWorkspace=!!garageAccess&&(!activeEntry||activeEntry.state==='checking'||activeEntry.state==='choice'||activeEntry.state==='error');
 const front=useFrontOffice(garageAccess,!adminPath&&!selectWorkspace);
 function switchFront(c:FrontContext){if(!canLeave())return;setProviderShareSearch(null);clearWorkLocation();setCareContext(null);setGuideWork(null);setHomeRevision(n=>n+1);front.choose(c);window.scrollTo(0,0);}
 function openManage(){if(!canLeave())return;clearWorkLocation();setHomeRevision(n=>n+1);setCareContext(null);setProfileOpen(false);setSavedOpen(false);setAlertsOpen(false);setMoreOpen(true);window.scrollTo(0,0);}
 function openAlerts(){if(!canLeave())return;setCareContext(null);setProfileOpen(false);setSavedOpen(false);setMoreOpen(false);setAlertsOpen(true);window.scrollTo(0,0);}
 useEffect(()=>{if(!garageAccess||selectWorkspace||adminPath)return;const handle=()=>{if(['#scc-route-alerts','#scc-renewal-alerts','#scc-speed-alerts','#scc-stop-alerts','#scc-routine-alerts','#scc-maintenance-alerts'].includes(location.hash))openAlerts();};window.addEventListener('hashchange',handle);handle();return()=>window.removeEventListener('hashchange',handle);},[garageAccess?.accountId,selectWorkspace]);
 const previousManage=useRef(false),previousAlerts=useRef(false);
 useEffect(()=>{if(previousManage.current&&!moreOpen)front.refresh();previousManage.current=moreOpen;},[moreOpen]);
 useEffect(()=>{if(previousAlerts.current&&!alertsOpen&&['#scc-route-alerts','#scc-renewal-alerts','#scc-speed-alerts','#scc-stop-alerts','#scc-routine-alerts','#scc-maintenance-alerts'].includes(location.hash))history.replaceState(history.state,'',location.pathname+location.search);previousAlerts.current=alertsOpen;},[alertsOpen]);
 const listHeader=(action?:React.ReactNode)=><FrontContextBar current={front.current} context={front.context} onChoose={switchFront} onRefresh={()=>{if(canLeave())front.refresh();}} action={action} onManage={openManage}/>;

 const priorAccount=useRef<string|null>(null);
 useEffect(()=>{if(garageAccess){if(priorAccount.current&&priorAccount.current!==garageAccess.accountId){clearSavedProductPending();setCareContext(null);setSharedUrl('');setSharedError(false);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(false);}priorAccount.current=garageAccess.accountId;}else if(identityPhase==='guest'&&priorAccount.current){clearSavedProductPending();setCareContext(null);priorAccount.current=null;setSharedUrl('');setSharedError(false);setAlertsOpen(false);setSavedOpen(false);setMoreOpen(false);}},[garageAccess?.accountId,identityPhase]);
 const resolving=identityPhase==='loading'||identityPhase==='verifying';
 // The waiting worker is shared across tabs, but each page owns its own drafts.
 const applyAllowed=useRef<()=>boolean>(()=>false);
 applyAllowed.current=()=>{
  if(!navigator.onLine||resolving||(!adminPath&&selectWorkspace)||(!garageAccess&&!!priorAccount.current&&identityPhase!=='guest')){
   setUpdateNotice('กรุณาเชื่อมต่อและรอให้ตรวจสอบบัญชีเสร็จก่อนอัปเดต');return false;
  }
  if(sharedUrl||sharedError){setUpdateNotice('กรุณาจัดการรายการที่แชร์ก่อนอัปเดต');return false;}
  if(hasOwnerDraft()||!canLeave()){setUpdateNotice('กรุณาบันทึกหรือยกเลิกรายการเดิมก่อนอัปเดต');return false;}
  setUpdateNotice('');return true;
 };
 useEffect(()=>registerPwa(worker=>{setWaiting(worker);},()=>{
  const requested=updateRequested.current;updateRequested.current=false;setWaiting(null);setUpdateActive(true);
  if(requested&&applyAllowed.current())window.location.reload();
 }),[]);
 function applyUpdate(){
  if(!applyAllowed.current())return;
  if(updateActive){window.location.reload();return;}
  if(waiting){updateRequested.current=true;waiting.postMessage({type:'ACTIVATE_UPDATE'});}
 }
 const updateBanner=(admin=false)=>(waiting||updateActive)?<section aria-label="เวอร์ชันแอป" className={admin?'rounded-xl border border-border bg-accent p-3 text-sm':'rounded-2xl border border-border bg-accent p-4'}><p className="font-semibold">มีเวอร์ชันใหม่พร้อมใช้งาน</p>{updateActive&&<p className="mt-1 text-sm">พร้อมเปิดเวอร์ชันใหม่ในหน้านี้เมื่อคุณสะดวก</p>}{updateNotice&&<p role="status" className="mt-1 text-sm">{updateNotice}</p>}<Button className="mt-3" onClick={applyUpdate}>อัปเดตแอป</Button></section>:null;
 useEffect(()=>{
  let current=true;const ctrl=new AbortController();
  const check=async()=>{if(!navigator.onLine){setStatus('offline');return;}setStatus('checking');const timer=setTimeout(()=>ctrl.abort(),15000);
   try{const r=await fetch('/api/health/ready',{cache:'no-store',signal:ctrl.signal});const j=await r.json();if(current&&!ctrl.signal.aborted&&navigator.onLine){setStatus(r.ok&&j.status==='ready'?'ready':'unavailable');setRevision(typeof j.revision==='string'?j.revision.slice(0,12):'');}}
   catch{if(current)setStatus(navigator.onLine?'unavailable':'offline');}finally{clearTimeout(timer);}
  };
  const online=()=>setAttempt(a=>a+1);const offline=()=>{ctrl.abort();setStatus('offline');};
  window.addEventListener('online',online);window.addEventListener('offline',offline);void check();
  return()=>{current=false;ctrl.abort();window.removeEventListener('online',online);window.removeEventListener('offline',offline);};
 },[attempt]);
 const copy={checking:'กำลังตรวจสอบการเชื่อมต่อ',ready:'เชื่อมต่อฐานข้อมูลแล้ว',unavailable:'ยังเชื่อมต่อระบบไม่ได้',offline:'ออฟไลน์ — เปิดหน้าจอที่บันทึกไว้'};
 if(adminPath)return <NavigationContext.Provider value={{register,canLeave,canReload:()=>applyAllowed.current()}}><div className="admin-shell scc-shell bg-background"><SkipToContent/>
 <header className="border-b border-border bg-surface"><div className="mx-auto flex max-w-7xl flex-wrap items-center justify-between gap-3 px-4 py-3 lg:px-7">
 <div className="scc-home-brand flex min-w-0 items-center gap-3"><div className="scc-home-brand-mark grid size-10 shrink-0 place-items-center rounded-xl bg-primary text-primary-foreground"><CarFront size={23}/></div><div className="min-w-0"><p className="text-sm font-bold tracking-tight sm:text-base">SmartCarConnect</p><p className="text-xs text-muted-foreground">จัดการแพลตฟอร์ม</p></div></div>
 <Button className="border border-border bg-surface px-3 text-xs text-action-ink hover:bg-accent" onClick={()=>{if(canLeave()){if(garageAccess)choosePersonal(garageAccess);window.location.assign('/');}}}><ArrowLeft size={16}/>กลับ User App</Button></div></header>
 <main id="main-content" tabIndex={-1} className="mx-auto w-full max-w-7xl space-y-3 px-4 py-4 lg:px-7 lg:py-6">
 {navNotice&&<ScreenStatus tone="error" className="sticky top-2 z-20">{navNotice}</ScreenStatus>}
 {updateBanner(true)}
 <IdentityPanel adminMode profileOpen onGarageAccess={setGarageAccess} onPhaseChange={setIdentityPhase}/>
 {garageAccess&&<RouteLoading key={garageAccess.accountId}><AdminWorkspace access={garageAccess}/></RouteLoading>}
 </main></div></NavigationContext.Provider>;
 return <NavigationContext.Provider value={{register,canLeave,canReload:()=>applyAllowed.current()}}><div className="scc-shell mx-auto max-w-2xl bg-background"><SkipToContent/>
  <header className="scc-home-header flex min-w-0 flex-wrap items-center justify-between gap-2 border-b border-border bg-surface px-4 py-4"><div className="flex min-w-0 items-center gap-3"><div className="grid size-10 shrink-0 place-items-center rounded-xl bg-primary text-primary-foreground"><CarFront size={23}/></div><div className="scc-home-brand-copy"><p className="scc-home-brand-title text-lg font-bold tracking-tight">SmartCarConnect</p><p className="scc-home-brand-subtitle text-xs text-muted-foreground">ดูแลรถในที่เดียว</p></div></div><div className="flex shrink-0 items-center gap-2"><button type="button" aria-label="ⓘ วิธีใช้งาน" aria-haspopup="dialog" onClick={()=>setGuideOpen(true)} className="quick-guide-trigger inline-flex min-h-11 items-center gap-1.5 rounded-xl bg-accent px-3 text-sm font-semibold text-action-ink ring-1 ring-border focus-visible:outline-2 focus-visible:outline-offset-2"><CircleHelp size={18}/><span className="quick-guide-trigger-label">วิธีใช้งาน</span></button><button type="button" aria-label="เพิ่มเติม" disabled={resolving||!!garageAccess&&(!activeEntry||activeEntry.state==='checking')} aria-pressed={moreOpen||profileOpen} onClick={()=>{if(!garageAccess||selectWorkspace){navigate(!profileOpen);return;}if(moreOpen){navigate(false,true);return;}openManage();}} className="grid size-11 place-items-center rounded-full bg-accent text-action-ink ring-1 ring-border focus-visible:outline-2 focus-visible:outline-offset-2"><Ellipsis size={24}/></button></div></header>
  {guideOpen&&<RouteLoading><QuickGuide open={guideOpen} hasGarageAccess={!!garageAccess&&!selectWorkspace} onClose={()=>setGuideOpen(false)} onAction={runGuideAction}/></RouteLoading>}
  <main id="main-content" tabIndex={-1} className="space-y-4 px-4 pt-5">
  {providerShareOpened&&<RouteLoading><OwnerProviderShareEntry access={garageAccess} onFinished={store=>{setProviderShareOpened(false);if(store){setProviderShareSearch({id:store.id,query:store.vehicleName??""});setProfileOpen(false);setMoreOpen(false);setAlertsOpen(false);setSavedOpen(false);setHomeRevision(n=>n+1);front.refresh();front.choose({kind:"partner",id:store.id,name:store.name});}}}/></RouteLoading>}
  {ownerInviteOpened&&!providerShareOpened&&<RouteLoading><ProviderOwnerInvitationEntry access={garageAccess} onFinished={(claimed,company)=>{setOwnerInvitePending(false);if(claimed){if(garageAccess&&sessionKey){choosePersonal(garageAccess);setPersonalOverride(sessionKey);setEntry({session:sessionKey,state:'personal'});}setProfileOpen(false);setMoreOpen(false);setAlertsOpen(false);setSavedOpen(false);setHomeRevision(n=>n+1);front.refresh();front.choose(company?.companyId?{kind:'fleet',id:company.companyId,name:company.companyName??'รถบริษัท',role:'OWNER'}:{kind:'personal'});}}}/></RouteLoading>}
  <DriverInvitationEntry access={garageAccess}/>
  {garageAccess&&<><EvidenceWorkQueue key={garageAccess.accountId} access={garageAccess}/><EvidenceWorkQueue key={garageAccess.accountId+':company'} access={garageAccess} company/></>}
  <AccountantInviteEntry key={garageAccess?.accountId??'anonymous'} access={garageAccess}/>
   {navNotice&&<ScreenStatus tone="error" className="sticky top-2 z-20">{navNotice}</ScreenStatus>}
   {updateBanner()}
   {garageAccess&&!profileOpen&&status==='unavailable'&&<section aria-label="การเชื่อมต่อระบบ" className="rounded-xl border border-border bg-accent p-3 text-sm"><p role="status">ยังตรวจสอบการเชื่อมต่อระบบไม่ได้ รายการที่ส่งไปแล้วให้ตรวจผลก่อนส่งซ้ำ</p><Button type="button" className="mt-2 w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>setAttempt(a=>a+1)}>ตรวจสอบการเชื่อมต่ออีกครั้ง</Button></section>}
   {profileOpen?<ScreenHeader title="โปรไฟล์ของฉัน" backLabel="กลับหน้าหลัก" onBack={()=>navigate(false)}/>:null}
   <div className="scc-home-only contents"><InstallApp visible={!resolving&&(profileOpen||!garageAccess||(!selectWorkspace&&!savedOpen&&!moreOpen&&!alertsOpen))} openSignal={installGuideSignal}/></div>
   <IdentityPanel preferLine={ownerInvitePending||providerShareOpened} profileOpen={profileOpen} onGarageAccess={setGarageAccess} onPhaseChange={setIdentityPhase}/>
   {garageAccess&&!selectWorkspace&&alertsOpen&&<ScreenHeader title="แจ้งเตือน" backLabel="กลับหน้าหลัก" onBack={()=>navigate(false,true)}/>}
   {garageAccess&&!selectWorkspace&&!resolving&&!profileOpen&&!savedOpen&&!moreOpen&&<PushDefaults key={'push-defaults:'+garageAccess.accountId} access={garageAccess} compact={!alertsOpen}/>}
   {garageAccess&&!selectWorkspace&&alertsOpen&&<RouteLoading><MaintenanceMileageInbox key={garageAccess.accountId} access={garageAccess}/></RouteLoading>}
   {garageAccess&&!selectWorkspace&&alertsOpen&&<RouteLoading><RenewalNoticeInbox key={garageAccess.accountId} access={garageAccess} managePush={false}/></RouteLoading>}
   {garageAccess&&!selectWorkspace&&alertsOpen&&<OwnerRoutePush initialOpen managePush={false} key={garageAccess.accountId} access={garageAccess} onClose={()=>{if(location.hash==='#scc-route-alerts')history.replaceState(history.state,'',location.pathname+location.search);}}/>}
   {garageAccess&&!selectWorkspace&&<StationaryInbox key={garageAccess.accountId} token={garageAccess.token} historyTarget={alertHistoryTarget} showLatest={!profileOpen&&!savedOpen&&!moreOpen}/> }
   {phoneEnrollmentStatus&&<p role="status" className="rounded-lg border border-border p-3 text-sm">{phoneEnrollmentStatus}</p>}
   {profileOpen&&garageAccess&&!selectWorkspace&&<><AdminEntryShortcut key={garageAccess.accountId} access={garageAccess}/><RouteLoading key={garageAccess.accountId}><SupportCases key={garageAccess.accountId} access={garageAccess}/></RouteLoading></>}
   {selectWorkspace&&<section aria-label="เลือกพื้นที่ใช้งาน" className="space-y-4 rounded-2xl border border-border bg-surface p-5">
    {!activeEntry||activeEntry.state==='checking'?<ScreenStatus tone="loading">กำลังตรวจสอบพื้นที่ใช้งาน…</ScreenStatus>:activeEntry.state==='choice'?<>
     <h2 className="text-xl font-bold">เลือกพื้นที่ใช้งาน</h2><p className="text-sm text-muted-foreground">บัญชีนี้มีมากกว่าหนึ่งบทบาท กรุณาเลือกพื้นที่ที่ต้องการเข้าใช้</p>
     <Button className="w-full" onClick={enterPersonal}>ดูแลรถส่วนตัว</Button>
     <Button className="w-full" onClick={enterAdmin}>เข้าสู่ระบบหลังบ้าน · {activeEntry.role&&roleName[activeEntry.role]}</Button>
    </>:<><h2 className="font-semibold">ยังตรวจสอบสิทธิ์เพิ่มเติมไม่ได้</h2><p className="text-sm">คุณยังใช้พื้นที่ดูแลรถส่วนตัวได้ สิทธิ์หลังบ้านต้องตรวจสอบก่อนเข้าใช้งาน</p><Button className="w-full" onClick={()=>setEntryRetry(n=>n+1)}>ตรวจสอบพื้นที่ใช้งานอีกครั้ง</Button><Button className="w-full" onClick={enterPersonal}>ดูแลรถส่วนตัว</Button></>}
   </section>}
   {!garageAccess&&savedOpen&&(sharedUrl||sharedError)&&<p role="status" className="rounded-xl border border-border bg-surface p-3 text-sm">เข้าสู่ระบบเพื่อบันทึกสินค้าที่แชร์ หรือคัดลอกลิงก์มาวางใหม่ภายหลัง</p>}
   {!profileOpen&&resolving&&<ScreenStatus tone="loading" className="text-center">กำลังเปิดแอป…</ScreenStatus>}
   {!profileOpen&&!alertsOpen&&!resolving&&!selectWorkspace&&<>{!garageAccess&&<section><p className="text-sm text-muted-foreground">โรงรถของคุณ</p><h1 className="mt-1 text-2xl font-bold tracking-tight">ดูแลรถในที่เดียว</h1><p className="mt-2 text-sm leading-relaxed text-muted-foreground">บันทึกเลขไมล์ เติมเชื้อเพลิง และค่าใช้จ่ายของรถที่เลือก</p></section>}
   {garageAccess?(<>{!savedOpen&&!moreOpen&&front.selectionState!=='ready'&&<section aria-label="สถานะพื้นที่ใช้งานเดิม" className="rounded-2xl border border-border bg-surface p-4 space-y-2"><h2 className="font-semibold">{front.selectionState==='checking'?'กำลังตรวจสอบพื้นที่เดิม':front.selectionState==='missing'?'ไม่พบสิทธิ์พื้นที่เดิม':'ยังตรวจสอบพื้นที่เดิมไม่ได้'}</h2><p className="text-sm text-muted-foreground">ยังไม่ได้เปลี่ยนไปใช้รถส่วนตัว เพื่อป้องกันการทำรายการผิดพื้นที่</p><Button disabled={front.selectionState==='checking'} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={front.refresh}>ตรวจสอบพื้นที่เดิมอีกครั้ง</Button><Button className="w-full" onClick={()=>switchFront({kind:'personal'})}>กลับรถส่วนตัว</Button></section>}{!savedOpen&&(moreOpen||front.selectionState==='ready')&&(moreOpen||front.context.kind==='personal'?<RouteLoading key={garageAccess.accountId+':'+homeRevision+':'+moreOpen}><GaragePanel access={garageAccess} listHeader={moreOpen?undefined:listHeader} moreMode={moreOpen} drivingInvitations={frontInvitationAvailable(front.current)} pendingInvitations={front.current?.pending??0} onScopesChanged={front.refresh} onExitMore={()=>navigate(false,true)} onOpenProfile={()=>navigate(true)} onOpenCare={openCare} guideWork={guideWork} onGuideWorkHandled={()=>setGuideWork(null)}/></RouteLoading>:<RouteLoading key={garageAccess.accountId+':'+contextKey(front.context)+':'+homeRevision}>{front.context.kind==='partner'?<PartnerWorkspace access={garageAccess} initialProviderId={front.context.id} initialSearch={providerShareSearch?.id===front.context.id?providerShareSearch.query:undefined} frontOffice listHeader={listHeader()}/>:<FleetWorkspace access={garageAccess} listHeader={listHeader} initialOrganizationId={front.context.kind==='fleet'?front.context.id:undefined} invitationOnly={front.context.kind==='invitations'} frontOffice onScopesChanged={front.refresh} onOpenOwnedVehicle={(vehicleId,periodId)=>{if(!canLeave())return;switchFront({kind:'personal'});setGuideWork({id:++guideRequestId.current,work:'details',target:{vehicleId,periodId}});}}/>}</RouteLoading>)}{!moreOpen&&(savedOpen||(front.selectionState==='ready'&&front.context.kind==='personal'))&&<RouteLoading key={garageAccess.accountId+(activeCare?':care:'+activeCare.periodId+':'+activeCare.taskCode:'')}><SavedProducts careContext={activeCare??undefined} onCloseCare={()=>navigate(false)} compact={!savedOpen} access={garageAccess} initialUrl={priorAccount.current&&priorAccount.current!==garageAccess.accountId?'':sharedUrl} shareError={sharedError&&(!priorAccount.current||priorAccount.current===garageAccess.accountId)} onShareConsumed={()=>{setSharedUrl('');setSharedError(false);}}/></RouteLoading>}</>):<section className="rounded-3xl border border-border bg-accent p-6"><CarFront className="text-action-ink" size={42} strokeWidth={1.5}/><h2 className="mt-4 text-xl font-semibold">โรงรถของคุณ</h2><p className="mt-2 text-sm text-muted-foreground">เข้าสู่ระบบและเชื่อมต่ออินเทอร์เน็ตเพื่อเพิ่มหรือจัดการรถของคุณ</p></section>}
   </>}
   {(profileOpen||(!garageAccess&&!resolving))&&<section aria-label="สถานะการเชื่อมต่อ" className="rounded-2xl border border-border bg-surface p-4"><div className="flex items-start gap-3"><div className="rounded-xl bg-accent p-3 text-action-ink">{status==='offline'?<WifiOff/>:<ShieldCheck/>}</div><div className="min-w-0 flex-1"><h2 className="font-semibold">สถานะระบบ</h2><p role="status" className="mt-1 text-sm text-muted-foreground">{copy[status]}</p>{revision&&<p className="mt-1 text-xs text-muted-foreground">API {revision}</p>}</div></div><Button className="mt-4 w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={status==='checking'} onClick={()=>setAttempt(a=>a+1)}><RefreshCw size={16}/> ตรวจสอบอีกครั้ง</Button></section>}
   {garageAccess&&!resolving&&!selectWorkspace&&alertsOpen&&<div ref={setAlertHistoryTarget}/>}
  </main><footer className="scc-bottom-nav border-t border-border bg-surface px-2 py-2"><nav aria-label="การนำทางหลัก" className="flex min-w-0">
   <button type="button" aria-current={!profileOpen&&!savedOpen&&!moreOpen&&!alertsOpen?'page':undefined} onClick={()=>navigate(false,true)} className="flex min-h-11 min-w-0 flex-1 flex-col items-center justify-center gap-1 rounded-xl px-1 py-2 text-center text-xs font-semibold text-muted-foreground aria-[current=page]:bg-accent aria-[current=page]:text-action-ink"><Home size={22}/> หน้าหลัก</button>
   {garageAccess&&!selectWorkspace&&<><button type="button" aria-current={alertsOpen?'page':undefined} onClick={openAlerts} className="flex min-h-11 min-w-0 flex-1 flex-col items-center justify-center gap-1 rounded-xl px-1 py-2 text-center text-xs font-semibold text-muted-foreground aria-[current=page]:bg-accent aria-[current=page]:text-action-ink"><Bell size={22}/> แจ้งเตือน</button><button type="button" aria-current={!profileOpen&&savedOpen?'page':undefined} onClick={()=>{if(canLeave()){setCareContext(null);setProfileOpen(false);setMoreOpen(false);setAlertsOpen(false);setSavedOpen(true);window.scrollTo(0,0);}}} className="flex min-h-11 min-w-0 flex-1 flex-col items-center justify-center gap-1 rounded-xl px-1 py-2 text-center text-xs font-semibold text-muted-foreground aria-[current=page]:bg-accent aria-[current=page]:text-action-ink"><Bookmark size={22}/> สินค้าที่บันทึก</button><button type="button" aria-current={moreOpen?'page':undefined} onClick={()=>{if(!moreOpen)openManage();}} className="flex min-h-11 min-w-0 flex-1 flex-col items-center justify-center gap-1 rounded-xl px-1 py-2 text-center text-xs font-semibold text-muted-foreground aria-[current=page]:bg-accent aria-[current=page]:text-action-ink"><Settings size={22}/> จัดการ</button>
</>}
  </nav></footer>
 </div></NavigationContext.Provider>;
}
const b01Pair=import.meta.env.VITE_SCC_B01_ANDROID_ENABLED==='true'?readB01PairSetup(window.location.hash):null;
if(b01Pair)history.replaceState(history.state,'',window.location.pathname+window.location.search);
createRoot(document.getElementById('root')!).render(<React.StrictMode>{b01Pair?<B01Pairing setup={b01Pair}/>:<App/>}</React.StrictMode>);
