import {useContext,useEffect,useRef,useState,type ReactNode} from 'react';
import {CarFront,ChevronRight,Copy,Settings,ArrowLeft,Gauge,Fuel,Wallet,Wrench,CalendarCheck} from 'lucide-react';
import {Button} from './components/ui/button';
import {ActivityWorkspaceMenu} from './activity-workspace-menu';
import type {GarageAccess} from './identity';
import {NavigationContext,useNavigationGuard} from './navigation';
import {UsagePanel} from './usage';
import {ExpensePanel} from './expenses';
import {ServicePanel} from './services';
type CareStatus={items:{code:string;name:string;state:string;dueDate:string|null;dueKm:number|null}[];documents:{type:string;expiresOn:string|null;state:string}[]};
const states:Record<string,string>={DUE:'ถึงกำหนด',DUE_SOON:'ใกล้ถึงกำหนด',NOT_DUE:'ยังไม่ถึงกำหนด',UNKNOWN:'ยังไม่ทราบ',EXPIRED:'หมดอายุ',EXPIRING:'ใกล้หมดอายุ',CURRENT:'ยังไม่หมดอายุ',FUTURE:'ยังไม่เริ่ม'};
const docs:Record<string,string>={ROAD_TAX:'ภาษีรถ',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย',INSPECTION:'ตรวจสภาพ'};
function SharedCare({access,vehicleId,periodId}:{access:GarageAccess;vehicleId:string;periodId?:string}){
 const [data,setData]=useState<CareStatus|null>(null),[error,setError]=useState(false),[retry,setRetry]=useState(0);
 useEffect(()=>{const ctrl=new AbortController();setData(null);setError(false);
 void (async()=>{try{const r=await fetch('/api/maintenance/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list'}}),cache:'no-store',signal:ctrl.signal});if(!r.ok)throw Error();const j=await r.json();if(j.status!=='ready'||j.vehicleId!==vehicleId||j.periodId!==periodId||!Array.isArray(j.items)||!Array.isArray(j.documents))throw Error();if(!ctrl.signal.aborted)setData(j);}catch{if(!ctrl.signal.aborted)setError(true);}})();return()=>ctrl.abort();},[access.token,vehicleId,periodId,retry]);
 return <section aria-label="สถานะดูแลรถร่วมกัน" className="space-y-2"><h3 className="font-semibold">สถานะดูแลรถ</h3><p className="text-xs text-muted-foreground">ดูเฉพาะกำหนดดูแลรถ ไม่แสดงข้อมูลกรมธรรม์หรือเอกสารส่วนตัว</p>
 {error&&<p role="alert">ไม่สามารถอ่านสถานะรถที่แชร์ได้</p>}{!data&&!error&&<p>กำลังโหลดสถานะ</p>}
 <Button disabled={!data&&!error} onClick={()=>setRetry(n=>n+1)}>อัปเดตสถานะดูแลรถ</Button>
 {data?.items.map(x=><article key={x.code} className="rounded-xl border border-border p-3"><b>{x.name}</b><p>{states[x.state]??'ยังไม่ทราบ'}{x.dueKm!=null?' · '+x.dueKm.toLocaleString('th-TH')+' กม.':''}{x.dueDate?' · '+x.dueDate:''}</p></article>)}
 {Object.entries(docs).map(([type,label])=><article key={type} className="rounded-xl border border-border p-3"><b>{label}</b>{data&&(!data.documents.some(d=>d.type===type)?<p>ยังไม่ระบุ</p>:data.documents.filter(d=>d.type===type).map((d,i)=><p key={i}>{states[d.state]??'ยังไม่ทราบ'} {d.expiresOn??''}</p>))}</article>)}</section>;
}
type Role='VIEWER'|'EDITOR';
type Share={inviteId:string;vehicleId:string;periodId?:string;title:string;role:Role;expiresAt?:string;recipientCode?:string;state?:'PENDING'|'ACTIVE'};
type Snapshot={status:'ready';incoming:Share[];shared:Share[];outgoing:Share[]};
const roleLabel=(role:Role)=>role==='EDITOR'?'ช่วยบันทึกข้อมูล':'ดูข้อมูลเท่านั้น';
const input='w-full rounded-xl border border-border bg-surface p-3';
export function FamilyPanel({access,owned,renderPersonal,renderOwnedCard,onAddVehicle,legacyOnly=false}:{access:GarageAccess;owned:{id:string;title:string}[];renderPersonal:(familyIds:Set<string>,hasReceived:boolean,detailOpen:boolean)=>ReactNode;renderOwnedCard:(id:string)=>ReactNode;onAddVehicle:()=>void;legacyOnly?:boolean}){
 const {canLeave}=useContext(NavigationContext);
 const [manage,setManage]=useState(false),[copied,setCopied]=useState(false),[data,setData]=useState<Snapshot|null>(null),[vehicle,setVehicle]=useState(''),[recipient,setRecipient]=useState(''),[role,setRole]=useState<Role>('VIEWER'),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[chosen,setChosen]=useState(''),[work,setWork]=useState<'odometer'|'energy'|'expense'|'service'|'care'|null>(null),[revision,setRevision]=useState(0);
 const seq=useRef(0),lock=useRef(false),abort=useRef<AbortController|null>(null),pending=useRef<Record<string,unknown>|null>(null);
 // List refreshes are abortable; pending mutations remain guarded until confirmed.
 useNavigationGuard(!!pending.current);
 async function call(payload:Record<string,unknown>){
  if(lock.current)return false;lock.current=true;const n=++seq.current;const controller=new AbortController();abort.current=controller;setBusy(true);setMessage('');
  try{
   const r=await fetch('/api/family',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:controller.signal});
   if(n!==seq.current)return false;
   if(!r.ok){if(r.status===401||r.status===403){setData(null);setChosen('');setWork(null);}if([400,401,403,409].includes(r.status))pending.current=null;throw Error(r.status===409?'คำเชิญหมดอายุหรือมีสิทธิ์อยู่แล้ว กรุณาอัปเดต':r.status===403?'ไม่สามารถดำเนินการกับสิทธิ์นี้ได้':'ยังไม่ยืนยันผล กรุณาตรวจสอบและลองรายการเดิม');}
   const j=await r.json() as Snapshot;if(j.status!=='ready'||!Array.isArray(j.incoming)||!Array.isArray(j.shared)||!Array.isArray(j.outgoing))throw Error('ข้อมูลครอบครัวยังไม่พร้อม');
   if(n!==seq.current)return false;setData(j);if(payload.action!=='list')pending.current=null;return true;
  }catch(e){if(n===seq.current){if(payload.action==='list'){setData(null);setChosen('');setWork(null);}setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่ยืนยันผล');}return false;}
  finally{if(n===seq.current){setBusy(false);lock.current=false;}}
 }
 useEffect(()=>{setData(null);setChosen('');setWork(null);setManage(false);setCopied(false);pending.current=null;void call({action:'list'});
  const refresh=()=>{if(document.visibilityState==='visible'&&!lock.current)void call({action:'list'});};window.addEventListener('focus',refresh);document.addEventListener('visibilitychange',refresh);
  return()=>{++seq.current;abort.current?.abort();lock.current=false;window.removeEventListener('focus',refresh);document.removeEventListener('visibilitychange',refresh);};
 },[access.token]);
 async function mutate(payload:Record<string,unknown>){if(!canLeave()||lock.current)return;if(pending.current&&JSON.stringify(pending.current)!==JSON.stringify(payload)){setMessage('กรุณาตรวจสอบผลรายการเดิมก่อน');return;}pending.current=payload;await call(payload);}
 const selected=data?.shared.find(x=>x.inviteId===chosen);
 const readOnly=selected?.role==='VIEWER';
 const ownedIds=new Set(owned.map(v=>v.id));
 const familyIds=new Set((data?.outgoing??[]).filter(x=>x.state==='ACTIVE'&&ownedIds.has(x.vehicleId)).map(x=>x.vehicleId));
 const received=data?.shared??[];
 const hasFamily=familyIds.size>0||received.length>0;
 async function copyCode(){try{await navigator.clipboard.writeText(access.accountId);setCopied(true);}catch{setCopied(false);setMessage('แตะรหัสสมาชิกค้างไว้เพื่อคัดลอก');}}
 return <>
 {renderPersonal(familyIds,received.length>0,!!selected)}
 <section aria-label="สิทธิ์แชร์รถเดิม" className="space-y-3">
 <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="text-xl font-bold">สิทธิ์แชร์รถเดิม {data&&data.incoming.length>0?'· คำเชิญ '+data.incoming.length:''}</h2>
 {!selected&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" aria-expanded={manage} onClick={()=>{if(canLeave()){setManage(x=>!x);setCopied(false);}}}><Settings size={17}/> {manage?'ปิดการจัดการ':'จัดการสมาชิก'}</Button>}</div>
 {message&&<p role="alert" className="text-sm text-error">{message}</p>}
 {pending.current&&<Button disabled={busy} onClick={()=>void call(pending.current!)}>ตรวจสอบ / ส่งรายการเดิม</Button>}
  {selected?<div className="space-y-3" key={selected.inviteId+':'+selected.role}>
 <Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(canLeave()){if(work)setWork(null);else setChosen('');window.scrollTo(0,0);}}}><ArrowLeft size={17}/>{work?'กลับเมนูรถ':'กลับรายการรถที่แชร์'}</Button><h3 className="font-semibold">{selected.title}</h3><p className="text-sm">{roleLabel(selected.role)}</p>
 {!work&&<ActivityWorkspaceMenu actions={[{id:'odometer',label:'เลขไมล์',Icon:Gauge},{id:'energy',label:'เติมเชื้อเพลิง',Icon:Fuel},{id:'expense',label:'ค่าใช้จ่าย',Icon:Wallet},{id:'service',label:'ประวัติซ่อมบำรุง',Icon:Wrench},{id:'care',label:'สถานะดูแลรถ',Icon:CalendarCheck}] as const} onSelect={id=>{if(canLeave())setWork(id);}}/>}
 {(work==='odometer'||work==='energy')&&<UsagePanel key={work} mode={work} access={access} vehicleId={selected.vehicleId} vehicleName={selected.title} readOnly={readOnly} shared refreshRevision={revision} onSaved={()=>setRevision(n=>n+1)}/>}
 {work==='expense'&&<ExpensePanel access={access} vehicleId={selected.vehicleId} vehicleName={selected.title} shared readOnly={readOnly} refreshRevision={revision} onSaved={()=>setRevision(n=>n+1)}/>}
 {work==='care'&&<SharedCare access={access} vehicleId={selected.vehicleId} periodId={selected.periodId}/>}
 {work==='service'&&<ServicePanel access={access} vehicleId={selected.vehicleId} vehicleName={selected.title} shared readOnly={readOnly} refreshRevision={revision} onSaved={()=>setRevision(n=>n+1)}/>}

 </div>:<>
  {data?.incoming.map(x=><article key={x.inviteId} className="border border-border rounded-xl p-3 space-y-2"><b>คำเชิญ · {x.title}</b><p>{roleLabel(x.role)}</p><Button disabled={busy} onClick={()=>void mutate({action:'accept',inviteId:x.inviteId})}>ยอมรับคำเชิญ</Button><Button disabled={busy} onClick={()=>void mutate({action:'revoke',inviteId:x.inviteId})}>ปฏิเสธ</Button></article>)}

 {!legacyOnly&&owned.filter(v=>familyIds.has(v.id)).map(v=><div key={v.id} className="space-y-1">{renderOwnedCard(v.id)}<p className="px-3 text-xs text-action-ink">เจ้าของรถ · แชร์กับครอบครัว</p></div>)}
 {received.map(x=><article key={x.inviteId}><button type="button" className="w-full rounded-2xl border border-border bg-surface px-3 py-3 text-left focus-visible:outline-2 focus-visible:outline-offset-2" onClick={()=>{if(canLeave()){setChosen(x.inviteId);setWork(null);setManage(false);window.scrollTo(0,0);}}}><span className="flex items-center gap-2"><CarFront className="shrink-0 text-action-ink" size={24}/><span className="min-w-0 flex-1"><span className="block break-words font-semibold">{x.title}</span><span className="block text-xs text-muted-foreground">{roleLabel(x.role)}</span></span><ChevronRight className="shrink-0 text-action-ink" size={17}/></span></button></article>)}
 {!data&&!message&&<p className="text-sm text-muted-foreground">กำลังตรวจสอบสิทธิ์แชร์รถเดิม</p>}
 {data&&!hasFamily&&<p className="text-sm text-muted-foreground">ยังไม่มีรถที่แชร์ให้คุณหรือสมาชิกครอบครัว</p>}
 {!data&&message&&<Button disabled={busy} onClick={()=>void call({action:'list'})}>ตรวจสอบอีกครั้ง</Button>}
 {manage&&<div className="rounded-2xl border border-border bg-surface p-4 space-y-3">
 <Button disabled={busy} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>void call({action:'list'})}>อัปเดตสิทธิ์</Button>
 {!legacyOnly&&owned.every(v=>familyIds.has(v.id))&&hasFamily&&<Button onClick={()=>{if(canLeave())onAddVehicle();}}>เพิ่มรถ</Button>}
 <p className="text-sm">รหัสสมาชิกของฉัน ใช้ส่งให้เจ้าของรถที่ต้องการเชิญเท่านั้น ไม่ใช่รหัสเข้าสู่ระบบ</p><div className="flex items-center gap-2"><input readOnly aria-label="รหัสสมาชิกของฉัน" className={input+' min-w-0'} value={access.accountId} onFocus={e=>e.target.select()}/><Button type="button" onClick={()=>void copyCode()}><Copy size={16}/>{copied?'คัดลอกแล้ว':'คัดลอก'}</Button></div>
 {received.map(x=><article key={x.inviteId} className="border border-border rounded-xl p-3 space-y-2"><b>{x.title}</b><p>{roleLabel(x.role)}</p><Button disabled={busy} onClick={()=>{if(window.confirm('ออกจากการแชร์รถนี้?'))void mutate({action:'revoke',inviteId:x.inviteId});}}>ออกจากการแชร์</Button></article>)}
  {!legacyOnly&&owned.length>0&&<form className="border-t border-border pt-3 space-y-2" onSubmit={e=>{e.preventDefault();if(!vehicle||!recipient.trim()||pending.current)return;if(!window.confirm('แชร์ประวัติเลขไมล์ เชื้อเพลิง ค่าใช้จ่าย ซ่อมบำรุง และสรุปกำหนดดูแลรถของช่วงครอบครองปัจจุบัน รวมหมายเหตุที่บันทึกไว้ ให้สมาชิกนี้หรือไม่?'))return;void mutate({action:'invite',vehicleId:vehicle,recipientCode:recipient.trim(),role,inviteId:crypto.randomUUID()});}}>
 <h3 className="font-semibold">เชิญสมาชิกดูแลรถ</h3><p className="text-xs">คำเชิญมีอายุ 48 ชั่วโมง ผู้รับต้องยอมรับเอง ไม่แชร์ทะเบียน VIN เอกสารส่วนตัว รายละเอียดกรมธรรม์ หรือรถคันอื่น การเก็บรถเข้าคลังจะยกเลิกสิทธิ์</p>
 <label className="block">รถ<select className={input} required value={vehicle} disabled={busy} onChange={e=>setVehicle(e.target.value)}><option value="">เลือกรถ</option>{owned.map(v=><option key={v.id} value={v.id}>{v.title}</option>)}</select></label>
 <label className="block">รหัสสมาชิกผู้รับ<input className={input} required maxLength={36} value={recipient} disabled={busy} onChange={e=>setRecipient(e.target.value)}/></label><label className="block">สิทธิ์<select className={input} value={role} disabled={busy} onChange={e=>setRole(e.target.value==='EDITOR'?'EDITOR':'VIEWER')}><option value="VIEWER">ดูข้อมูลเท่านั้น</option><option value="EDITOR">ช่วยบันทึกข้อมูล</option></select></label>
 <Button type="submit" className="w-full" disabled={busy||!!pending.current||!data}>ส่งคำเชิญ</Button></form>}
 {data?.outgoing.map(x=><article key={x.inviteId} className="border border-border rounded-xl p-3 space-y-1"><b>{x.title}</b><p className="break-all text-xs">{x.recipientCode}</p><p className="text-sm">{roleLabel(x.role)} · {x.state==='ACTIVE'?'ใช้งานอยู่':'รอตอบรับ'}</p><Button disabled={busy} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์สมาชิกนี้?'))void mutate({action:'revoke',inviteId:x.inviteId});}}>ยกเลิกสิทธิ์</Button></article>)}

 </div>}
 </>}
 {selected&&<Button disabled={busy} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>void call({action:'list'})}>อัปเดตสิทธิ์</Button>}
 </section>
 </>;
}
