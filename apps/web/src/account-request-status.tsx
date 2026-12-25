import {useEffect,useRef,useState} from 'react';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
const labels={PENDING:'รับคำขอแล้ว',PROCESSING:'กำลังดำเนินการ',COMPLETED:'ระบบบันทึกว่าเสร็จสิ้น',FAILED:'ดำเนินการไม่สำเร็จ',CANCELLED:'ยกเลิกแล้ว'} as const;
type State=keyof typeof labels;
type Item={id:string;state:State;requestedAt:string;completedAt:string|null};
type Snapshot={status:'ready';exports:Item[];deletions:Item[];moreExports:boolean;moreDeletions:boolean};
const date=(v:unknown):v is string=>typeof v==='string'&&Number.isFinite(Date.parse(v));
const validItems=(v:unknown):v is Item[]=>Array.isArray(v)&&v.length<=20&&v.every(r=>r&&typeof r.id==='string'&&/^[0-9a-f-]{36}$/i.test(r.id)&&Object.hasOwn(labels,r.state)&&date(r.requestedAt)&&(r.completedAt===null||date(r.completedAt)));
function valid(v:unknown):v is Snapshot{
 if(!v||typeof v!=='object')return false;
 const r=v as Record<string,unknown>;
 return r.status==='ready'&&validItems(r.exports)&&validItems(r.deletions)&&typeof r.moreExports==='boolean'&&typeof r.moreDeletions==='boolean';
}
const reviewLabels:Record<string,string>={deviceLink:'อุปกรณ์ที่เชื่อมโยง',personalGps:'การแชร์พิกัดของคุณ',vehicleGps:'ประวัติตำแหน่งรถที่คุณมีสิทธิ์เป็นเจ้าของ',retainedEndpoint:'พิกัดล่าสุดที่เก็บไว้สำหรับระยะทางสะสม',gpsMileage:'ข้อมูลเลขไมล์ที่คำนวณจาก GPS',vehiclePolicies:'แผนเส้นทาง จุดจอด ความเร็ว และแจ้งเตือนซ่อมบำรุง',notifications:'การสมัครและรับทราบแจ้งเตือน',providerAndDriverLinks:'การเชื่อมโยงคนขับและสถานบริการ'};
function reviewMessage(v:unknown){
 if(!v||typeof v!=='object')return '';
 const r=v as Record<string,unknown>;
 if(r.localDeviceReviewRequired!==true||r.operatorReviewRequired!==true||r.inventoryComplete!==false||Object.keys(reviewLabels).some(k=>typeof r[k]!=='boolean'))return '';
 const found=Object.keys(reviewLabels).filter(k=>r[k]===true).map(k=>reviewLabels[k]);
 return ' หมวดเพิ่มเติมที่ตรวจพบและต้องทบทวน: '+(found.length?found.join(' · '):'ยังไม่พบจากการตรวจเบื้องต้น')+' ข้อมูลที่เก็บบนโทรศัพท์ต้องตรวจสอบแยกต่างหาก และผลนี้ไม่ยืนยันว่าคำขอเสร็จสิ้น';
}
function format(v:string){return new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Bangkok'}).format(new Date(v));}
export function AccountRequestStatus(props:{access:GarageAccess;refreshRevision?:number}){
 return <RequestStatus key={JSON.stringify([props.access.accountId,props.access.token])} {...props}/>;
}
function RequestStatus({access,refreshRevision=0}:{access:GarageAccess;refreshRevision?:number}){
 const [attempt,setAttempt]=useState(0),[pending,setPending]=useState(false),[notice,setNotice]=useState('');
 const [summary,setSummary]=useState<{requestId:string;kind:'export'|'delete';message:string}|null>(null);
 const operation=useRef<AbortController|null>(null);
 useNavigationGuard(pending);
 useEffect(()=>()=>{operation.current?.abort();operation.current=null;},[access.accountId,access.token]);
 const [view,setView]=useState<{account:string;token:string;revision:number;attempt:number;phase:'ready'|'denied'|'error';data?:Snapshot}|null>(null);
 useEffect(()=>{setSummary(null);},[refreshRevision]);
 const current=view?.account===access.accountId&&view.token===access.token&&view.revision===refreshRevision&&view.attempt===attempt?view:null;
 useEffect(()=>{
  const controller=new AbortController();
  const identity={account:access.accountId,token:access.token,revision:refreshRevision,attempt};
  const publish=(phase:'ready'|'denied'|'error',data?:Snapshot)=>{if(!controller.signal.aborted)setView({...identity,phase,data});};
  void(async()=>{try{
   const r=await fetch('/api/identity/requests/status',{headers:{Authorization:'Bearer '+access.token},cache:'no-store',signal:controller.signal});
   if(r.status===401||r.status===403){publish('denied');return;}
   if(!r.ok)throw Error();
   const d:unknown=await r.json();if(!valid(d))throw Error();publish('ready',d);
  }catch{publish('error');}})();
  return()=>controller.abort();
 },[access.accountId,access.token,refreshRevision,attempt]);
 async function cancel(kind:'export'|'delete',r:Item){
  if(operation.current||r.state!=='PENDING'||!window.confirm('ยกเลิกคำขอนี้หรือไม่? จะไม่ลบข้อมูลรถหรือบัญชี'))return;
  const c=new AbortController();operation.current=c;setPending(true);setNotice('');setSummary(null);
  const timer=setTimeout(()=>c.abort(),15000);
  try{
   const response=await fetch('/api/identity/requests/cancel',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({kind,requestId:r.id}),cache:'no-store',signal:c.signal});
   if(operation.current!==c)return;
   if(response.status===409){setNotice('สถานะคำขอเปลี่ยนแล้ว กรุณาตรวจสอบสถานะล่าสุด');return;}
   if(!response.ok)throw Error();
   const result=await response.json();if(operation.current!==c)return;
   if(result.status!=='cancelled'||result.requestId!==r.id)throw Error();
   setNotice('ยกเลิกคำขอแล้ว');
  }catch{if(operation.current===c)setNotice('ยังยืนยันผลไม่ได้ โปรดตรวจสอบสถานะก่อนส่งคำขออีกครั้ง');}
  finally{clearTimeout(timer);if(operation.current===c){operation.current=null;setPending(false);setAttempt(x=>x+1);}}
 }
 async function prepare(kind:'export'|'delete',r:Item){
  if(operation.current||r.state!=='PENDING')return;
  const c=new AbortController();operation.current=c;setPending(true);setNotice('');setSummary(null);
  const timer=setTimeout(()=>c.abort(),15000);
  try{
   const response=await fetch('/api/identity/requests/prepare',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({kind,requestId:r.id}),cache:'no-store',signal:c.signal});
   if(operation.current!==c)return;
   if(response.status===409){setNotice('สถานะคำขอเปลี่ยนแล้ว กรุณาตรวจสอบสถานะล่าสุด');setAttempt(x=>x+1);return;}
   if(!response.ok)throw Error();
   const result=await response.json();if(operation.current!==c)return;
   if(result.status!=='prepared'||result.kind!==kind||result.requestId!==r.id||result.completed!==false)throw Error();
   if(kind==='export'){
    if(result.completeness!=='PARTIAL'||result.released!==false||result.data!==undefined)throw Error();
    setSummary({requestId:r.id,kind,message:'ตรวจสอบขอบเขตข้อมูลบัญชีเบื้องต้นแล้ว ยังต้องตรวจสอบข้อมูลรถ ข้อมูลอื่น และการส่งมอบคำขอ ขณะนี้ยังไม่มีการส่งสำเนาข้อมูล'+reviewMessage(result.reviewScope)});
   }else{
    if(result.reviewRequired!==true||result.executionAllowed!==false)throw Error();
    setSummary({requestId:r.id,kind,message:'ตรวจสอบความสัมพันธ์เบื้องต้นแล้ว ต้องทบทวนสิทธิ์และการเก็บรักษาข้อมูลก่อนดำเนินการ ยังไม่ได้ลบบัญชีหรือประวัติรถ'+reviewMessage(result.reviewScope)});
   }
  }catch{if(operation.current===c)setNotice('ยังไม่สามารถตรวจสอบข้อมูลเบื้องต้นได้ คำขอเดิมไม่ได้ถูกยืนยันว่าเสร็จสิ้น');}
  finally{clearTimeout(timer);if(operation.current===c){operation.current=null;setPending(false);}}
 }
 function group(kind:'export'|'delete',title:string,rows:Item[],more:boolean){return <section className="space-y-2"><h4 className="font-medium">{title}</h4>
 {rows.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีคำขอประเภทนี้</p>:<ul className="space-y-2">{rows.map(r=><li key={r.id} className="rounded-xl border border-border p-3"><p className="font-medium">{labels[r.state]}</p><p className="text-sm">ส่งคำขอ {format(r.requestedAt)}</p>{r.completedAt&&<p className="text-sm">เวลาที่ระบบบันทึกว่าดำเนินการเสร็จ {format(r.completedAt)}</p>}<p className="text-xs text-muted-foreground break-all">เลขอ้างอิง {r.id}</p>{r.state==='PENDING'&&<><Button type="button" disabled={pending} className="mt-2 w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>void prepare(kind,r)}>ตรวจสอบขอบเขตคำขอ</Button><Button type="button" disabled={pending} className="mt-2 w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>void cancel(kind,r)}>ยกเลิกคำขอ</Button>{summary?.requestId===r.id&&summary.kind===kind&&<p role="status" className="mt-2 text-sm">{summary.message}</p>}</>}</li>)}</ul>}
 {more&&<p className="text-xs text-muted-foreground">แสดง 20 รายการล่าสุด ยังมีคำขอก่อนหน้านี้</p>}</section>;}
 return <section aria-label="สถานะคำขอข้อมูลบัญชี" className="rounded-xl border border-border p-3 space-y-3">
 <h3 className="font-semibold">สถานะคำขอข้อมูลบัญชี</h3>
 <p className="text-sm">การรับคำขอไม่ใช่การลบข้อมูลหรือส่งมอบไฟล์ทันที หน้านี้แสดงเฉพาะสถานะที่บันทึกไว้ ไม่ใช่หลักฐานการส่งมอบข้อมูล</p>
 {!current?<p role="status">กำลังตรวจสอบ…</p>:current.phase==='denied'?<p role="alert">ไม่สามารถเข้าถึงคำขอของบัญชีนี้ได้</p>:current.phase==='error'?<p role="alert">ยังไม่สามารถตรวจสอบสถานะได้</p>:current.data&&<>{group('export','คำขอรับข้อมูล',current.data.exports,current.data.moreExports)}{group('delete','คำขอลบบัญชี',current.data.deletions,current.data.moreDeletions)}</>}
 <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={!current||pending} onClick={()=>{setSummary(null);setAttempt(x=>x+1);}}>ตรวจสอบสถานะล่าสุด</Button>
 {notice&&<p role="status" className="text-sm">{notice}</p>}
 </section>;
}
