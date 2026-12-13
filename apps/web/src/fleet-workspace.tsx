
import {useContext,useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
import {FleetDriverRecord} from './fleet-driver-record';
import {ExpensePanel} from './expenses';
import {ServicePanel} from './services';
import {MaintenancePanel} from './maintenance';
import {VehicleConnections} from './partner-ecosystem';
import {PendingCapturePanel} from './pending-capture';
import {NavigationContext,useNavigationGuard} from './navigation';
const field='w-full min-w-0 rounded-xl border border-border bg-surface px-3 py-3 text-sm';
const roles:Record<string,string>={OWNER:'เจ้าของบริษัท',FLEET_MANAGER:'ผู้จัดการรถ',FINANCE:'ฝ่ายบัญชี',DRIVER:'พนักงานขับรถ'};
const states:Record<string,string>={ACTIVE:'ใช้งาน',PENDING:'รอตอบรับ',REVOKED:'ยกเลิกสิทธิ์',EXPIRED:'หมดอายุ'};
type Workspace={id:string;name:string;role:string;state:string;invitationId?:string;expiresAt?:string};
type Car={id:string;periodId:string;nickname?:string;make?:string;model?:string};
type Member={id:string;name?:string;accountCode:string;role:string;state:string};
type Assignment={id:string;membershipId:string;vehicleId:string;startsAt:string;endsAt?:string;revokedAt?:string};
type Garage={id:string;name:string};
type Reply={status:string;workspaces?:Workspace[];eligibleGarages?:Garage[];accountCode?:string;vehicles?:Car[];items?:Member[]|Assignment[];next?:string|null;role?:string};
const carLabel=(v:Car)=>v.nickname||[v.make,v.model].filter(Boolean).join(' ')||'รถบริษัท';
const memberLabel=(m:Member)=>m.name||'สมาชิก '+m.accountCode.slice(-8);
const activeAssignment=(a:Assignment)=>!a.revokedAt&&(!a.endsAt||Date.parse(a.endsAt)>Date.now());
function useFleet(access:GarageAccess){
 const [busy,setBusy]=useState(false),[error,setError]=useState('');
 const locked=useRef(false),alive=useRef(true),abort=useRef<AbortController|null>(null);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;abort.current?.abort();};},[access.token]);
 useNavigationGuard(busy);
 async function request(payload:Record<string,unknown>):Promise<Reply|null>{
  if(locked.current)return null;locked.current=true;setBusy(true);setError('');
  const ctrl=new AbortController();abort.current=ctrl;
  try{const r=await fetch('/api/fleet/workspace',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error(r.status===403?'ไม่มีสิทธิ์ในบริษัทนี้':r.status===409?'รายการเปลี่ยนแปลงหรือมีอยู่แล้ว กรุณาตรวจสอบล่าสุด':r.status===400?'ตรวจสอบข้อมูลที่กรอก':'ยังไม่สามารถยืนยันผลได้ กรุณาตรวจสอบล่าสุด');
   const j=await r.json() as Reply;if(j.status!=='ready')throw Error('ข้อมูลไม่พร้อม');return alive.current&&!ctrl.signal.aborted?j:null;
  }catch(e){if(alive.current&&!ctrl.signal.aborted)setError(e instanceof Error?e.message:'ไม่สามารถโหลดได้');return null;}finally{locked.current=false;if(alive.current)setBusy(false);}
 }
 return {request,busy,error};
}
export function FleetWorkspace({access}:{access:GarageAccess}){
 const {request,busy,error}=useFleet(access);const {canLeave}=useContext(NavigationContext);
 const [workspaces,setWorkspaces]=useState<Workspace[]>([]),[eligible,setEligible]=useState<Garage[]>([]),[account,setAccount]=useState(''),[selected,setSelected]=useState(''),[ready,setReady]=useState(false),[name,setName]=useState(''),[reuse,setReuse]=useState('');
 const createId=useRef(crypto.randomUUID());
 async function load(){setReady(false);setWorkspaces([]);setEligible([]);const r=await request({action:'workspaces'});if(!r||!Array.isArray(r.workspaces)){setSelected('');return;}setWorkspaces(r.workspaces);setEligible(r.eligibleGarages??[]);setAccount(r.accountCode??'');setSelected(x=>r.workspaces!.some(w=>w.id===x&&w.state==='ACTIVE')?x:r.workspaces!.filter(w=>w.state==='ACTIVE').length===1?r.workspaces!.find(w=>w.state==='ACTIVE')!.id:'');setReady(true);}
 useEffect(()=>{void load();},[access.token]);
 async function create(){const r=await request({action:'register',organizationId:createId.current,name:name.trim(),existingGarageId:reuse||null});if(r){setName('');setReuse('');createId.current=crypto.randomUUID();await load();}}
 async function respond(w:Workspace,action:'accept'|'decline'){if(action==='decline'&&!window.confirm('ปฏิเสธคำเชิญนี้?'))return;const r=await request({action,organizationId:w.id,invitationId:w.invitationId});if(r)await load();}
 const current=workspaces.find(w=>w.id===selected&&w.state==='ACTIVE');
 return <section aria-label="รถบริษัท" className="space-y-4 rounded-2xl border border-border bg-surface p-4">
  <h2 className="text-lg font-bold">รถบริษัท</h2><p className="text-sm text-muted-foreground">แยกรถบริษัทจากรถส่วนตัว ใช้บัญชีเดิมได้ทุกบทบาท</p>
  <Button type="button" disabled={busy} onClick={()=>{if(canLeave())void load();}}>ตรวจสอบบริษัทและคำเชิญ</Button>{error&&<p role="alert">{error}</p>}
  {ready&&<><details><summary className="text-sm">รหัสบัญชีสำหรับรับคำเชิญ</summary><p className="break-all select-all text-xs">{account}</p><p className="text-xs">ต้องตอบรับคำเชิญด้วยตนเองก่อนจึงจะมีสิทธิ์</p></details>
  {workspaces.filter(w=>w.state==='PENDING').map(w=><article key={w.id} className="space-y-2 rounded-xl bg-accent p-3"><p className="font-medium">คำเชิญจาก {w.name}</p><p className="text-sm">{roles[w.role]??w.role}</p><Button disabled={busy} onClick={()=>void respond(w,'accept')}>ตอบรับคำเชิญบริษัท</Button> <Button disabled={busy} onClick={()=>void respond(w,'decline')}>ปฏิเสธคำเชิญ</Button></article>)}
  {workspaces.filter(w=>w.state==='ACTIVE').length>0&&<label className="block text-sm">เลือกบริษัท<select className={field} value={selected} disabled={busy} onChange={e=>{if(canLeave())setSelected(e.target.value);}}><option value="">เลือกพื้นที่ทำงาน</option>{workspaces.filter(w=>w.state==='ACTIVE').map(w=><option key={w.id} value={w.id}>{w.name} · {roles[w.role]}</option>)}</select></label>}
  {current&&<Company key={access.accountId+':'+current.id+':'+current.role} access={access} workspace={current} onInvalid={()=>{setSelected('');void load();}}/>}
  <details><summary className="font-medium">สร้างพื้นที่รถบริษัท</summary><form className="space-y-2 py-2" onSubmit={e=>{e.preventDefault();void create();}}>
   {eligible.length>0&&<label className="block text-sm">ใช้ธุรกิจที่มีอยู่หรือสร้างใหม่<select className={field} value={reuse} onChange={e=>{setReuse(e.target.value);setName(eligible.find(g=>g.id===e.target.value)?.name??'');createId.current=crypto.randomUUID();}}><option value="">สร้างบริษัทใหม่</option>{eligible.map(g=><option key={g.id} value={g.id}>{g.name}</option>)}</select></label>}
   <label className="block text-sm">ชื่อบริษัท<input className={field} value={name} required maxLength={120} onChange={e=>{setName(e.target.value);createId.current=crypto.randomUUID();}}/></label><Button type="submit" disabled={busy||!name.trim()}>สร้างพื้นที่บริษัท</Button>
  </form></details></>}
 </section>;
}
function Company({access,workspace,onInvalid}:{access:GarageAccess;workspace:Workspace;onInvalid:()=>void}){
 const {request,busy,error}=useFleet(access);const {canLeave}=useContext(NavigationContext);
 const [opened,setOpened]=useState<string|null>(null),[openedMode,setOpenedMode]=useState<'expense'|'service'|'quick'|'plan'|'tax'|'insurance'|'connections'|'evidence'>('expense');
 const [cars,setCars]=useState<Car[]>([]),[members,setMembers]=useState<Member[]>([]),[assignments,setAssignments]=useState<Assignment[]>([]),[ready,setReady]=useState(false);
 const [nextCars,setNextCars]=useState<string|null>(null),[nextMembers,setNextMembers]=useState<string|null>(null),[nextAssignments,setNextAssignments]=useState<string|null>(null);
 const [tab,setTab]=useState<'cars'|'people'|'assign'>('cars'),[carForm,setCarForm]=useState({make:'',model:'',nickname:''}),[target,setTarget]=useState(''),[role,setRole]=useState('DRIVER'),[driver,setDriver]=useState(''),[car,setCar]=useState(''),[endAt,setEndAt]=useState('');
 const vehicleKey=useRef(crypto.randomUUID()),inviteKey=useRef(crypto.randomUUID()),assignmentKey=useRef(crypto.randomUUID());
 const canManage=workspace.role==='OWNER'||workspace.role==='FLEET_MANAGER';
 const alive=useRef(true);useEffect(()=>{alive.current=true;return()=>{alive.current=false;};},[]);
 async function get(action:string,after?:string){return request({action,organizationId:workspace.id,after:after??null});}
 async function load(){
  setReady(false);setOpened(null);setCars([]);setMembers([]);setAssignments([]);setNextCars(null);setNextMembers(null);setNextAssignments(null);
  const v=await get('vehicles');if(!v||!alive.current||!Array.isArray(v.vehicles))return;
  if(v.role!==workspace.role){onInvalid();return;}setCars(v.vehicles);setNextCars(v.next??null);
  if(canManage){const m=await get('members');if(!m||!alive.current||!Array.isArray(m.items))return;setMembers(m.items as Member[]);setNextMembers(m.next??null);
   const a=await get('assignments');if(!a||!alive.current||!Array.isArray(a.items))return;setAssignments(a.items as Assignment[]);setNextAssignments(a.next??null);}
  setReady(true);
 }
 useEffect(()=>{void load();},[access.token,workspace.id]);
 async function more(action:'vehicles'|'members'|'assignments',after:string){const r=await get(action,after);if(!r)return;if(action==='vehicles'&&Array.isArray(r.vehicles)){setCars(x=>[...x,...r.vehicles!]);setNextCars(r.next??null);}else if(action==='members'&&Array.isArray(r.items)){setMembers(x=>[...x,...r.items as Member[]]);setNextMembers(r.next??null);}else if(action==='assignments'&&Array.isArray(r.items)){setAssignments(x=>[...x,...r.items as Assignment[]]);setNextAssignments(r.next??null);}}
 async function mutate(payload:Record<string,unknown>,done?:()=>void){const r=await request({organizationId:workspace.id,...payload});if(r){done?.();await load();}}
 const drivers=members.filter(m=>m.role==='DRIVER'&&m.state==='ACTIVE');
 return <div aria-label="พื้นที่บริษัท" className="space-y-3 rounded-xl border border-border p-3">
  <h3 className="break-words text-base font-semibold">{workspace.name}</h3><p className="text-xs">{roles[workspace.role]}</p><Button disabled={busy} onClick={()=>{if(canLeave())void load();}}>โหลดข้อมูลบริษัทล่าสุด</Button>{error&&<p role="alert">{error}</p>}{!ready&&!error&&<p role="status">กำลังตรวจสอบข้อมูลและสิทธิ์</p>}
  {ready&&<>{canManage&&<nav aria-label="เมนูบริษัท" className="grid grid-cols-3 gap-2">{([['cars','รถ'],['people','สมาชิก'],['assign','มอบหมายรถ']] as const).map(([k,label])=><Button key={k} aria-pressed={tab===k} className={tab===k?'':'bg-surface text-action-ink ring-1 ring-border'} disabled={busy} onClick={()=>{if(canLeave()){setOpened(null);setTab(k);}}}>{label}</Button>)}</nav>}
  {tab==='cars'&&<div className="space-y-2"><h4 className="font-medium">{workspace.role==='DRIVER'?'รถที่ได้รับมอบหมาย':'รถในบริษัท'}</h4>{!cars.length&&<p className="text-sm">ยังไม่มีรถในรายการ</p>}{cars.map(v=><article key={v.id} className="space-y-2 rounded-xl bg-accent p-3"><p className="break-words font-medium">{carLabel(v)}</p>{v.nickname&&<p className="text-sm">{[v.make,v.model].filter(Boolean).join(' ')}</p>}{(workspace.role==='OWNER'||workspace.role==='FINANCE')&&(opened!==v.id||openedMode!=='expense')&&<Button disabled={busy} onClick={()=>{if(canLeave()){setOpenedMode('expense');setOpened(v.id);}}}>ดูค่าใช้จ่ายรถบริษัท</Button>}{['DRIVER','OWNER','FLEET_MANAGER'].includes(workspace.role)&&(opened!==v.id||openedMode!=='quick')&&<Button disabled={busy} onClick={()=>{if(canLeave()){setOpenedMode('quick');setOpened(v.id);}}}>บันทึกการใช้งานรถ</Button>}{opened===v.id&&openedMode==='quick'&&['DRIVER','OWNER','FLEET_MANAGER'].includes(workspace.role)&&<FleetDriverRecord key={access.accountId+':'+v.id+':'+v.periodId+':'+workspace.role} access={access} vehicleId={v.id} periodId={v.periodId} role={workspace.role} onClose={()=>setOpened(null)}/>}
 {['DRIVER','OWNER','FINANCE'].includes(workspace.role)&&(opened!==v.id||openedMode!=='evidence')&&<Button disabled={busy} onClick={()=>{if(canLeave()){setOpenedMode('evidence');setOpened(v.id);}}}>{workspace.role==='DRIVER'?'ถ่ายภาพไว้ก่อน':'ตรวจสอบภาพหลักฐาน'}</Button>}
 {opened===v.id&&openedMode==='evidence'&&['DRIVER','OWNER','FINANCE'].includes(workspace.role)&&<><Button onClick={()=>{if(canLeave())setOpened(null);}}>ปิดภาพหลักฐาน</Button><PendingCapturePanel key={access.accountId+':'+v.id+':'+v.periodId+':'+workspace.role} access={access} vehicleId={v.id} fleetMode={workspace.role==='DRIVER'?'driver':'reviewer'} onReviewChange={()=>{}} renderEntry={(work,saved)=>workspace.role==='DRIVER'&&work!=='tax'&&work!=='insurance'?<FleetDriverRecord access={access} vehicleId={v.id} periodId={v.periodId} captureWork={work} onSaved={saved}/>:null}/></>}
 {workspace.role==='OWNER'&&(opened!==v.id||openedMode!=='service')&&<Button disabled={busy} onClick={()=>{if(canLeave()){setOpenedMode('service');setOpened(v.id);}}}>ดูประวัติซ่อมรถบริษัท</Button>}
 {canManage&&(['plan','tax','insurance'] as const).map(mode=>(opened!==v.id||openedMode!==mode)&&<Button key={mode} disabled={busy} onClick={()=>{if(canLeave()){setOpenedMode(mode);setOpened(v.id);}}}>{mode==='plan'?'แผนดูแลรถบริษัท':mode==='tax'?'ภาษี / พ.ร.บ. / ตรวจสภาพ':'ประกันภัยรถบริษัท'}</Button>)}
 {workspace.role==='OWNER'&&(opened!==v.id||openedMode!=='connections')&&<Button disabled={busy} onClick={()=>{if(canLeave()){setOpenedMode('connections');setOpened(v.id);}}}>ผู้ให้บริการรถบริษัท</Button>}
 {opened===v.id&&openedMode==='connections'&&workspace.role==='OWNER'&&<><Button onClick={()=>{if(canLeave())setOpened(null);}}>ปิดผู้ให้บริการ</Button><VehicleConnections key={access.accountId+':'+v.id+':'+v.periodId} access={access} vehicleId={v.id}/></>}
 {opened===v.id&&openedMode==='service'&&workspace.role==='OWNER'&&<><Button onClick={()=>{if(canLeave())setOpened(null);}}>ปิดประวัติซ่อม</Button><ServicePanel access={access} vehicleId={v.id} vehicleName={carLabel(v)} refreshRevision={0} onSaved={()=>{}}/></>}
 {opened===v.id&&canManage&&(['plan','tax','insurance'] as const).some(mode=>mode===openedMode)&&<><Button onClick={()=>{if(canLeave())setOpened(null);}}>ปิดข้อมูลดูแลรถ</Button>{workspace.role==='OWNER'?<MaintenancePanel key={v.id+openedMode} access={access} vehicleId={v.id} vehicleName={carLabel(v)} refreshRevision={0} onSaved={()=>{}} mode={openedMode as 'plan'|'tax'|'insurance'}/>:<FleetCareSummary key={v.id+openedMode} access={access} vehicleId={v.id} periodId={v.periodId} mode={openedMode as 'plan'|'tax'|'insurance'}/>}</>}
 {opened===v.id&&openedMode==='expense'&&['OWNER','FINANCE'].includes(workspace.role)&&<><Button onClick={()=>{if(canLeave())setOpened(null);}}>ปิดรายงานค่าใช้จ่าย</Button><ExpensePanel access={access} vehicleId={v.id} vehicleName={carLabel(v)} refreshRevision={0} readOnly fleet/></>}</article>)}{nextCars&&<Button disabled={busy} onClick={()=>void more('vehicles',nextCars)}>โหลดรถเพิ่มเติม</Button>}
  {canManage&&<details><summary>เพิ่มรถบริษัท</summary><form className="space-y-2 py-2" onSubmit={e=>{e.preventDefault();void mutate({action:'addVehicle',vehicleId:vehicleKey.current,...carForm},()=>{setCarForm({make:'',model:'',nickname:''});vehicleKey.current=crypto.randomUUID();});}}>{([['make','ยี่ห้อรถบริษัท'],['model','รุ่นรถบริษัท'],['nickname','ชื่อเรียกรถบริษัท']] as const).map(([k,label])=><label className="block text-sm" key={k}>{label}<input className={field} value={carForm[k]} maxLength={120} onChange={e=>{setCarForm(x=>({...x,[k]:e.target.value}));vehicleKey.current=crypto.randomUUID();}}/></label>)}<Button type="submit" disabled={busy||!(carForm.make.trim()||carForm.model.trim())}>บันทึกรถบริษัท</Button></form></details>}</div>}
  {canManage&&tab==='people'&&<div className="space-y-2"><h4 className="font-medium">สมาชิกบริษัท</h4>{members.map(m=><article key={m.id} className="space-y-2 rounded-xl bg-accent p-3"><p className="break-words font-medium">{memberLabel(m)}</p><p className="text-sm">{roles[m.role]} · {states[m.state]??m.state}</p>{m.role!=='OWNER'&&['ACTIVE','PENDING','EXPIRED'].includes(m.state)&&<Button disabled={busy} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์สมาชิกและการมอบหมายรถ? ประวัติเดิมจะยังอยู่'))void mutate({action:'revoke',membershipId:m.id});}}>ยกเลิกสิทธิ์สมาชิก</Button>}</article>)}{nextMembers&&<Button disabled={busy} onClick={()=>void more('members',nextMembers)}>โหลดสมาชิกเพิ่มเติม</Button>}
  <form className="space-y-2" onSubmit={e=>{e.preventDefault();void mutate({action:'invite',recipientCode:target.trim(),invitationId:inviteKey.current,role},()=>{setTarget('');inviteKey.current=crypto.randomUUID();});}}><label className="block text-sm">รหัสบัญชีสมาชิก<input className={field} value={target} maxLength={36} required onChange={e=>{setTarget(e.target.value);inviteKey.current=crypto.randomUUID();}}/></label><label className="block text-sm">บทบาทสมาชิก<select className={field} value={role} onChange={e=>{setRole(e.target.value);inviteKey.current=crypto.randomUUID();}}><option value="DRIVER">พนักงานขับรถ</option>{workspace.role==='OWNER'&&<><option value="FLEET_MANAGER">ผู้จัดการรถ</option><option value="FINANCE">ฝ่ายบัญชี</option></>}</select></label><Button type="submit" disabled={busy||!target.trim()}>ส่งคำเชิญสมาชิก</Button></form></div>}
  {canManage&&tab==='assign'&&<div className="space-y-2"><h4 className="font-medium">มอบหมายรถให้พนักงาน</h4><form className="space-y-2" onSubmit={e=>{e.preventDefault();void mutate({action:'assign',membershipId:driver,vehicleId:car,assignmentId:assignmentKey.current,endsAt:endAt?new Date(endAt).toISOString():null},()=>{setDriver('');setCar('');setEndAt('');assignmentKey.current=crypto.randomUUID();});}}><label className="block text-sm">เลือกพนักงานขับรถ<select className={field} value={driver} onChange={e=>{setDriver(e.target.value);assignmentKey.current=crypto.randomUUID();}}><option value="">เลือกพนักงานที่ตอบรับแล้ว</option>{drivers.map(d=><option key={d.id} value={d.id}>{memberLabel(d)}</option>)}</select></label><label className="block text-sm">เลือกรถบริษัท<select className={field} value={car} onChange={e=>{setCar(e.target.value);assignmentKey.current=crypto.randomUUID();}}><option value="">เลือกรถ</option>{cars.map(v=><option key={v.id} value={v.id}>{carLabel(v)}</option>)}</select></label><label className="block text-sm">สิ้นสุดการมอบหมาย (ไม่บังคับ)<input className={field} type="datetime-local" value={endAt} onChange={e=>{setEndAt(e.target.value);assignmentKey.current=crypto.randomUUID();}}/></label><Button type="submit" disabled={busy||!driver||!car||(!!endAt&&!(Date.parse(endAt)>Date.now()))}>ยืนยันมอบหมายรถ</Button></form>
  {nextCars&&<Button disabled={busy} onClick={()=>void more('vehicles',nextCars)}>โหลดรถเพิ่มเติม</Button>}{nextMembers&&<Button disabled={busy} onClick={()=>void more('members',nextMembers)}>โหลดสมาชิกเพิ่มเติม</Button>}
  {assignments.map(a=>{const v=cars.find(x=>x.id===a.vehicleId),m=members.find(x=>x.id===a.membershipId);return <article key={a.id} className="space-y-2 rounded-xl bg-accent p-3"><p className="break-words">{v?carLabel(v):'รถบริษัท '+a.vehicleId.slice(-8)}</p><p className="text-sm">{m?memberLabel(m):'สมาชิก '+a.membershipId.slice(-8)} · {activeAssignment(a)?'ได้รับมอบหมาย':'สิ้นสุดแล้ว'}</p>{activeAssignment(a)&&<Button disabled={busy} onClick={()=>{if(window.confirm('สิ้นสุดการมอบหมายรถนี้?'))void mutate({action:'endAssignment',assignmentId:a.id});}}>ยกเลิกมอบหมายรถ</Button>}</article>;})}{nextAssignments&&<Button disabled={busy} onClick={()=>void more('assignments',nextAssignments)}>โหลดการมอบหมายเพิ่มเติม</Button>}</div>}</>}
 </div>;
}

// Managers receive only the canonical nonfinancial care projection, never full policy/payment data.
function FleetCareSummary({access,vehicleId,periodId,mode}:{access:GarageAccess;vehicleId:string;periodId:string;mode:'plan'|'tax'|'insurance'}){
 const [data,setData]=useState<{items:{code:string;name:string;state:string;dueDate?:string|null;dueKm?:number|null}[];documents:{type:string;state:string;expiresOn?:string|null}[]}|null>(null),[error,setError]=useState('');
 useEffect(()=>{const c=new AbortController();setData(null);setError('');void (async()=>{try{const r=await fetch('/api/maintenance/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list'}}),cache:'no-store',signal:c.signal});const j=await r.json();if(!r.ok||j.status!=='ready'||j.vehicleId!==vehicleId||j.periodId!==periodId||!Array.isArray(j.items)||!Array.isArray(j.documents))throw Error('ไม่สามารถอ่านข้อมูลดูแลรถ');if(!c.signal.aborted)setData(j);}catch{if(!c.signal.aborted)setError('ไม่สามารถอ่านข้อมูลดูแลรถ');}})();return()=>c.abort();},[access.token,vehicleId,periodId]);
 const label:Record<string,string>={UNKNOWN:'ไม่ทราบ',NOT_DUE:'ยังไม่ถึงกำหนด',DUE_SOON:'ใกล้ถึงกำหนด',DUE:'ถึงกำหนด',INSPECT:'ควรตรวจสอบ',EXPIRED:'หมดอายุ',EXPIRING:'ใกล้หมดอายุ',CURRENT:'ยังไม่หมดอายุ',FUTURE:'ยังไม่เริ่มมีผล'};
 const docs:Record<string,string>={ROAD_TAX:'ภาษี',COMPULSORY_INSURANCE:'พ.ร.บ.',INSPECTION:'ตรวจสภาพ',VOLUNTARY_INSURANCE:'ประกันภัย'};
 return <section aria-label="สถานะดูแลรถบริษัท" className="space-y-2 rounded-xl border border-border p-3">{error&&<p role="alert">{error}</p>}{!data&&!error&&<p role="status">กำลังอ่านข้อมูล</p>}{data&&mode==='plan'&&data.items.map(t=><div key={t.code}><b>{t.name}</b><p>{label[t.state]??'ไม่ทราบ'} · {t.dueKm!=null?t.dueKm.toLocaleString('th-TH')+' กม. ':''}{t.dueDate??''}</p></div>)}{data&&mode!=='plan'&&Object.entries(docs).filter(([k])=>mode==='insurance'?k==='VOLUNTARY_INSURANCE':k!=='VOLUNTARY_INSURANCE').map(([k,n])=>{const rows=data.documents.filter(d=>d.type===k);return <div key={k}><b>{n}</b>{rows.length?rows.map((d,i)=><p key={i}>{label[d.state]??'ไม่ทราบ'} · {d.expiresOn??'ไม่ระบุ'}</p>):<p>ยังไม่ทราบวันหมดอายุ</p>}</div>;})}</section>;
}
