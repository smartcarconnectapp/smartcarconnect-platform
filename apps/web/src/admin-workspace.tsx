import {useState,useEffect,useRef,useContext,lazy} from 'react';
import {Button} from './components/ui/button';
import {ScreenStatus} from './components/ui/screen';
import {Package,UsersRound,ShieldCheck,Menu,LayoutDashboard,BarChart3,Store,Link2} from 'lucide-react';
import {useNavigationGuard,NavigationContext} from './navigation';
import {RouteLoading} from './route-loading';
import type {GarageAccess} from './identity';
const CuratedCatalog=lazy(()=>import('./curated-catalog').then(m=>({default:m.CuratedCatalog})));
const SellerOffers=lazy(()=>import('./seller-offers').then(m=>({default:m.SellerOffers})));
const AffiliateAdmin=lazy(()=>import('./affiliate-admin').then(m=>({default:m.AffiliateAdmin})));
const MemberOverview=lazy(()=>import('./member-overview').then(m=>({default:m.MemberOverview})));
const PartnerOverview=lazy(()=>import('./partner-overview').then(m=>({default:m.PartnerOverview})));
const SupportCases=lazy(()=>import('./support-cases').then(m=>({default:m.SupportCases})));
export type Role='OWNER'|'ADMIN'|'STAFF';
type Member={accountId:string;role:'ADMIN'|'STAFF';assignmentId:string;active:boolean};
type Team={status:'ready';role:Role;members:Member[]};
export const roleName={OWNER:'เจ้าของแพลตฟอร์ม',ADMIN:'ผู้ดูแลสินค้า',STAFF:'พนักงานจัดทำฉบับร่าง'};
async function readTeam(access:GarageAccess,payload:Record<string,unknown>,signal?:AbortSignal){return fetch('/api/admin/team',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal});}
function isTeam(d:unknown):d is Team{if(!d||typeof d!=='object')return false;const v=d as Team;return v.status==='ready'&&['OWNER','ADMIN','STAFF'].includes(v.role)&&Array.isArray(v.members);}
export async function discoverWorkspaceRole(access:GarageAccess,signal:AbortSignal):Promise<Role|null>{
 const r=await readTeam(access,{action:'access'},signal);
 if(r.status===403)return null;
 if(!r.ok)throw Error('role unavailable');
 const d:unknown=await r.json();if(!isTeam(d))throw Error('role response invalid');
 return d.role;
}
export function AdminEntryShortcut({access}:{access:GarageAccess}){
 const [allowedToken,setAllowedToken]=useState<string|null>(null);const {canLeave}=useContext(NavigationContext);
 useEffect(()=>{let active=true;const ctrl=new AbortController();setAllowedToken(null);void readTeam(access,{action:'access'},ctrl.signal).then(async r=>{if(!r.ok)return;const d=await r.json();if(active&&isTeam(d))setAllowedToken(access.token);}).catch(()=>{});return()=>{active=false;ctrl.abort();};},[access.token]);
 if(allowedToken!==access.token)return null;
 return <section className="rounded-xl border border-border bg-surface p-4"><h2 className="font-semibold">จัดการแพลตฟอร์ม</h2><Button onClick={()=>{if(canLeave())window.location.assign('/admin');}}>เข้าสู่ระบบหลังบ้าน</Button></section>;
}
export function AdminWorkspace({access}:{access:GarageAccess}){
 const [data,setData]=useState<Team|null>(null),[phase,setPhase]=useState<'loading'|'denied'|'error'|'ready'>('loading'),[tab,setTab]=useState<'overview'|'growth'|'catalog'|'team'|'offers'|'affiliate'|'partners'|'support'>('overview'),[account,setAccount]=useState(''),[role,setRole]=useState<'ADMIN'|'STAFF'>('STAFF'),[notice,setNotice]=useState(''),[busy,setBusy]=useState(false),[reload,setReload]=useState(0);
 const [diagnostic,setDiagnostic]=useState('');
 const [menuOpen,setMenuOpen]=useState(false),[productContext,setProductContext]=useState(''),[offerContext,setOfferContext]=useState('');
 const pendingKey='scc-a09-team-pending:'+access.accountId;
 const [pending,setPending]=useState<Record<string,unknown>|null>(()=>{try{return JSON.parse(sessionStorage.getItem(pendingKey)??'null');}catch{return null;}});
 const lock=useRef(false),menuButton=useRef<HTMLButtonElement|null>(null);const {canLeave}=useContext(NavigationContext);
 useNavigationGuard(busy||!!pending);
 const call=(payload:Record<string,unknown>,signal?:AbortSignal)=>readTeam(access,payload,signal);
 useEffect(()=>{let current=true;const ctrl=new AbortController();setData(null);setPhase('loading');setDiagnostic('');void call({action:'access'},ctrl.signal).then(async r=>{if(!current)return;if(r.status===401||r.status===403){setPhase('denied');return;}if(!r.ok){setDiagnostic('HTTP '+r.status);setPhase('error');return;}const d=await r.json().catch(()=>null);if(!current)return;if(!isTeam(d)){setDiagnostic('INVALID_RESPONSE');setPhase('error');return;}setData(d);setPhase('ready');if(d.role!=='OWNER')setTab('catalog');else if(pending)setTab('team');else{try{const saved=JSON.parse(sessionStorage.getItem('scc-curated-pending-v1:'+access.accountId)??'null');if(saved&&typeof saved.requestId==='string')setTab('catalog');}catch{}}}).catch(()=>{if(current){setDiagnostic('NETWORK');setPhase('error');}});return()=>{current=false;ctrl.abort();};},[access.token,reload]);
 function clear(){setPending(null);try{sessionStorage.removeItem(pendingKey);}catch{}}
 async function mutate(payload:Record<string,unknown>){
  if(lock.current||data?.role!=='OWNER')return;lock.current=true;setBusy(true);setNotice('');setPending(payload);try{sessionStorage.setItem(pendingKey,JSON.stringify(payload));}catch{}
  try{const r=await call(payload);if(r.status===403||r.status===401){setData(null);setPhase('denied');return;}if(r.status===400||r.status===409){clear();setNotice(r.status===400?'ตรวจสอบบัญชีและข้อมูลที่ระบุ':'สิทธิ์เปลี่ยนแล้ว กรุณาโหลดรายการใหม่');return;}if(!r.ok)throw Error();const d=await r.json();if(d.status!=='ready'||d.role!=='OWNER'||!Array.isArray(d.members))throw Error();setData(d);clear();setAccount('');setNotice('บันทึกสิทธิ์เรียบร้อย');}
  catch{setNotice('ยังยืนยันผลไม่ได้ ลองอีกครั้งด้วยคำขอเดิม');}finally{lock.current=false;setBusy(false);}
 }
 if(phase!=='ready'||!data)return <section className="rounded-xl border border-border bg-surface p-4"><h2 className="font-semibold">{phase==='denied'?'ยังไม่ได้รับสิทธิ์หลังบ้าน':phase==='error'?'ระบบหลังบ้านยังไม่พร้อม':'กำลังตรวจสอบสิทธิ์'}</h2>{phase==='denied'&&<><p className="mt-2 text-sm">หากต้องการทำงานหลังบ้าน ส่ง Account ID ของบัญชีนี้ให้เจ้าของแพลตฟอร์มเพื่ออนุมัติ</p><p className="my-2 break-all font-mono text-sm">{access.accountId}</p><Button onClick={()=>{void navigator.clipboard.writeText(access.accountId).then(()=>setNotice('คัดลอกแล้ว')).catch(()=>setNotice('คัดลอก Account ID ด้วยตนเอง'));}}>คัดลอก Account ID</Button>{notice&&<p role="status">{notice}</p>}</>}{phase==='error'&&diagnostic&&<p role="status" className="text-xs text-muted-foreground">รหัสตรวจสอบ: {diagnostic}</p>}{phase!=='loading'&&<Button onClick={()=>setReload(x=>x+1)}>ตรวจสอบสิทธิ์อีกครั้ง</Button>}</section>;
 function go(next:typeof tab,context='',fromMenu=false){if(pending||busy||!canLeave())return;if(data?.role!=='OWNER'&&next!=='catalog')return;setProductContext(next==='offers'?context:'');setOfferContext(next==='affiliate'?context:'');setTab(next);setMenuOpen(false);if(fromMenu&&menuButton.current?.getClientRects().length)menuButton.current.focus();}
 const item=(key:typeof tab,label:string,Icon:typeof Package)=><Button key={key} type="button" aria-current={tab===key?'page':undefined} className={'admin-nav w-full min-w-0 '+(tab===key?'admin-nav-active':'admin-nav-inactive')} disabled={!!pending||busy} onClick={()=>go(key,'',true)}><Icon size={17} className="shrink-0"/>{label}</Button>;
 return <section className="grid min-w-0 gap-4 lg:grid-cols-[220px_minmax(0,1fr)]">
 <aside className="min-w-0 rounded-xl border border-border bg-surface p-2 lg:p-3 lg:self-start lg:sticky lg:top-4">
 <div className="flex items-center justify-between gap-2 px-1 lg:mb-3"><div className="flex min-w-0 items-center gap-2"><ShieldCheck className="shrink-0 text-action-ink" size={18}/><span className="text-xs font-semibold text-action-ink">{roleName[data.role]}</span></div><button ref={menuButton} type="button" className="admin-secondary inline-flex min-h-11 shrink-0 items-center gap-2 rounded-xl px-3 text-sm font-semibold lg:hidden" aria-expanded={menuOpen} aria-controls="platform-navigation" onClick={()=>setMenuOpen(v=>!v)}><Menu size={16}/>เมนู</button></div>
 <nav id="platform-navigation" aria-label="เมนูหลังบ้าน" className={(menuOpen?'grid ':'hidden ')+'mt-2 min-w-0 gap-2 lg:mt-0 lg:grid'} onKeyDown={e=>{if(e.key==='Escape'&&menuOpen){setMenuOpen(false);menuButton.current?.focus();}}}>
 {data.role==='OWNER'&&<>{item('overview','ภาพรวมแพลตฟอร์ม',LayoutDashboard)}{item('growth','สมาชิกและการเติบโต',BarChart3)}</>}
 <p className="pt-3 px-2 text-xs font-semibold text-muted-foreground">Commerce</p>
 {item('catalog','คลังสินค้าคัดสรร',Package)}
 {data.role==='OWNER'&&<>{item('offers','ร้านค้าและรายการจำหน่าย',Store)}{item('affiliate','จัดการ Affiliate Link',Link2)}<p className="pt-3 px-2 text-xs font-semibold text-muted-foreground">พาร์ตเนอร์และบริการ</p>{item('partners','ภาพรวมพาร์ตเนอร์',Store)}{item('support','คำขอช่วยเหลือ',ShieldCheck)}<p className="pt-3 px-2 text-xs font-semibold text-muted-foreground">บริหารแพลตฟอร์ม</p>{item('team','จัดการทีมงาน',UsersRound)}</>}
 </nav></aside>
 <div className="min-w-0">
 {(tab==='catalog'||tab==='offers'||tab==='affiliate')&&data.role==='OWNER'&&<section aria-label="Commerce Workspace" className="mb-3 rounded-xl border border-border bg-surface p-3"><p className="text-xs font-semibold text-action-ink">Commerce Workspace</p><p className="mt-1 text-sm">1 สินค้าและหลักฐาน · 2 ร้านค้าและรายการจำหน่าย · 3 ลิงก์ฉบับร่างและสินค้าเปรียบเทียบ</p><p className="mt-1 text-xs text-muted-foreground">ใช้รายการกลางเดียวกัน ไม่เปิด Affiliate จริง</p></section>}
 <RouteLoading key={tab+':'+data.role}>{tab==='overview'&&data.role==='OWNER'?<MemberOverview access={access} onGrowth={()=>go('growth')} onCommerce={()=>go('affiliate')}/>:tab==='growth'&&data.role==='OWNER'?<MemberOverview access={access} mode="growth"/>:tab==='catalog'||data.role!=='OWNER'?<CuratedCatalog access={access} role={data.role} onOffers={data.role==='OWNER'?(id)=>go('offers',id):undefined}/>:tab==='offers'?<SellerOffers key={productContext} access={access} productId={productContext} onAffiliate={(id)=>go('affiliate',id)}/>:tab==='affiliate'?<AffiliateAdmin key={offerContext} access={access} initialOfferId={offerContext}/>:tab==='partners'?<PartnerOverview key={access.accountId} access={access}/>:tab==='support'?<SupportCases key={access.accountId} access={access} admin/>:<section aria-label="จัดการทีมงาน" className="admin-panel space-y-4"><div><p className="text-xs font-medium text-action-ink">สิทธิ์และการเข้าถึง</p><h2 className="mt-1 text-xl font-bold">จัดการทีมงาน</h2><p className="mt-2 text-sm text-muted-foreground">เพิ่มบัญชีที่เข้าสู่ระบบแล้วด้วย Account ID ที่เจ้าตัวส่งให้คุณ ไม่ต้องเปิดเผยรหัสผ่าน</p></div><div className="grid grid-cols-2 gap-3"><div className="rounded-xl border border-border p-3"><p className="text-xs text-muted-foreground">Admin ที่ใช้งาน</p><p className="text-2xl font-bold">{data.members.filter(m=>m.active&&m.role==='ADMIN').length}</p></div><div className="rounded-xl border border-border p-3"><p className="text-xs text-muted-foreground">พนักงานที่ใช้งาน</p><p className="text-2xl font-bold">{data.members.filter(m=>m.active&&m.role==='STAFF').length}</p></div></div>
 {notice&&<ScreenStatus>{notice}</ScreenStatus>}
 {pending?<Button disabled={busy} onClick={()=>void mutate(pending)}>ลองอีกครั้งด้วยคำขอเดิม</Button>:<form className="grid gap-3 rounded-xl border border-border bg-background p-3 sm:grid-cols-2" onSubmit={e=>{e.preventDefault();if(window.confirm('ให้สิทธิ์ '+roleName[role]+' กับบัญชี '+account+' หรือไม่?'))void mutate({action:'grant',requestId:crypto.randomUUID(),accountId:account.trim(),role});}}>
 <label className="block text-sm">Account ID พนักงาน<input required className="admin-input mt-1" value={account} onChange={e=>setAccount(e.target.value)} /></label>
 <label className="block text-sm">บทบาท<select className="admin-input mt-1" value={role} onChange={e=>setRole(e.target.value==='ADMIN'?'ADMIN':'STAFF')}><option value="STAFF">พนักงาน — เพิ่ม/แก้ไขฉบับร่าง</option><option value="ADMIN">Admin — ตรวจรับและบริหารสินค้า</option></select></label><div className="sm:col-span-2"><Button disabled={busy} type="submit">เพิ่มทีมงาน</Button></div></form>}
 <h3 className="font-semibold">สมาชิกทีมงาน</h3>{data.members.length===0&&<p className="text-sm">ยังไม่มีทีมงานเพิ่มเติม</p>}
 {data.members.map(m=><div key={m.assignmentId} className="rounded-xl border border-border p-3"><p className="break-all font-mono text-xs">{m.accountId}</p><p>{roleName[m.role]} · {m.active?'ใช้งาน':'ยกเลิกสิทธิ์แล้ว'}</p>{m.active&&<Button variant="destructive" disabled={busy||!!pending} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์ของบัญชีนี้?'))void mutate({action:'revoke',requestId:crypto.randomUUID(),accountId:m.accountId,assignmentId:m.assignmentId});}}>ยกเลิกสิทธิ์</Button>}</div>)}
 <Button className="admin-secondary" disabled={busy||!!pending} onClick={()=>setReload(x=>x+1)}>โหลดทีมงานใหม่</Button></section>}</RouteLoading>
 </div></section>;
}
