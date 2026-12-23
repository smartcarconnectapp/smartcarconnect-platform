import {useContext,useEffect,useRef,useState,type ReactNode} from 'react';
import {Button} from './components/ui/button';
import {CarFront,ChevronRight,ArrowLeft} from 'lucide-react';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
import {ProviderIntakes,ProviderFactEntry} from './partner-intake';
import {CustomerVehicleWorkspace} from './customer-vehicle-workspace';
import {groupCustomerVehicles} from './customer-vehicle-groups';
import {PendingCapturePanel} from './pending-capture';
import {NavigationContext} from './navigation';
const categories=[['BASIC','ข้อมูลพื้นฐานรถและชื่อเจ้าของ'],['ODOMETER','เลขไมล์'],['SERVICE','ซ่อมบำรุงและอะไหล่'],['FUEL','เติมน้ำมัน / ชาร์จไฟ'],['COMPLIANCE','ภาษี พ.ร.บ. ประกันภัย']] as const;
type Category=typeof categories[number][0];
const defaultProviderRead:Category[]=['BASIC','COMPLIANCE'];
type Link={id:string;serviceHistory?:{id:string;performedAt:string;workType:string;parts:{description:string;quantity?:string|null;brand?:string|null}[]}[]|null;writeCategories?:Category[];customerGroup?:string|null;providerId?:string;name?:string;state:string;categories:Category[];custom?:boolean;awaiting?:string;vehicleId?:string;basic?:{make?:string;model?:string;year?:number;nickname?:string;ownerName?:string}|null;odometer?:number|null;lastService?:string|null;lastFuel?:{litres?:string|null;occurredAt?:string}|null;compliance?:{id:string;type:string;expiresOn?:string|null;own?:boolean}[]|null};
type Person={id:string;name:string;role:string;state:string};
type Workspace={id:string;name:string;verification:string;providerKind?:string|null};
const providerKinds=[['INSPECTION_STATION','สถานตรวจสภาพรถเอกชน (ตรอ.)'],['INSURANCE_OFFICE','สำนักงานประกันภัย'],['REPAIR_SHOP','อู่ซ่อมรถ'],['SERVICE_CENTER','ศูนย์บริการ'],['OTHER','สถานบริการอื่น']] as const;
const field='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm';
const stateLabel=(s:string)=>(({ACTIVE:'เชื่อมโยงแล้ว',PENDING:'รอตอบรับ',REVOKED:'ยกเลิกแล้ว',EXPIRED:'หมดอายุ',UNAVAILABLE:'ไม่สามารถเข้าถึงได้'} as Record<string,string>)[s]??s);
const complianceLabel=(s:string)=>(({ROAD_TAX:'ภาษี',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย',INSPECTION:'ตรวจสภาพ'} as Record<string,string>)[s]??s);
export function usePartnerRequest(access:GarageAccess){
 const [busy,setBusy]=useState(false),[error,setError]=useState('');
 const lock=useRef(false),alive=useRef(true),abort=useRef<AbortController|null>(null);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;abort.current?.abort();};},[access.token]);
 useNavigationGuard(busy);
 async function request(path:'links'|'workspace'|'intake'|'write'|'fleet',payload:Record<string,unknown>){
  if(lock.current)return null;
  lock.current=true;setBusy(true);setError('');const ctrl=new AbortController();abort.current=ctrl;
  try{
   const r=await fetch(path==='fleet'?'/api/fleet/workspace':'/api/partners/'+path,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error(r.status===403?'ไม่มีสิทธิ์เข้าถึงข้อมูลนี้':r.status===400?'ตรวจสอบข้อมูลอีกครั้ง':r.status===409?'ข้อมูลเปลี่ยนหรือมีคำขออยู่แล้ว กรุณาโหลดใหม่':'ยังไม่สามารถยืนยันผลได้ กรุณาโหลดใหม่');
   const j=await r.json();if(j.status!=='ready')throw Error('ข้อมูลไม่พร้อม');
   return alive.current&&!ctrl.signal.aborted?j:null;
  }catch(e){if(alive.current&&!ctrl.signal.aborted)setError(e instanceof Error?e.message:'ไม่สามารถโหลดข้อมูลได้');return null;}
  finally{lock.current=false;if(alive.current)setBusy(false);}
 }
 return {busy,error,request};
}
function Scope({selected}:{selected:Category[]}){return <p className="text-xs text-muted-foreground">ข้อมูลที่แบ่งปัน: {categories.filter(([id])=>selected.includes(id)).map(([,name])=>name).join(' · ')||'ไม่แบ่งปันข้อมูลทั่วไป'}</p>;}
type FleetConnection={linkId:string;organizationId:string;name:string;state:string;drivers:{assignmentId:string;name:string;role:string}[]};
function MixedFleetConnections({access,vehicleId}:{access:GarageAccess;vehicleId:string}){
 const {busy,error,request}=usePartnerRequest(access);
 const {canLeave}=useContext(NavigationContext);const [review,setReview]=useState<string|null>(null);
 const [items,setItems]=useState<FleetConnection[]>([]),[ready,setReady]=useState(false),[next,setNext]=useState<string|null>(null);
 async function load(after?:string){
  if(!after){setItems([]);setNext(null);setReady(false);}
  const j=await request('fleet',{action:'listOwnerVehicleUses',vehicleId,after:after??null});
  if(j&&j.vehicleId===vehicleId&&Array.isArray(j.links)){setItems(old=>after?[...old,...j.links]:j.links);setNext(typeof j.next==='string'?j.next:null);setReady(true);}
 }
 useEffect(()=>{void load();},[vehicleId,access.token]);
 async function revoke(item:FleetConnection){
  if(!canLeave()||!window.confirm('ยกเลิกสิทธิ์บริษัทนี้? พนักงานจะหมดสิทธิ์ตามความสัมพันธ์นี้ แต่ประวัติรถจะยังคงอยู่'))return;
  if(await request('fleet',{action:'unlinkVehicle',organizationId:item.organizationId,linkId:item.linkId}))await load();
 }
 return <section aria-label="บริษัทที่ใช้รถร่วมกัน" className="space-y-2"><h3 className="font-semibold">บริษัทที่ใช้รถร่วมกัน</h3>
  {error&&<p role="alert">{error}</p>}{!ready&&!error&&<p role="status">กำลังอ่านความสัมพันธ์บริษัท</p>}
  {ready&&!items.length&&<p className="text-sm">ยังไม่มีบริษัทเชื่อมโยงกับรถคันนี้</p>}
  {items.map(item=><article key={item.linkId} className="space-y-2 rounded-xl border border-border p-3"><b>{item.name}</b><p className="text-sm">{item.state==='INACTIVE'?'ไม่มีสิทธิ์ใช้งานในปัจจุบัน':stateLabel(item.state)}</p>{item.state==='ACTIVE'&&<><p className="text-xs">เจ้าหน้าที่ตามบทบาทและพนักงานที่ได้รับมอบหมายเข้าถึงข้อมูลตามสิทธิ์ของรถคันนี้</p>{item.drivers.map(d=><p key={d.assignmentId} className="text-sm">{d.name} · พนักงานขับรถ</p>)}</>}
  <Button disabled={busy} onClick={()=>{if(canLeave())setReview(x=>x===item.linkId?null:item.linkId);}}>{review===item.linkId?'ปิดภาพหลักฐาน':'ตรวจสอบภาพหลักฐานของรถ'}</Button>{review===item.linkId&&<PendingCapturePanel key={vehicleId+':'+item.linkId} access={access} vehicleId={vehicleId} ownerReviewUseId={item.linkId} fleetMode="reviewer" onReviewChange={()=>{}} renderEntry={()=>null}/>}
  {item.state!=='REVOKED'&&<Button disabled={busy} onClick={()=>void revoke(item)}>ยกเลิกสิทธิ์บริษัท</Button>}</article>)}
  {next&&<Button disabled={busy} onClick={()=>void load(next)}>โหลดบริษัทเพิ่มเติม</Button>}
  <Button type="button" disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void load()}>ตรวจสอบบริษัทล่าสุด</Button>
 </section>;
}
export function VehicleConnections({access,vehicleId}:{access:GarageAccess;vehicleId:string}){
 const {busy,error,request}=usePartnerRequest(access);
 const [links,setLinks]=useState<Link[]>([]),[people,setPeople]=useState<Person[]>([]),[ready,setReady]=useState(false),[provider,setProvider]=useState(''),[edit,setEdit]=useState<{id:string;categories:Category[]}|null>(null);
 const inviteId=useRef(crypto.randomUUID());
 const [inviteCategories,setInviteCategories]=useState<Category[]|null>(null);
 async function load(){setReady(false);setLinks([]);setPeople([]);const j=await request('links',{action:'list',vehicleId});if(j&&Array.isArray(j.links)&&Array.isArray(j.people)){setLinks(j.links);setPeople(j.people);setReady(true);}}
 useEffect(()=>{void load();},[vehicleId,access.token]);
 async function change(payload:Record<string,unknown>){const j=await request('links',payload);if(j){setEdit(null);await load();}return !!j;}
 return <section aria-label="ผู้ที่เชื่อมโยงกับรถ" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
  <h2 className="text-lg font-semibold">ผู้ที่เชื่อมโยงกับรถ</h2><p className="text-sm text-muted-foreground">คุณเป็นผู้อนุมัติและกำหนดสิทธิ์ของรถคันนี้ ผู้เริ่มบันทึกข้อมูลไม่ได้เป็นเจ้าของรถ</p>
  <Button type="button" disabled={busy} onClick={()=>void load()}>ตรวจสอบล่าสุด</Button>
  {error&&<p role="alert">{error}</p>}
  {!ready&&!error&&<p role="status">กำลังตรวจสอบความสัมพันธ์</p>}
  {ready&&<><div className="rounded-xl bg-accent p-3"><p className="font-medium">เจ้าของรถ: คุณ</p>{people.map(person=><p key={person.id} className="text-sm">{person.name} · ครอบครัว / ผู้ร่วมดูแล · {person.role} · {stateLabel(person.state)}</p>)}</div>
  <MixedFleetConnections key={access.accountId+':'+vehicleId} access={access} vehicleId={vehicleId}/>
  <h3 className="font-semibold">ผู้ให้บริการ</h3>{links.length===0&&<p className="text-sm">ยังไม่มีผู้ให้บริการเชื่อมโยงในระบบ</p>}
  {links.map(l=><article key={l.id} className="space-y-2 rounded-xl border border-border p-3"><b>{l.name||'ผู้ให้บริการ'}</b><p className="text-sm">{stateLabel(l.state)}</p><Scope selected={l.state==='PENDING'&&l.awaiting==='OWNER'?(edit?.id===l.id?edit.categories:defaultProviderRead):l.categories}/>
   {l.state==='PENDING'&&l.awaiting==='OWNER'&&<><Button disabled={busy} onClick={()=>{if(window.confirm('ยืนยันเชื่อมโยงตามขอบเขตที่แสดง?'))void change({action:'accept',linkId:l.id,categories:edit?.id===l.id?edit.categories:defaultProviderRead,ownerNameConsent:(edit?.id===l.id?edit.categories:defaultProviderRead).includes('BASIC')});}}>อนุมัติ</Button><Button disabled={busy} onClick={()=>setEdit({id:l.id,categories:[...defaultProviderRead]})}>กำหนดข้อมูลก่อนอนุมัติ</Button>{edit?.id===l.id&&<div className="space-y-2">{categories.map(([id,label])=><label key={id} className="flex gap-2"><input type="checkbox" checked={edit.categories.includes(id)} onChange={e=>setEdit(x=>x?{...x,categories:e.target.checked?[...x.categories,id]:x.categories.filter(y=>y!==id)}:null)}/>{label}</label>)}</div>}</>}
   {l.state==='ACTIVE'&&<><Button disabled={busy} onClick={()=>setEdit({id:l.id,categories:[...l.categories]})}>กำหนดข้อมูลที่แบ่งปัน</Button>{edit?.id===l.id&&<div className="space-y-2">{categories.map(([id,label])=><label className="flex gap-2" key={id}><input type="checkbox" checked={edit.categories.includes(id)} onChange={e=>setEdit(x=>x?{...x,categories:e.target.checked?[...x.categories,id]:x.categories.filter(y=>y!==id)}:null)}/>{label}</label>)}<Button disabled={busy} onClick={()=>void change({action:'policy',linkId:l.id,categories:edit.categories,ownerNameConsent:edit.categories.includes('BASIC')})}>บันทึกสิทธิ์</Button><Button disabled={busy} onClick={()=>void change({action:'policy',linkId:l.id,categories:defaultProviderRead,ownerNameConsent:true})}>ใช้ค่าเริ่มต้น</Button></div>}</>}
   {l.state==='ACTIVE'&&<details><summary className="text-sm font-medium">สิทธิ์บันทึกข้อมูล (แยกจากสิทธิ์ดู)</summary>{(['SERVICE','COMPLIANCE'] as const).map(id=><label key={id} className="flex gap-2 py-2"><input type="checkbox" disabled={busy||!l.categories.includes(id)} checked={(l.writeCategories??[]).includes(id)&&l.categories.includes(id)} onChange={e=>void change({action:'writePolicy',linkId:l.id,categories:e.target.checked?[...(l.writeCategories??[]).filter(x=>x!==id),id]:(l.writeCategories??[]).filter(x=>x!==id)})}/>{categories.find(x=>x[0]===id)?.[1]}</label>)}<p className="text-xs">ไม่รวมสิทธิ์แก้ค่าใช้จ่ายส่วนตัวหรือข้อมูลของผู้ให้บริการอื่น</p></details>}
   {['ACTIVE','PENDING','UNAVAILABLE'].includes(l.state)&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{if(window.confirm('ยกเลิกความสัมพันธ์นี้? ประวัติเดิมยังคงอยู่'))void change({action:'revoke',linkId:l.id});}}>ยกเลิกการเชื่อมโยง</Button>}
  </article>)}
  <form className="space-y-2" onSubmit={e=>{e.preventDefault();if(!window.confirm('เชิญผู้ให้บริการ และแบ่งปันข้อมูลทั่วไปหลังตอบรับ?'))return;void change({action:'invite',providerId:provider.trim(),vehicleId,linkId:inviteId.current,categories:inviteCategories??defaultProviderRead,ownerNameConsent:(inviteCategories??defaultProviderRead).includes('BASIC')}).then(ok=>{if(ok){setProvider('');inviteId.current=crypto.randomUUID();}});}}><label className="block">รหัสผู้ให้บริการ<input className={field} value={provider} onChange={e=>{setProvider(e.target.value);inviteId.current=crypto.randomUUID();}} required maxLength={36} autoComplete="off"/></label><p className="text-xs text-muted-foreground">ค่าเริ่มต้นแบ่งปันข้อมูลทั่วไปตามหมวดที่แสดง ไม่รวมข้อมูลส่วนตัว เอกสารภาพ และค่าใช้จ่ายส่วนตัว</p><Scope selected={inviteCategories??defaultProviderRead}/><details><summary>กำหนดข้อมูลเอง (ไม่บังคับ)</summary><div className="space-y-2">{categories.map(([id,label])=><label key={id} className="flex gap-2"><input type="checkbox" checked={(inviteCategories??defaultProviderRead).includes(id)} onChange={e=>{const checked=e.target.checked;setInviteCategories(x=>checked?[...(x??defaultProviderRead),id]:(x??defaultProviderRead).filter(y=>y!==id));inviteId.current=crypto.randomUUID();}}/>{label}</label>)}<Button type="button" disabled={busy} onClick={()=>{setInviteCategories(null);inviteId.current=crypto.randomUUID();}}>ใช้ค่าเริ่มต้น</Button></div></details><Button type="submit" disabled={busy}>เชิญผู้ให้บริการ</Button></form>
  <details><summary>รหัสรถสำหรับส่งให้ผู้ให้บริการที่คุณเลือก</summary><p className="break-all text-xs select-all">{vehicleId}</p><p className="text-xs">การส่งรหัสไม่ให้สิทธิ์ทันที คุณต้องอนุมัติคำขอในหน้านี้</p></details></>}
 </section>;
}
export function PartnerWorkspace({access,initialProviderId,frontOffice=false,listHeader}:{access:GarageAccess;initialProviderId?:string;frontOffice?:boolean;listHeader?:ReactNode}){
 const {busy,error,request}=usePartnerRequest(access);const {canLeave}=useContext(NavigationContext);
 const [activeLink,setActiveLink]=useState<string|null>(null);
 const [providerKind,setProviderKind]=useState<string>('');
 const [workspaces,setWorkspaces]=useState<Workspace[]>([]),[selected,setSelected]=useState(''),[name,setName]=useState(''),[links,setLinks]=useState<Link[]>([]),[vehicle,setVehicle]=useState(''),[next,setNext]=useState<string|null>(null),[ready,setReady]=useState(false);
 const [filters,setFilters]=useState({query:'',group:'',due:'ALL',dueType:'ALL',state:'ALL'}),[applied,setApplied]=useState({query:'',group:'',due:'ALL',dueType:'ALL',state:'ALL'}),[groupEdits,setGroupEdits]=useState<Record<string,string>>({});
 const registerId=useRef(crypto.randomUUID()),inviteId=useRef(crypto.randomUUID());
 async function loadWorkspaces(){setWorkspaces([]);if(frontOffice){setSelected('');setLinks([]);setReady(false);}const j=await request('workspace',{action:'workspaces'});if(j&&Array.isArray(j.workspaces)){setWorkspaces(j.workspaces);if(frontOffice&&initialProviderId&&j.workspaces.some((w:Workspace)=>w.id===initialProviderId)){setSelected(initialProviderId);}else if(frontOffice){setSelected('');setLinks([]);setReady(false);}}}
 async function loadPortfolio(id:string,after?:string,criteria=applied){setReady(false);setLinks([]);setNext(null);setActiveLink(null);if(!id)return;const j=await request('workspace',{action:'portfolio',providerId:id,after:after??null,...criteria});if(j&&Array.isArray(j.links)){setLinks(j.links);setNext(typeof j.next==='string'?j.next:null);setReady(true);}}
 useEffect(()=>{void loadWorkspaces();},[access.token]);
 async function modify(p:Record<string,unknown>){const j=await request('links',p);if(j){await loadPortfolio(selected);return true;}return false;}
 if(frontOffice&&selected)return <CustomerVehicleWorkspace key={selected+':'+access.accountId} access={access} providerId={selected} header={listHeader}/>;
 const visibleLinks=links.filter(l=>!frontOffice||!activeLink||l.id===activeLink);
 const customerGroups=frontOffice&&!activeLink?groupCustomerVehicles(visibleLinks):[{label:null,items:visibleLinks}];
 return <section aria-label={frontOffice?'รถลูกค้า':'สถานบริการ'} className="space-y-3 rounded-2xl border border-border bg-surface p-4">
 {frontOffice&&listHeader?listHeader:<h2 className="text-lg font-semibold">{frontOffice?'รถลูกค้า':'สถานบริการและผู้ดูแลรถ'}</h2>}<p className="text-sm text-muted-foreground">สำหรับอู่ ร้านยาง สำนักงานประกัน และผู้ประกอบการอื่น ๆ ใช้เฉพาะข้อมูลที่เจ้าของรถอนุญาต</p>
 {error&&<p role="alert">{error}</p>}
 {!frontOffice&&<form className="space-y-2" onSubmit={e=>{e.preventDefault();void request('workspace',{action:'register',providerId:registerId.current,name,...(providerKind?{providerKind}:{})}).then(async j=>{if(j){setName('');setProviderKind('');registerId.current=crypto.randomUUID();await loadWorkspaces();}});}}><label className="block">ชื่อสถานบริการ<input className={field} required value={name} maxLength={120} onChange={e=>{setName(e.target.value);registerId.current=crypto.randomUUID();}}/></label><label className="block">ประเภทสถานบริการ<select className={field} required value={providerKind} onChange={e=>{setProviderKind(e.target.value);registerId.current=crypto.randomUUID();}}><option value="">เลือกประเภท</option>{providerKinds.map(([kind,label])=><option key={kind} value={kind}>{label}</option>)}</select></label><Button disabled={busy||!providerKind} type="submit">เพิ่มสถานบริการ</Button></form>}
 {!frontOffice&&<label className="block">เลือกสถานบริการ<select className={field} disabled={busy} value={selected} onChange={e=>{const id=e.target.value;setSelected(id);setVehicle('');inviteId.current=crypto.randomUUID();void loadPortfolio(id);}}><option value="">เลือก</option>{workspaces.map(w=><option key={w.id} value={w.id}>{w.name}</option>)}</select></label>}
 {frontOffice&&!selected&&!busy&&!error&&<p role="status">ไม่พบสิทธิ์สถานบริการนี้ กรุณาเลือกพื้นที่ใช้งานใหม่</p>}
 {selected&&<>{(!frontOffice||!activeLink)&&<><details open={!frontOffice||undefined} className="rounded-xl border border-border p-3"><summary className="font-semibold">จัดการสถานบริการและคำขอเชื่อมโยง</summary><p className="text-sm">รหัสสถานบริการสำหรับเชิญ: <span className="break-all select-all">{selected}</span></p><p className="text-xs text-muted-foreground">การสร้างพื้นที่ทำงานไม่ใช่การรับรองใบอนุญาตหรือสถานะผู้ประกอบการ</p>
 <form className="space-y-2" onSubmit={e=>{e.preventDefault();void modify({action:'invite',providerId:selected,vehicleId:vehicle.trim(),linkId:inviteId.current}).then(ok=>{if(ok){setVehicle('');inviteId.current=crypto.randomUUID();}});}}><label className="block">รหัสรถที่เจ้าของส่งให้<input className={field} required maxLength={36} value={vehicle} onChange={e=>{setVehicle(e.target.value);inviteId.current=crypto.randomUUID();}}/></label><Button disabled={busy}>ขอเชื่อมโยงรถ</Button></form>
 <ProviderIntakes key={selected} access={access} providerId={selected}/></details>
 <form className="space-y-2 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();if(!canLeave())return;setApplied({...filters});void loadPortfolio(selected,undefined,filters);}}>
 <h3 className="font-semibold">ค้นหารถลูกค้า</h3>
 <label className="block text-sm">ค้นหายี่ห้อ รุ่น ปีรถ หรือกลุ่มลูกค้า<input className={field} value={filters.query} maxLength={120} onChange={e=>setFilters(x=>({...x,query:e.target.value}))}/></label>
 <label className="block text-sm">กลุ่มลูกค้า<input className={field} value={filters.group} maxLength={120} onChange={e=>setFilters(x=>({...x,group:e.target.value}))}/></label>
 <label className="block text-sm">สถานะความสัมพันธ์<select className={field} value={filters.state} onChange={e=>setFilters(x=>({...x,state:e.target.value}))}><option value="ALL">ทั้งหมด</option><option value="ACTIVE">เชื่อมโยงแล้ว</option><option value="PENDING">รอตอบรับ</option></select></label>
 <label className="block text-sm">กำหนดต่ออายุ<select className={field} value={filters.due} onChange={e=>setFilters(x=>({...x,due:e.target.value}))}><option value="ALL">ทั้งหมด</option><option value="OVERDUE">หมดอายุแล้ว</option><option value="DUE30">ภายใน 30 วัน</option><option value="UNKNOWN">ยังไม่ทราบวันหมดอายุ</option></select></label>
 <label className="block text-sm">ประเภทเอกสาร<select className={field} value={filters.dueType} onChange={e=>setFilters(x=>({...x,dueType:e.target.value}))}><option value="ALL">ทั้งหมด</option>{['ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION'].map(k=><option key={k} value={k}>{complianceLabel(k)}</option>)}</select></label>
 <Button type="submit" disabled={busy}>ค้นหาและกรองรถทั้งหมด</Button><p className="text-xs">ค้นหาจากรถที่คุณมีสิทธิ์เท่านั้น ข้อมูลที่เจ้าของปิดจะไม่ใช้เป็นเงื่อนไขค้นหา</p></form>
 <Button disabled={busy} onClick={()=>{if(canLeave())void loadPortfolio(selected);}}>ตรวจสอบล่าสุด</Button></>}{frontOffice&&activeLink&&<Button className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(canLeave())setActiveLink(null);}}><ArrowLeft size={18}/> กลับรายการรถในความดูแล</Button>}
 {ready&&links.length===0&&<p>ยังไม่มีรถหรือคำเชิญ</p>}
 {customerGroups.map(group=><section key={group.label===null?'ungrouped':'customer:'+group.label} className="space-y-2">
 {frontOffice&&!activeLink&&<h3 className="font-semibold break-words">{group.label??'ยังไม่ระบุชื่อลูกค้า'}</h3>}
 {group.items.map(l=><article key={l.id} className="space-y-2 rounded-xl border border-border p-3">{frontOffice&&!activeLink?<button type="button" className="flex w-full items-center gap-3 text-left" onClick={()=>{if(canLeave())setActiveLink(l.id);}}><CarFront size={22}/><span className="min-w-0 flex-1 break-words font-semibold">{l.basic?[l.basic.make,l.basic.model,l.basic.year].filter(Boolean).join(' ')||'รถที่เชื่อมโยง':'รถที่เชื่อมโยง / คำขอ'}<span className="block text-xs font-normal text-muted-foreground">{stateLabel(l.state)}</span></span><ChevronRight size={18}/></button>:<><p className="font-semibold">{l.basic?[l.basic.make,l.basic.model,l.basic.year].filter(Boolean).join(' ')||'รถที่เชื่อมโยง':'รถที่เชื่อมโยง / คำขอ'}</p><p>{stateLabel(l.state)}</p><Scope selected={l.categories}/>
 {l.odometer!=null&&<p>เลขไมล์ {l.odometer.toLocaleString('th-TH')} กม.</p>}{l.lastService&&<p>เข้ารับบริการล่าสุด: {new Date(l.lastService).toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'})}</p>}{l.lastFuel&&<p>เติมน้ำมันล่าสุด: {l.lastFuel.litres??'ไม่ทราบ'} ลิตร</p>}
 {l.customerGroup&&<p className="text-xs">กลุ่ม: {l.customerGroup}</p>}{l.compliance?.map((d,i)=><p key={d.type+i}>{complianceLabel(d.type)}: {d.expiresOn??'ไม่ทราบวันหมดอายุ'}</p>)}
 {l.serviceHistory!=null&&<details><summary className="text-sm font-medium">ประวัติซ่อมบำรุงล่าสุด (ไม่เกิน 10 รายการ)</summary>{l.serviceHistory.length===0&&<p className="text-sm">ยังไม่มีประวัติที่แบ่งปัน</p>}{l.serviceHistory.map(s=><div key={s.id} className="border-b border-border py-2 text-sm"><p>{new Date(s.performedAt).toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'})} · {s.workType}</p>{s.parts.map((p,i)=><p key={i} className="text-xs">{p.description} {p.brand??''} {p.quantity??''}</p>)}</div>)}</details>}
 {l.state==='ACTIVE'&&<details><summary className="text-sm">จัดกลุ่มลูกค้า</summary><label className="block text-sm">ชื่อกลุ่ม<input className={field} maxLength={120} value={groupEdits[l.id]??l.customerGroup??''} onChange={e=>setGroupEdits(x=>({...x,[l.id]:e.target.value}))}/></label><Button disabled={busy} onClick={()=>void request('workspace',{action:'group',providerId:selected,linkId:l.id,group:groupEdits[l.id]??l.customerGroup??null}).then(j=>{if(j)void loadPortfolio(selected);})}>บันทึกกลุ่ม</Button></details>}
 {l.state==='ACTIVE'&&<ProviderFactEntry key={l.id} access={access} link={l} onSaved={()=>void loadPortfolio(selected)}/>}
 {l.state==='PENDING'&&l.awaiting==='PROVIDER'&&<Button disabled={busy} onClick={()=>{if(window.confirm('ตอบรับคำเชิญตามขอบเขตที่แสดง?'))void modify({action:'accept',linkId:l.id});}}>ตอบรับ</Button>}
 <Button disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(window.confirm('ยกเลิกการเชื่อมโยง?'))void modify({action:'revoke',linkId:l.id});}}>ยกเลิก</Button></>}</article>)}</section>)}
 {next&&(!frontOffice||!activeLink)&&<Button disabled={busy} onClick={()=>void loadPortfolio(selected,next)}>หน้าถัดไป</Button>}</>}
 </section>;
}
