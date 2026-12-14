import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
const categories={ACCOUNT:'บัญชีและการเข้าสู่ระบบ',VEHICLE_APP:'การใช้งานดูแลรถ',COMMERCE:'บันทึกสินค้า',PRIVACY:'ความเป็นส่วนตัว',OTHER:'เรื่องอื่น'};
const states={OPEN:'รอรับเรื่อง',IN_PROGRESS:'กำลังดำเนินการ',RESOLVED:'แก้ไขแล้ว',CLOSED:'ปิดเรื่อง'};
type Case={id:string;category:keyof typeof categories;subject:string;state:keyof typeof states;createdAt:string;updatedAt:string};
type Snapshot={items:Case[];truncated:boolean};
type Pending={accountId:string;payload:Record<string,unknown>};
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
 return {items:r.items.map(item),truncated:r.truncated};
}
export function SupportCases({access,admin=false}:{access:GarageAccess;admin?:boolean}){
 const [data,setData]=useState<{token:string;accountId:string;value:Snapshot}|null>(null);
 const [phase,setPhase]=useState<'loading'|'ready'|'denied'|'error'>('loading'),[reload,setReload]=useState(0);
 const [category,setCategory]=useState<keyof typeof categories>('ACCOUNT'),[subject,setSubject]=useState(''),[consent,setConsent]=useState(false);
 const [notice,setNotice]=useState(''),[busy,setBusy]=useState(false),[pending,setPending]=useState<Pending|null>(null);
 const lock=useRef(false),generation=useRef(0);
 const scope=access.accountId+':'+access.token;
 const currentScope=useRef(scope);currentScope.current=scope;
 const endpoint=admin?'/api/admin/support-cases':'/api/support-cases';
 const call=(payload:Record<string,unknown>,signal?:AbortSignal)=>fetch(endpoint,{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal});
 const visible=data?.token===access.token&&data.accountId===access.accountId?data.value:null;
 const retry=pending?.accountId===access.accountId?pending:null;
 useNavigationGuard(busy||!!retry);
 useEffect(()=>{
  const ctrl=new AbortController(),n=++generation.current;setData(null);setPhase('loading');
  void call({action:'list'},ctrl.signal).then(async r=>{if(n!==generation.current||currentScope.current!==scope)return;if(r.status===401||r.status===403){setPhase('denied');return;}if(!r.ok)throw Error();const v=snapshot(await r.json());if(n===generation.current&&currentScope.current===scope){setData({token:access.token,accountId:access.accountId,value:v});setPhase('ready');}}).catch(()=>{if(n===generation.current&&currentScope.current===scope)setPhase('error');});
  return()=>{++generation.current;ctrl.abort();};
 },[scope,endpoint,reload]);
 async function mutate(payload:Record<string,unknown>){
  if(lock.current||phase!=='ready'||!visible)return;
  const bound=scope;lock.current=true;setBusy(true);setNotice('');setPending({accountId:access.accountId,payload});
  try{
   const r=await call(payload);
   if(currentScope.current!==bound)return;
   if(r.status===401||r.status===403){setData(null);setPhase('denied');setPending(null);return;}
   if(r.status===400||r.status===409){setPending(null);setNotice(r.status===400?'ตรวจสอบข้อมูลคำขอ':'รายการเปลี่ยนแปลงหรือถึงขีดจำกัด กรุณาตรวจสอบข้อมูลล่าสุด');setReload(x=>x+1);return;}
   if(!r.ok)throw Error();const v=await r.json();
   if(!v||typeof v!=='object'||!exact(v,['status','item'])||v.status!=='ready')throw Error();item(v.item);
   if(currentScope.current!==bound)return;
   setPending(null);setNotice('บันทึกสถานะเรียบร้อย');if(payload.action==='create'){setSubject('');setConsent(false);}setReload(x=>x+1);
  }catch{if(currentScope.current===bound)setNotice('ยังยืนยันผลไม่ได้ ลองส่งคำขอเดิมเพื่อป้องกันการสร้างซ้ำ');}
  finally{lock.current=false;setBusy(false);}
 }
 const transition=(c:Case,action:string)=>{if(window.confirm(action==='close'?'ปิดคำขอนี้หรือไม่?':'ยืนยันการเปลี่ยนสถานะคำขอนี้หรือไม่?'))void mutate({action,caseId:c.id,expectedState:c.state,requestId:crypto.randomUUID()});};
 return <section aria-label={admin?'จัดการคำขอช่วยเหลือ':'ขอความช่วยเหลือ'} className="space-y-3 rounded-xl border border-border bg-surface p-3">
 <div className="flex items-start justify-between gap-2"><div><h2 className="font-semibold">{admin?'จัดการคำขอช่วยเหลือ':'ขอความช่วยเหลือ'}</h2><p className="text-xs text-muted-foreground">ติดตามเฉพาะคำขอที่สมาชิกส่งเอง ไม่อนุญาตเข้าถึงข้อมูลรถ</p></div><Button className="admin-secondary" disabled={busy||!!retry||phase==='loading'} onClick={()=>setReload(x=>x+1)}>โหลดใหม่</Button></div>
 {phase==='loading'&&<p role="status">กำลังโหลด</p>}{phase==='denied'&&<p role="status">ไม่มีสิทธิ์เข้าถึงคำขอ</p>}{phase==='error'&&<p role="status">โหลดข้อมูลไม่สำเร็จ กรุณาลองใหม่</p>}
 {notice&&<p role="status">{notice}</p>}
 {retry&&<div className="space-y-2"><Button disabled={busy||phase!=='ready'} onClick={()=>void mutate(retry.payload)}>ลองคำขอเดิม</Button><Button className="admin-secondary" disabled={busy} onClick={()=>{if(window.confirm('หยุดการส่งซ้ำและตรวจสอบรายการล่าสุดหรือไม่? คำขอก่อนหน้าอาจบันทึกแล้ว')){setPending(null);setReload(x=>x+1);}}}>ตรวจสอบรายการล่าสุด</Button></div>}
 {phase==='ready'&&visible&&<>
 {!admin&&<form className="space-y-3 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();if(consent&&subject.trim().length>=3&&!retry)void mutate({action:'create',requestId:crypto.randomUUID(),category,subject:subject.trim(),consent:true});}}>
 <label className="block text-sm">เรื่อง<select className="admin-input mt-1" value={category} disabled={busy||!!retry} onChange={e=>setCategory(e.target.value as keyof typeof categories)}>{Object.entries(categories).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>
 <label className="block text-sm">สรุปปัญหาสั้นๆ<input className="admin-input mt-1" required minLength={3} maxLength={160} value={subject} disabled={busy||!!retry} onChange={e=>setSubject(e.target.value)}/></label>
 <p className="text-xs text-muted-foreground">ไม่ระบุรหัสผ่าน เลขบัตร ทะเบียนรถ เบอร์โทร หรือข้อมูลลับ</p>
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={consent} disabled={busy||!!retry} onChange={e=>setConsent(e.target.checked)}/>ยินยอมให้เจ้าของแพลตฟอร์มเห็นหัวข้อที่ส่งเพื่อจัดการคำขอนี้เท่านั้น ไม่ให้สิทธิ์ดูข้อมูลรถ</label>
 <Button type="submit" disabled={!consent||subject.trim().length<3||busy||!!retry}>ส่งคำขอ</Button></form>}
 {visible.truncated&&<p className="text-xs">แสดงเพียง 100 รายการ โดยให้รายการเปิดอยู่ก่อน</p>}
 {visible.items.length===0&&<p>ยังไม่มีคำขอ</p>}
 {visible.items.map(c=><article key={c.id} className="rounded-xl border border-border p-3 space-y-2"><p className="text-xs text-muted-foreground">{categories[c.category]} · {states[c.state]}</p><h3 className="break-words font-medium">{c.subject}</h3><p className="text-xs">อัปเดต {new Date(c.updatedAt).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})}</p>
 <div className="flex flex-wrap gap-2">{admin&&c.state==='OPEN'&&<Button disabled={busy||!!retry} onClick={()=>transition(c,'claim')}>รับเรื่อง</Button>}{admin&&c.state==='IN_PROGRESS'&&<Button disabled={busy||!!retry} onClick={()=>transition(c,'resolve')}>แก้ไขแล้ว</Button>}{((admin&&c.state==='RESOLVED')||(!admin&&c.state!=='CLOSED'))&&<Button className="admin-secondary" disabled={busy||!!retry} onClick={()=>transition(c,'close')}>{c.state==='RESOLVED'?'ปิดเรื่อง':'ยกเลิกคำขอ'}</Button>}</div></article>)}</>}
 </section>;
}
