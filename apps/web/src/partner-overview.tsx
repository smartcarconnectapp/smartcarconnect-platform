import {useEffect,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
type Partner={kind:'SERVICE_PROVIDER'|'FLEET_ORGANIZATION'|'INSURANCE_PARTNER';name:string;state:'DRAFT'|'ACTIVE'|'RETIRED';verification:'UNVERIFIED'|'VERIFIED'|'REJECTED'|null;insuranceKind:'INSURER'|'BROKER'|'OTHER'|null};
type Snapshot={status:'ready';asOf:string;minimumCohort:5;partners:Partner[];truncated:boolean;membersWithOpenSupport:number|null};
const types={SERVICE_PROVIDER:'ผู้ให้บริการดูแลรถ',FLEET_ORGANIZATION:'องค์กรและฟลีท',INSURANCE_PARTNER:'พาร์ตเนอร์ประกันภัย'};
const states={DRAFT:'ฉบับร่าง',ACTIVE:'ใช้งาน',RETIRED:'เลิกใช้งาน'};
const verification={UNVERIFIED:'ยังไม่ตรวจสอบ',VERIFIED:'ตรวจสอบแล้ว',REJECTED:'ไม่ผ่านการตรวจสอบ'};
const insurance={INSURER:'บริษัทประกันภัย',BROKER:'นายหน้าประกันภัย',OTHER:'ประเภทอื่น'};
const exact=(v:Record<string,unknown>,keys:string[])=>Object.keys(v).length===keys.length&&keys.every(k=>Object.prototype.hasOwnProperty.call(v,k));
export function parsePartnerOverview(value:unknown):Snapshot{
 if(!value||typeof value!=='object'||Array.isArray(value))throw Error('invalid overview');
 const d=value as Record<string,unknown>;
 if(!exact(d,['status','asOf','minimumCohort','partners','truncated','membersWithOpenSupport'])||d.status!=='ready'||typeof d.asOf!=='string'||!Number.isFinite(Date.parse(d.asOf))||d.minimumCohort!==5||!Array.isArray(d.partners)||d.partners.length>200||typeof d.truncated!=='boolean'||(d.truncated&&d.partners.length!==200))throw Error('invalid overview');
 if(d.membersWithOpenSupport!==null&&(typeof d.membersWithOpenSupport!=='number'||!Number.isSafeInteger(d.membersWithOpenSupport)||d.membersWithOpenSupport<5))throw Error('invalid support cohort');
 const partners=d.partners.map((p:unknown):Partner=>{
  if(!p||typeof p!=='object'||Array.isArray(p))throw Error('invalid partner');
  const r=p as Record<string,unknown>;
  if(!exact(r,['kind','name','state','verification','insuranceKind'])||!['SERVICE_PROVIDER','FLEET_ORGANIZATION','INSURANCE_PARTNER'].includes(String(r.kind))||typeof r.name!=='string'||r.name.length>400||!['DRAFT','ACTIVE','RETIRED'].includes(String(r.state)))throw Error('invalid partner');
  if(r.kind==='SERVICE_PROVIDER'?(!['UNVERIFIED','VERIFIED','REJECTED'].includes(String(r.verification))||r.insuranceKind!==null):r.verification!==null)throw Error('invalid verification');
  if(r.kind==='INSURANCE_PARTNER'?!['INSURER','BROKER','OTHER'].includes(String(r.insuranceKind)):r.insuranceKind!==null)throw Error('invalid partner type');
  return r as Partner;
 });
 return {status:'ready',asOf:d.asOf,minimumCohort:5,partners,truncated:d.truncated,membersWithOpenSupport:d.membersWithOpenSupport as number|null};
}
type State={token:string;accountId:string;phase:'loading'|'ready'|'denied'|'error';snapshot?:Snapshot};
// Mounted only when the coordinated owner-only API and navigation integration is delivered.
export function PartnerOverview({access}:{access:GarageAccess}){
 const [state,setState]=useState<State|null>(null),[refresh,setRefresh]=useState(0);
 const [filter,setFilter]=useState<Partner['kind']|'ALL'>('ALL');
 useEffect(()=>{
  const ctrl=new AbortController();let current=true;
  const update=(phase:State['phase'],snapshot?:Snapshot)=>{if(current)setState({token:access.token,accountId:access.accountId,phase,snapshot});};
  update('loading');setFilter('ALL');
  void fetch('/api/admin/partner-overview',{headers:{Authorization:'Bearer '+access.token},cache:'no-store',signal:ctrl.signal}).then(async response=>{
   if(response.status===401||response.status===403){update('denied');return;}
   if(!response.ok)throw Error('unavailable');
   update('ready',parsePartnerOverview(await response.json()));
  }).catch(()=>update('error'));
  return()=>{current=false;ctrl.abort();};
 },[access.token,access.accountId,refresh]);
 const current=state?.token===access.token&&state.accountId===access.accountId?state:null;
 const snapshot=current?.phase==='ready'?current.snapshot:undefined;
 const rows=snapshot?.partners.filter(p=>filter==='ALL'||p.kind===filter)??[];
 return <section aria-label="พาร์ตเนอร์และบริการ" className="admin-panel space-y-4">
 <div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="text-xl font-bold">พาร์ตเนอร์และบริการ</h2><p className="text-sm text-muted-foreground">ภาพรวมทะเบียนในระบบ ไม่ใช่การอนุมัติพาร์ตเนอร์หรือสิทธิ์เข้าถึงรถ</p></div><Button className="admin-secondary" disabled={!current||current.phase==='loading'} onClick={()=>{setState(null);setRefresh(x=>x+1);}}>โหลดข้อมูลใหม่</Button></div>
 {(!current||current.phase==='loading')&&<p role="status">กำลังโหลดข้อมูล</p>}
 {current?.phase==='denied'&&<p role="status">ไม่มีสิทธิ์ดูข้อมูลพาร์ตเนอร์</p>}
 {current?.phase==='error'&&<p role="status">ยังไม่สามารถโหลดข้อมูลได้ กรุณาลองใหม่</p>}
 {snapshot&&<><p className="text-xs text-muted-foreground">ข้อมูล ณ {new Date(snapshot.asOf).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})}</p>
 <label className="block text-sm">ประเภททะเบียน<select className="admin-input mt-1" value={filter} onChange={e=>setFilter(e.target.value as typeof filter)}><option value="ALL">ทั้งหมด</option>{Object.entries(types).map(([key,label])=><option key={key} value={key}>{label}</option>)}</select></label>
 {snapshot.truncated&&<p role="status" className="text-sm">แสดงเพียง 200 รายการแรก ตัวกรองใช้กับรายการที่โหลดเท่านั้น ไม่ใช่จำนวนทั้งหมด</p>}
 {rows.length===0&&<p>{snapshot.truncated?'ไม่พบในรายการที่โหลด':'ไม่มีรายการในทะเบียนที่เลือก'}</p>}
 <div className="grid gap-2 md:grid-cols-2">{rows.map((p,i)=><article key={i} className="min-w-0 rounded-xl border border-border p-3"><h3 className="break-words font-semibold">{p.name.trim()||'ไม่ระบุชื่อ'}</h3><p className="text-sm">{types[p.kind]} · {states[p.state]}</p>{p.verification&&<p className="text-xs">{verification[p.verification]}</p>}{p.insuranceKind&&<p className="text-xs">{insurance[p.insuranceKind]} · ไม่ใช่การรับรองใบอนุญาต</p>}</article>)}</div>
 <section className="rounded-xl border border-border p-3 space-y-1"><h3 className="font-semibold">ภาพรวมการขอความช่วยเหลือ</h3><p>สมาชิกที่มีคำขอเปิดอยู่: {snapshot.membersWithOpenSupport===null?'ไม่แสดง (กลุ่มข้อมูลขนาดเล็ก)':snapshot.membersWithOpenSupport.toLocaleString('th-TH')}</p><p className="text-xs text-muted-foreground">แสดงเฉพาะข้อมูลรวมที่ผ่านเกณฑ์ความเป็นส่วนตัว คำขอที่สมาชิกส่งโดยยินยอมแยกอยู่ในเมนูคำขอช่วยเหลือ ไม่ให้สิทธิ์เข้าถึงข้อมูลรถ</p></section></>}
 </section>;
}
