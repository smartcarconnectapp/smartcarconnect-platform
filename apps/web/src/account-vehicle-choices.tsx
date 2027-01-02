import {ConfirmRecordingStop} from './account-confirm-stop';
import {useEffect,useRef,useState} from 'react';
type Choice='transfer'|'stop_recording';
type Summary={receipt?:{vehicles:number;drafts:number};transferred:number;unresolved:number;historyReview:boolean};
type Vehicle={awaitingAcceptance:boolean;periodId:string;kind:'PERSONAL'|'ORGANIZATION';label:string;choice:Choice|null;revision:number};
const valid=(v:Vehicle)=>v&&typeof v.awaitingAcceptance==='boolean'&&typeof v.periodId==='string'&&/^[0-9a-f-]{36}$/.test(v.periodId)&&
 typeof v.label==='string'&&['PERSONAL','ORGANIZATION'].includes(v.kind)&&Number.isSafeInteger(v.revision)&&v.revision>=0&&
 (v.revision===0?v.choice===null:v.choice==='transfer'||v.choice==='stop_recording');

export function VehicleChoices({token,requestId}:{token:string;requestId:string}){
 const [summary,setSummary]=useState<Summary|null>(null);
 const [cars,setCars]=useState<Vehicle[]>([]);
 const [state,setState]=useState<'loading'|'review'|'saving'|'error'|'conflict'>('loading');
 const request=useRef<AbortController|null>(null);
 async function load(car?:Vehicle,choice?:Choice){
  if(request.current)return;
  const c=new AbortController();request.current=c;
  setState(car?'saving':'loading');
  try{
   const response=await fetch('/api/identity/requests/vehicles',{
    method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},
    body:JSON.stringify(car?{requestId,periodId:car.periodId,revision:car.revision,choice}:{requestId}),
    signal:AbortSignal.any([c.signal,AbortSignal.timeout(12000)]),cache:'no-store',redirect:'error'
   });
   if(c.signal.aborted)return;
   if(response.status===409){setCars([]);setState('conflict');return;}
   if(!response.ok)throw Error();
   const result=await response.json();
   if(c.signal.aborted)return;
   if(result.retentionReviewRequired!==true||typeof result.historyReview!=='boolean'||
      ![result.transferred,result.unresolved].every(v=>Number.isSafeInteger(v)&&v>=0)||
      result.status!=='review'||result.requestId!==requestId||result.executionAllowed!==false||
      result.completed!==false||!Array.isArray(result.vehicles)||!result.vehicles.every(valid)||
      new Set(result.vehicles.map((v:Vehicle)=>v.periodId)).size!==result.vehicles.length)throw Error();
   if(car&&!result.vehicles.some((v:Vehicle)=>v.periodId===car.periodId&&v.choice===choice&&v.revision===car.revision+1))throw Error();
   if(result.receipt!=null&&(![result.receipt.vehicles,result.receipt.drafts].every(v=>Number.isSafeInteger(v)&&v>=0&&v<=1000)||
    result.receipt.vehicles+result.receipt.drafts===0))throw Error();
   setSummary({receipt:result.receipt,transferred:result.transferred,unresolved:result.unresolved,historyReview:result.historyReview});
   setCars(result.vehicles);setState('review');
  }catch{if(!c.signal.aborted){setCars([]);setState('error');}}
  finally{if(request.current===c)request.current=null;}
 }
 useEffect(()=>{
  const reset=()=>{request.current?.abort();request.current=null;setCars([]);setState('loading');};
  const refresh=()=>{reset();if(!document.hidden)void load();};
  refresh();
  document.addEventListener('visibilitychange',refresh);
  return ()=>{document.removeEventListener('visibilitychange',refresh);request.current?.abort();request.current=null;};
 },[token,requestId]);
 if(state==='loading')return <p role="status">กำลังตรวจรถในบัญชี…</p>;
 if(state==='error'||state==='conflict')return <div role="alert">
  {state==='conflict'?'สิทธิ์หรือข้อมูลรถเปลี่ยนแล้ว':'ยังยืนยันรายการรถไม่ได้'} ยังไม่มีการโอนหรือลบรถ
  <button type="button" className="block min-h-11 underline" onClick={()=>void load()}>ตรวจรายการรถใหม่</button>
 </div>;
 if(!summary)return null;
 if(summary.receipt)return <section aria-label="ผลการยกเลิกการบันทึก" className="mt-3 space-y-2 text-sm">
  <p role="status">ยกเลิกการบันทึกแล้ว {summary.receipt.vehicles} คัน · ยกเลิกรายการรอยืนยัน {summary.receipt.drafts} รายการ ประวัติเดิมยังอยู่ บัญชียังไม่ถูกลบ</p>
  {cars.length>0&&<p role="alert">พบรถที่ใช้งานอยู่หลังยืนยัน ต้องตรวจรายการใหม่ก่อนดำเนินการต่อ</p>}
  {summary.transferred>0&&<p>รถที่โอนสำเร็จแล้ว {summary.transferred} คัน ไม่ได้รับผลกระทบ</p>}
 </section>;
 return <section aria-label="เลือกวิธีจัดการรถ" className="mt-3 space-y-3 text-sm">
  <h4 className="font-semibold">ก่อนลบบัญชี เลือกวิธีจัดการรถแต่ละคัน</h4>
  <p>การเลือกในหน้านี้ยังไม่ยกเลิกการบันทึกหรือโอนรถ รถที่โอนสำเร็จแล้วจะไม่เปลี่ยนแปลง</p>
  {summary.transferred>0&&<p>ยืนยันการโอนสำเร็จแล้ว {summary.transferred} คัน</p>}
  {summary.unresolved>0&&<p role="alert">รอตรวจหลักฐานการเปลี่ยนสิทธิ์ {summary.unresolved} คัน ยังไม่นับว่าโอนสำเร็จ</p>}
  {summary.historyReview&&<p>ยังต้องตรวจประวัติรถและหลักฐานที่ต้องเก็บไว้ก่อนปิดคำขอ</p>}
  {!cars.length&&<p>ไม่พบรถที่ต้องเลือกเพิ่มเติม ยังไม่ได้ลบบัญชี</p>}
  {cars.map((car,i)=><fieldset key={car.periodId} disabled={state==='saving'} className="rounded-lg border p-2">
   <legend className="break-words font-medium">{i+1}. {car.label} · {car.kind==='PERSONAL'?'รถส่วนตัว':'รถองค์กร'}</legend>
   <label className="flex min-h-11 items-center gap-2"><input type="radio" name={car.periodId} checked={car.choice==='transfer'} onChange={()=>void load(car,'transfer')}/>โอนสิทธิ์ให้ผู้อื่น</label>
   <label className="flex min-h-11 items-center gap-2"><input type="radio" name={car.periodId} checked={car.choice==='stop_recording'} onChange={()=>void load(car,'stop_recording')}/>ยกเลิกการบันทึกและเก็บประวัติเดิม</label>
   <p>{car.choice==='transfer'?(car.awaitingAcceptance?'ส่งคำเชิญแล้ว รอผู้รับยืนยัน':'ยังไม่มีคำเชิญที่ใช้งานได้ ต้องเริ่มโอนและรอผู้รับยืนยัน'):car.choice==='stop_recording'?'เมื่อยืนยันยกเลิกการบันทึก รถคันนี้จะหยุดรับรายการใหม่และยุติการแชร์ ประวัติเดิมจะยังอยู่':'ยังไม่ได้เลือก'}</p>
  </fieldset>)}
  {cars.length>0&&<p role="status">{state==='saving'?'กำลังบันทึกตัวเลือก…':'เลือกแล้ว '+cars.filter(c=>c.choice).length+' จาก '+cars.length+' คัน · ยังไม่ได้ลบบัญชี'}</p>}
  <button type="button" className="min-h-11 underline" disabled={state==='saving'} onClick={()=>void load()}>ตรวจผลโอนล่าสุด</button>
  {import.meta.env.VITE_SCC_ACCOUNT_STOP_RECORDING_ENABLED==='true'&&state==='review'&&summary.unresolved===0&&
   cars.every(c=>c.kind==='PERSONAL'&&c.choice==='stop_recording'&&!c.awaitingAcceptance)&&
   <ConfirmRecordingStop key={requestId+JSON.stringify(cars.map(c=>[c.periodId,c.revision]))} token={token} requestId={requestId} onStopped={()=>void load()}/>}
 </section>;
}
