import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
const categories={ACCOUNT:'บัญชีและการเข้าสู่ระบบ',VEHICLE_APP:'การใช้งานดูแลรถ',COMMERCE:'บันทึกสินค้า',PRIVACY:'ความเป็นส่วนตัว',OTHER:'เรื่องอื่น'};
const states={OPEN:'รอรับเรื่อง',IN_PROGRESS:'กำลังดำเนินการ',RESOLVED:'แก้ไขแล้ว',CLOSED:'ปิดเรื่อง'};
type Case={id:string;category:keyof typeof categories;subject:string;state:keyof typeof states;createdAt:string;updatedAt:string};
type Action='claim'|'resolve'|'close'|'recover';
type ListedCase=Case&{nextAction:Action|null};
type Snapshot={items:ListedCase[];truncated:boolean};
type Marker={requestId:string;action:'create'|Action;caseId?:string;expectedState?:Case['state']};
const markerKey=(accountId:string,admin:boolean)=>'scc-support-pending-v1:'+accountId+':'+(admin?'owner':'member');
function readMarker(key:string):Marker|null{
 try{const raw=sessionStorage.getItem(key);if(!raw)return null;const m=JSON.parse(raw) as Marker;if(!m||typeof m.requestId!=='string'||!uuid.test(m.requestId)||!['create','claim','resolve','close','recover'].includes(m.action))return null;
 if(m.action==='create')return {requestId:m.requestId,action:m.action};
 if(typeof m.caseId!=='string'||!uuid.test(m.caseId)||!['OPEN','IN_PROGRESS','RESOLVED'].includes(m.expectedState??''))return null;
 return {requestId:m.requestId,action:m.action,caseId:m.caseId,expectedState:m.expectedState};}catch{return null;}
}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function writeMarker(key:string,m:Marker|null){
 try{if(m)sessionStorage.setItem(key,JSON.stringify(m));else sessionStorage.removeItem(key);return true;}catch{return false;}
}
const exact=(v:object,keys:string[])=>Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
function item(v:unknown):Case{
 if(!v||typeof v!=='object'||Array.isArray(v)||!exact(v,['id','category','subject','state','createdAt','updatedAt']))throw Error('invalid case');
 const c=v as Case;
 if(typeof c.id!=='string'||!/^[a-f0-9-]{36}$/i.test(c.id)||!Object.hasOwn(categories,c.category)||!Object.hasOwn(states,c.state)||typeof c.subject!=='string'||c.subject.length>320||!Number.isFinite(Date.parse(c.createdAt))||!Number.isFinite(Date.parse(c.updatedAt)))throw Error('invalid case');
 return c;
}
function snapshot(v:unknown):Snapshot{
 if(!v||typeof v!=='object'||Array.isArray(v)||!exact(v,['status','items','truncated']))throw Error('invalid list');
 const r=v as {status:unknown;items:unknown[];truncated:boolean};
 if(r.status!=='ready'||!Array.isArray(r.items)||r.items.length>100||typeof r.truncated!=='boolean'||(r.truncated&&r.items.length!==100))throw Error('invalid list');
 return {items:r.items.map(v=>{
  if(!v||typeof v!=='object'||Array.isArray(v)||!exact(v,['id','category','subject','state','createdAt','updatedAt','nextAction']))throw Error('invalid case list');
  const {nextAction,...rest}=v as ListedCase;
  if(nextAction!==null&&!['claim','resolve','close','recover'].includes(nextAction))throw Error('invalid action');
  return {...item(rest),nextAction};
 }),truncated:r.truncated};
}
export function SupportCases({access,admin=false}:{access:GarageAccess;admin?:boolean}){
 const [data,setData]=useState<{token:string;accountId:string;value:Snapshot}|null>(null);
 const [phase,setPhase]=useState<'loading'|'ready'|'denied'|'error'>('loading'),[reload,setReload]=useState(0);
 const [category,setCategory]=useState<keyof typeof categories>('ACCOUNT'),[subject,setSubject]=useState(''),[consent,setConsent]=useState(false);
 const [notice,setNotice]=useState(''),[busy,setBusy]=useState(false);
 const key=markerKey(access.accountId,admin);
 const [stored,setStored]=useState<{key:string;value:Marker|null}>(()=>({key,value:readMarker(key)}));
 const [checked,setChecked]=useState(false);
 const marker=stored.key===key?stored.value:readMarker(key);
 const lock=useRef(false),generation=useRef(0);
 function remember(m:Marker|null){const ok=writeMarker(key,m);setStored({key,value:m});return ok;}
 const scope=access.accountId+':'+access.token;
 const currentScope=useRef(scope);currentScope.current=scope;
 const endpoint=admin?'/api/admin/support-cases':'/api/support-cases';
 const call=(payload:Record<string,unknown>,signal?:AbortSignal)=>fetch(endpoint,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal});
 const visible=data?.token===access.token&&data.accountId===access.accountId?data.value:null;
 useNavigationGuard(busy||!!marker);
 useEffect(()=>{setStored({key,value:readMarker(key)});setChecked(false);setNotice('');setSubject('');setConsent(false);},[key]);
 useEffect(()=>{
  const ctrl=new AbortController(),n=++generation.current;setData(null);setPhase('loading');
  void call({action:'list'},ctrl.signal).then(async r=>{if(n!==generation.current||currentScope.current!==scope)return;if(r.status===401||r.status===403){setPhase('denied');return;}if(!r.ok)throw Error();const v=snapshot(await r.json());if(n===generation.current&&currentScope.current===scope){setData({token:access.token,accountId:access.accountId,value:v});setPhase('ready');}}).catch(()=>{if(n===generation.current&&currentScope.current===scope)setPhase('error');});
  return()=>{++generation.current;ctrl.abort();};
 },[scope,endpoint,reload]);
 async function reconcile(){
  if(lock.current||!marker)return;
  const bound=scope;lock.current=true;setBusy(true);setNotice('');
  try{
   const r=await call({action:'receipt',requestId:marker.requestId});
   if(currentScope.current!==bound)return;
   if(r.status===401||r.status===403){setData(null);setPhase('denied');return;}
   if(!r.ok)throw Error();const v=await r.json();
   if(!v||typeof v!=='object'||!exact(v,['status','recorded'])||v.status!=='ready'||typeof v.recorded!=='boolean')throw Error();
   if(currentScope.current!==bound)return;
   if(v.recorded){remember(null);setChecked(false);setSubject('');setConsent(false);setNotice('ยืนยันจากระบบแล้วว่าคำขอเดิมถูกบันทึก');setReload(x=>x+1);}
   else{setChecked(true);setNotice('ยังไม่พบหลักฐานการบันทึก ณ เวลาตรวจสอบ หากส่งใหม่ให้ใช้รหัสคำขอเดิม');}
  }catch{if(currentScope.current===bound)setNotice('ยังตรวจสอบหลักฐานไม่ได้ กรุณาลองตรวจสอบอีกครั้ง');}
  finally{lock.current=false;setBusy(false);}
 }
 async function mutate(payload:Record<string,unknown>){
  if(lock.current||phase!=='ready'||!visible)return;
  const bound=scope;
  const m:Marker={requestId:String(payload.requestId),action:payload.action as Marker['action'],...(payload.action==='create'?{}:{caseId:String(payload.caseId),expectedState:payload.expectedState as Case['state']})};
  if(marker&&marker.requestId!==m.requestId)return;
  if(!remember(m)){setNotice('เบราว์เซอร์ไม่สามารถเก็บรหัสคำขอเพื่อกู้คืนได้ กรุณาเปิดใช้พื้นที่จัดเก็บของเซสชัน');return;}
  lock.current=true;setBusy(true);setChecked(false);setNotice('');
  try{
   const r=await call(payload);
   if(currentScope.current!==bound)return;
   if(r.status===401||r.status===403){setData(null);setPhase('denied');return;}
   if(r.status===400||r.status===409){setNotice('คำขอยังไม่สำเร็จหรือข้อมูลเปลี่ยนแปลง ตรวจสอบหลักฐานคำขอเดิมก่อน');setReload(x=>x+1);return;}
   if(!r.ok)throw Error();const v=await r.json();
   if(!v||typeof v!=='object'||!exact(v,['status','item'])||v.status!=='ready')throw Error();item(v.item);
   if(currentScope.current!==bound)return;
   remember(null);setNotice('บันทึกสถานะเรียบร้อย');if(payload.action==='create'){setSubject('');setConsent(false);}setReload(x=>x+1);
  }catch{if(currentScope.current===bound)setNotice('ยังยืนยันผลไม่ได้ ตรวจสอบหลักฐานคำขอเดิมก่อนส่งซ้ำ');}
  finally{lock.current=false;setBusy(false);}
 }
 const transition=(c:Case,action:string)=>{if(window.confirm(action==='close'?'ปิดคำขอนี้หรือไม่?':'ยืนยันการเปลี่ยนสถานะคำขอนี้หรือไม่?'))void mutate({action,caseId:c.id,expectedState:c.state,requestId:crypto.randomUUID()});};
 return <section aria-label={admin?'จัดการคำขอช่วยเหลือ':'ขอความช่วยเหลือ'} className="space-y-3 rounded-xl border border-border bg-surface p-3">
 <div className="flex items-start justify-between gap-2"><div><h2 className="font-semibold">{admin?'จัดการคำขอช่วยเหลือ':'ขอความช่วยเหลือ'}</h2><p className="text-xs text-muted-foreground">ติดตามเฉพาะคำขอที่สมาชิกส่งเอง ไม่อนุญาตเข้าถึงข้อมูลรถ</p></div><Button className="admin-secondary" disabled={busy||phase==='loading'} onClick={()=>setReload(x=>x+1)}>โหลดใหม่</Button></div>
 {phase==='loading'&&<p role="status">กำลังโหลด</p>}{phase==='denied'&&<p role="status">ไม่มีสิทธิ์เข้าถึงคำขอ</p>}{phase==='error'&&<p role="status">โหลดข้อมูลไม่สำเร็จ กรุณาลองใหม่</p>}
 {notice&&<p role="status">{notice}</p>}
 {marker&&<div className="space-y-2 rounded-xl border border-border p-3"><p className="text-sm">มีคำขอที่ต้องตรวจสอบผลจากระบบ</p><Button disabled={busy} onClick={()=>void reconcile()}>ตรวจสอบคำขอเดิม</Button>
 {checked&&marker.action!=='create'&&<Button disabled={busy||phase!=='ready'} onClick={()=>void mutate({action:marker.action,requestId:marker.requestId,caseId:marker.caseId,expectedState:marker.expectedState})}>ส่งคำขอเดิมอีกครั้ง</Button>}
 {checked&&marker.action==='create'&&<p className="text-xs">กรอกหัวข้อและหมวดหมู่เดิม ยืนยันความยินยอมอีกครั้ง ระบบจะใช้รหัสเดิม</p>}
 {checked&&<Button className="admin-secondary" disabled={busy} onClick={()=>{if(window.confirm('หยุดติดตามคำขอนี้หรือไม่? คำขออาจบันทึกหลังการตรวจสอบได้ กรุณาตรวจสอบรายการก่อนสร้างคำขอใหม่')){remember(null);setChecked(false);setReload(x=>x+1);}}}>หยุดติดตามคำขอเดิม</Button>}</div>}
 {phase==='ready'&&visible&&<>
 {!admin&&<form className="space-y-3 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();if(consent&&subject.trim().length>=3&&(!marker||checked&&marker.action==='create'))void mutate({action:'create',requestId:marker?.requestId??crypto.randomUUID(),category,subject:subject.trim(),consent:true});}}>
 <label className="block text-sm">เรื่อง<select className="admin-input mt-1" value={category} disabled={busy||!!marker&&!(checked&&marker.action==='create')} onChange={e=>setCategory(e.target.value as keyof typeof categories)}>{Object.entries(categories).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>
 <label className="block text-sm">สรุปปัญหาสั้นๆ<input className="admin-input mt-1" required minLength={3} maxLength={160} value={subject} disabled={busy||!!marker&&!(checked&&marker.action==='create')} onChange={e=>setSubject(e.target.value)}/></label>
 <p className="text-xs text-muted-foreground">ไม่ระบุรหัสผ่าน เลขบัตร ทะเบียนรถ เบอร์โทร หรือข้อมูลลับ</p>
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={consent} disabled={busy||!!marker&&!(checked&&marker.action==='create')} onChange={e=>setConsent(e.target.checked)}/>ยินยอมให้เจ้าของแพลตฟอร์มเห็นหัวข้อที่ส่งเพื่อจัดการคำขอนี้เท่านั้น ไม่ให้สิทธิ์ดูข้อมูลรถ</label>
 <Button type="submit" disabled={!consent||subject.trim().length<3||busy||!!marker&&!(checked&&marker.action==='create')}>ส่งคำขอ</Button></form>}
 {visible.truncated&&<p className="text-xs">แสดงเพียง 100 รายการ โดยให้รายการเปิดอยู่ก่อน</p>}
 {visible.items.length===0&&<p>ยังไม่มีคำขอ</p>}
 {visible.items.map(c=><article key={c.id} className="rounded-xl border border-border p-3 space-y-2"><p className="text-xs text-muted-foreground">{categories[c.category]} · {states[c.state]}</p><h3 className="break-words font-medium">{c.subject}</h3><p className="text-xs">อัปเดต {new Date(c.updatedAt).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})}</p>
 <div className="flex flex-wrap gap-2">{c.nextAction&&<Button className={c.nextAction==='close'?'admin-secondary':undefined} disabled={busy||!!marker} onClick={()=>transition(c,c.nextAction!)}>{c.nextAction==='claim'?'รับเรื่อง':c.nextAction==='resolve'?'แก้ไขแล้ว':c.nextAction==='recover'?'รับช่วงต่อ':c.state==='RESOLVED'?'ปิดเรื่อง':'ยกเลิกคำขอ'}</Button>}</div></article>)}</>}
 </section>;
}
