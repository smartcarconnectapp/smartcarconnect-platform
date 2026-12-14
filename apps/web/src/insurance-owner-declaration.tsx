import {useEffect,useRef,useState,type ReactNode} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
type Kind='COMPULSORY_INSURANCE'|'VOLUNTARY_INSURANCE';
type Choice='UNKNOWN'|'EXISTING'|'NONE';
type Snapshot={status:'ready';vehicleId:string;periodId:string;type:Kind;choice:Choice;savedChoice:Choice|null;revision:number;contextToken:string;stale:boolean;officeLink:'ABSENT'|'PRESENT'|'UNRESOLVED';expiryState:'UNKNOWN'|'CURRENT'|'EXPIRING'|'EXPIRED';ambiguous:boolean;privatePlanningReady:boolean;confirmedAt:string|null;activationEnabled:false;transmitted:false;revenueEligible:false};
type Command={action:'record';type:Kind;requestId:string;periodId:string;contextToken:string;revision:number;choice:Choice};
const labels:Record<Choice,string>={UNKNOWN:'ยังไม่ทราบ / ไม่แน่ใจ',EXISTING:'มีสำนักงานที่ดูแลอยู่แล้ว',NONE:'ยืนยันว่าไม่มีสำนักงานที่ดูแล'};
const isChoice=(v:unknown):v is Choice=>v==='UNKNOWN'||v==='EXISTING'||v==='NONE';
const uid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
function snapshot(x:unknown,vehicle:string,kind:Kind):x is Snapshot{
 if(!x||typeof x!=='object'||Array.isArray(x))return false;
 const d=x as Record<string,unknown>;
 return d.status==='ready'&&d.vehicleId===vehicle&&d.type===kind&&typeof d.periodId==='string'&&uid.test(d.periodId)
 &&isChoice(d.choice)&&(d.savedChoice===null||isChoice(d.savedChoice))&&Number.isSafeInteger(d.revision)&&Number(d.revision)>=0
 &&typeof d.contextToken==='string'&&/^[0-9a-f]{64}$/.test(d.contextToken)&&typeof d.stale==='boolean'
 &&['ABSENT','PRESENT','UNRESOLVED'].includes(String(d.officeLink))&&['UNKNOWN','CURRENT','EXPIRING','EXPIRED'].includes(String(d.expiryState))
 &&typeof d.ambiguous==='boolean'&&typeof d.privatePlanningReady==='boolean'&&(d.confirmedAt===null||typeof d.confirmedAt==='string')
 &&d.activationEnabled===false&&d.transmitted===false&&d.revenueEligible===false&&(!d.stale||d.choice==='UNKNOWN')
 &&(!d.privatePlanningReady||(d.choice==='NONE'&&d.officeLink==='ABSENT'&&!d.ambiguous&&['EXPIRING','EXPIRED'].includes(String(d.expiryState))));
}
// Owner-only surface; mount in existing renewal planning after native registration.
// Remount when identity, selected vehicle or insurance type changes.
type Props={access:GarageAccess;vehicleId:string;type:Kind;renderPrivatePlanning?:(contextKey:string)=>ReactNode};
export function InsuranceOwnerDeclaration(props:Props){
 return <Declaration key={JSON.stringify([props.access.accountId,props.access.token,props.vehicleId,props.type])} {...props}/>;
}
function Declaration({access,vehicleId,type,renderPrivatePlanning}:Props){
 const [data,setData]=useState<Snapshot|null>(null),[value,setValue]=useState<Choice>('UNKNOWN'),[phase,setPhase]=useState<'loading'|'ready'|'denied'|'error'>('loading'),[busy,setBusy]=useState(false),[notice,setNotice]=useState(''),[pending,setPending]=useState<Command|null>(null);
 const active=useRef(true),controller=useRef<AbortController|null>(null),lock=useRef(false);
 useNavigationGuard(busy||!!pending||(!!data&&value!==data.choice));
 function clear(){setData(null);setValue('UNKNOWN');setPending(null);}
 async function call(command:Command|{action:'read';type:Kind}){
  if(lock.current)return;lock.current=true;setBusy(true);setNotice('');
  const c=new AbortController();controller.current=c;const timer=setTimeout(()=>c.abort(),15000);
  if(command.action==='record')setPending(command);
  try{
   const r=await fetch('/api/insurance/owner-declaration',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:command}),cache:'no-store',signal:c.signal});
   if(!active.current||c.signal.aborted)return;
   if(r.status===401||r.status===403){clear();setPhase('denied');return;}
   if(r.status===409||r.status===400){clear();setPhase('error');setNotice('ข้อมูลรถหรือคำยืนยันเปลี่ยนแปลง กรุณาโหลดข้อมูลใหม่');return;}
   if(!r.ok)throw Error();
   const d:unknown=await r.json();if(!active.current||c.signal.aborted)return;
   if(!snapshot(d,vehicleId,type)||command.action==='record'&&(d.periodId!==command.periodId||d.choice!==command.choice||d.contextToken!==command.contextToken||d.stale))throw Error();
   setData(d);setValue(d.choice);setPhase('ready');setPending(null);
   if(command.action==='record')setNotice('บันทึกคำยืนยันส่วนตัวแล้ว ไม่ได้ส่งข้อมูลหรือสมัครบริการ');
  }catch{if(active.current){if(command.action==='read'){clear();setPhase('error');}setNotice(command.action==='record'?'ยังยืนยันผลไม่ได้ ลองคำขอเดิม':'ยังไม่สามารถตรวจสอบข้อมูลได้');}}
  finally{clearTimeout(timer);if(controller.current===c){controller.current=null;lock.current=false;if(active.current)setBusy(false);}}
 }
 useEffect(()=>{active.current=true;void call({action:'read',type});return()=>{active.current=false;const c=controller.current;controller.current=null;lock.current=false;c?.abort();};},[]);
 return <section className="rounded-xl border border-border p-3 space-y-3" aria-label="สำนักงานประกันภัยที่ดูแลรถ">
  <h4 className="font-semibold">สำนักงานที่ดูแล {type==='COMPULSORY_INSURANCE'?'พ.ร.บ.':'ประกันภัยสมัครใจ'}</h4>
  {phase==='loading'?<p role="status">กำลังตรวจสอบข้อมูลรถของคุณ…</p>:phase==='denied'?<p role="alert">เฉพาะเจ้าของรถปัจจุบันเท่านั้นที่จัดการข้อมูลนี้ได้</p>:phase==='error'?<><p role="alert">{notice||'ยังไม่สามารถตรวจสอบข้อมูลได้'}</p><Button disabled={busy} onClick={()=>void call({action:'read',type})}>โหลดข้อมูลใหม่</Button></>:data&&<>
   <p className="text-sm">ข้อมูลนี้เป็นของคุณเท่านั้น ไม่ใช่คำขอใบเสนอราคา ความยินยอมส่งข้อมูล หรือการเปิดบริการ</p>
   {data.stale&&<p role="status" className="text-sm">ข้อมูลประกันหรือความสัมพันธ์เปลี่ยนแล้ว โปรดยืนยันใหม่ คำตอบเดิมไม่ถูกนำมาใช้</p>}
   {data.officeLink==='PRESENT'?<p className="text-sm">พบความสัมพันธ์ที่เชื่อมกับเอกสารประกันของรถ โปรดรักษาผู้ดูแลเดิมและตรวจสอบข้อมูลก่อนเปลี่ยน</p>:data.officeLink==='UNRESOLVED'?<p className="text-sm">ยังยืนยันความสัมพันธ์กับผู้ดูแลไม่ได้ ระบบจะไม่ตีความว่าไม่มีสำนักงาน</p>:<p className="text-sm">ไม่พบความสัมพันธ์ที่เชื่อมไว้ในข้อมูลปัจจุบัน แต่ไม่ได้หมายความว่าไม่มีผู้ดูแล</p>}
   <label className="block text-sm">สถานะที่คุณยืนยัน<select className="block w-full rounded-xl border border-border bg-surface px-3 py-2" disabled={busy||!!pending} value={value} onChange={e=>{if(isChoice(e.target.value))setValue(e.target.value);}}>{Object.entries(labels).map(([k,l])=><option key={k} value={k}>{l}</option>)}</select></label>
   <Button disabled={busy||!!pending} className="w-full" onClick={()=>void call({action:'record',type,requestId:crypto.randomUUID(),periodId:data.periodId,contextToken:data.contextToken,revision:data.revision,choice:value})}>บันทึกคำยืนยันส่วนตัว</Button>
   {data.choice==='EXISTING'?<p className="text-sm">ติดต่อสำนักงานที่ดูแลอยู่แล้วเมื่อต้องต่ออายุ ระบบจะไม่แนะนำให้เปลี่ยน</p>:data.choice==='NONE'&&data.privatePlanningReady?<p className="text-sm">คุณสามารถเตรียมข้อมูลต่ออายุด้วยตนเองได้ ยังไม่มีการส่งต่อหรือเสนอขาย</p>:data.choice==='NONE'?<p className="text-sm">ยังไม่พร้อมสำหรับการเตรียมต่ออายุจากข้อมูลปัจจุบัน โปรดตรวจสอบวันหมดอายุและความสัมพันธ์เดิม</p>:null}
   {!busy&&!pending&&value===data.choice&&!data.stale&&data.privatePlanningReady&&data.choice==='NONE'&&data.officeLink==='ABSENT'&&renderPrivatePlanning?.(data.periodId+':'+data.contextToken+':'+data.revision)}
   {data.confirmedAt&&!data.stale&&<p className="text-xs text-muted-foreground">คำตอบที่บันทึก: {labels[data.choice]}</p>}
   {pending&&<Button disabled={busy} onClick={()=>void call(pending)}>ลองยืนยันคำขอเดิม</Button>}
   <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||!!pending} onClick={()=>void call({action:'read',type})}>ตรวจสอบข้อมูลล่าสุด</Button>
   {notice&&<p role="status" className="text-sm">{notice}</p>}
  </>}
 </section>;
}
