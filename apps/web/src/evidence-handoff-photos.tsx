import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {compact,base64} from './private-image';
import type {GarageAccess} from './identity';

export const evidencePhotosEnabled=import.meta.env.VITE_SCC_VEHICLE_EVIDENCE_PHOTOS_ENABLED==='true';
type Scope={vehicleId:string;periodId:string};
type Photo={photoId:string;kind:'ODOMETER'|'BILL'};
const label=(kind:Photo['kind'])=>kind==='ODOMETER'?'เลขไมล์':'บิลหรือใบเสร็จ';
async function call(access:GarageAccess,scope:Scope,data:object,signal:AbortSignal){
 const r=await fetch('/api/vehicles/evidence-photos',{method:'POST',cache:'no-store',signal,
 headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({...scope,...data})});
 const result=await r.json();
 if(!r.ok||result.status!=='ready')throw new Error(r.status===403?'คุณไม่มีสิทธิ์ทำรายการนี้แล้ว':result.status==='odometer_conflict'?'เลขไมล์ไม่สอดคล้องกับรายการก่อนหรือหลัง กรุณาตรวจวันที่และเลขไมล์':result.status==='unsupported'?'เหตุการณ์นี้ยังบันทึกจากคิวไม่ได้':result.status==='limit'?'พื้นที่รูปชั่วคราวเต็ม กรุณาเคลียร์รายการที่ค้างอยู่':r.status===409?'เหตุการณ์นี้มีรูปซ้ำหรือรายการเดิมยังไม่ถูกเคลียร์':'ทำรายการไม่สำเร็จ กรุณาลองใหม่');
 return result;
}
function message(e:unknown){return e instanceof Error?e.message:'ทำรายการไม่สำเร็จ';}

export function HandoffPhotoSubmit({access,scope,events,jobs,onChange}:{access:GarageAccess;scope:Scope;events:Record<string,string>;jobs:{jobId:string;eventType:string;state:string}[];onChange:()=>void}){
 const [event,setEvent]=useState('FUEL'),[kind,setKind]=useState<Photo['kind']>('ODOMETER');
 const [selection,setSelection]=useState<{file:File;photoId:string;jobId:string}|null>(null);
 const [notice,setNotice]=useState(''),[busy,setBusy]=useState(false);
 const running=useRef<AbortController|null>(null),input=useRef<HTMLInputElement>(null);
 useEffect(()=>()=>running.current?.abort(),[access.token,scope.vehicleId,scope.periodId]);
 const existing=jobs.find(x=>x.eventType===event);
 const blocked=existing?.state==='CONFIRMED_PENDING_DELETE';
 function clear(){setSelection(null);if(input.current)input.current.value='';}
 async function send(){
  if(!selection||blocked||running.current)return;
  const request=new AbortController();running.current=request;setBusy(true);setNotice('');
  try{
   const image=await base64(await compact(selection.file));
   if(request.signal.aborted)return;
   await call(access,scope,{action:'photo-upload',jobId:selection.jobId,photoId:selection.photoId,eventType:event,kind,image},request.signal);
   if(!request.signal.aborted){clear();setNotice('ส่งรูปเรียบร้อยแล้ว');onChange();}
  }catch(e){if(!request.signal.aborted)setNotice(message(e));}
  finally{if(running.current===request){running.current=null;if(!request.signal.aborted)setBusy(false);}}
 }
 if(!evidencePhotosEnabled)return null;
 return <details className="space-y-2">
  <summary>ส่งรูปหลักฐาน</summary>
  <fieldset disabled={busy} className="grid gap-2">
   <label>เหตุการณ์ <select value={event} onChange={e=>{setEvent(e.target.value);clear();setNotice('');}}>
    {Object.entries(events).map(([k,v])=><option value={k} key={k}>{v}</option>)}
   </select></label>
   {blocked?<p>รอเคลียร์ภาพของเหตุการณ์นี้ก่อนส่งรูปเพิ่ม</p>:<>
    <label>ประเภทรูป <select value={kind} onChange={e=>{setKind(e.target.value as Photo['kind']);clear();setNotice('');}}>
     <option value="ODOMETER">เลขไมล์</option><option value="BILL">บิลหรือใบเสร็จ</option>
    </select></label>
    <label>เลือกรูปหลักฐาน <input type="file" ref={input} accept="image/jpeg,image/png" onChange={e=>{
     const file=e.currentTarget.files?.[0];setNotice('');setSelection(file?{file,jobId:existing?.jobId??crypto.randomUUID(),photoId:crypto.randomUUID()}:null);
    }}/></label>
    <Button type="button" disabled={busy||!selection} onClick={()=>void send()}>{busy?'กำลังส่งรูป…':'ส่งรูป'}</Button>
   </>}
  </fieldset>
  {notice&&<p role="status">{notice}</p>}
 </details>;
}

const categories=[['OTHER','อื่น ๆ'],['MAINTENANCE','บำรุงรักษา'],['REPAIR_PARTS','อะไหล่'],['LABOR','ค่าแรง'],['TOLL','ค่าทางด่วน'],['PARKING','ค่าจอดรถ'],['CAR_WASH','ล้างรถ'],['ACCESSORIES','อุปกรณ์เสริม']];
function ConfirmEntry({eventType,canOdometer,photos,save,busy}:{eventType:string;canOdometer:boolean;photos:Photo[];save:(entry:object)=>void;busy:boolean}){
 const [checked,setChecked]=useState(false);
 const needsKm=eventType==='ODOMETER'||photos.some(x=>x.kind==='ODOMETER');
 const money=['FUEL','CHARGING','EXPENSE'].includes(eventType);
 const initial=new Date();
 const localNow=new Date(initial.getTime()-initial.getTimezoneOffset()*60000).toISOString().slice(0,16);
 return <form className="space-y-2" onSubmit={e=>{
  e.preventDefault();if(!checked||busy)return;
  const data=new FormData(e.currentTarget), date=new Date(String(data.get('occurredAt')));
  if(!Number.isFinite(date.getTime())||(needsKm&&!canOdometer))return;
  const entry:Record<string,unknown>={occurredAt:date.toISOString(),photos:photos.map(p=>p.photoId)};
  for(const k of ['odometerKm','amount','quantity','note','category']){const v=String(data.get(k)??'').trim();if(v)entry[k]=v;}
  save(entry);
 }}>
  <h4 className="font-medium">บันทึกเข้าประวัติรถ</h4>
  <fieldset disabled={busy} className="grid gap-2">
   <label>วันและเวลาที่เกิดเหตุการณ์ <input name="occurredAt" type="datetime-local" required defaultValue={localNow}/></label>
   {canOdometer&&<label>เลขไมล์ (กม.) <input name="odometerKm" inputMode="numeric" pattern="[0-9]{1,9}" required={needsKm}/></label>}
   {money&&<label>ยอดเงิน (บาท) <input name="amount" inputMode="decimal" pattern="[0-9]{1,10}([.][0-9]{1,2})?" required/></label>}
   {eventType==='EXPENSE'&&<label>หมวดค่าใช้จ่าย <select name="category">{categories.map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>}
   {(eventType==='FUEL'||eventType==='CHARGING')&&<label>{eventType==='FUEL'?'จำนวนลิตร':'จำนวน kWh'} <input name="quantity" inputMode="decimal" pattern="[0-9]{1,8}([.][0-9]{1,4})?"/></label>}
   {eventType!=='ODOMETER'&&<label>หมายเหตุ <input name="note" maxLength={300}/></label>}
   <label className="flex gap-2"><input type="checkbox" checked={checked} onChange={e=>setChecked(e.target.checked)}/>ตรวจข้อมูลแล้ว ล้างรูปได้หลังบันทึกสำเร็จ</label>
   {needsKm&&!canOdometer&&<p>ขอสิทธิ์บันทึกเลขไมล์จากเจ้าของรถก่อนยืนยันรูปชุดนี้</p>}
   <Button type="submit" disabled={!checked||busy||(needsKm&&!canOdometer)}>ยืนยันบันทึกและล้างรูป</Button>
  </fieldset>
 </form>;
}
export function HandoffPhotoReview({access,scope,jobId,eventType,onRecorded}:{access:GarageAccess;scope:Scope;jobId:string;eventType:string;onRecorded:()=>void}){
 const [canConfirm,setCanConfirm]=useState(false),[canOdometer,setCanOdometer]=useState(false);
 const [open,setOpen]=useState(false),[photos,setPhotos]=useState<Photo[]>([]),[image,setImage]=useState<string|null>(null);
 const [notice,setNotice]=useState(''),[busy,setBusy]=useState(false);
 const url=useRef<string|null>(null),running=useRef<AbortController|null>(null);
 function clear(){if(url.current)URL.revokeObjectURL(url.current);url.current=null;setImage(null);}
 function close(){setCanConfirm(false);setCanOdometer(false);running.current?.abort();running.current=null;clear();setOpen(false);setPhotos([]);setNotice('');setBusy(false);}
 useEffect(()=>{
  function hidden(){if(document.hidden)close();}
  document.addEventListener('visibilitychange',hidden);
  return()=>{running.current?.abort();running.current=null;if(url.current)URL.revokeObjectURL(url.current);url.current=null;
   document.removeEventListener('visibilitychange',hidden);};
 },[]);
 async function run(photo?:Photo){
  running.current?.abort();clear();const request=new AbortController();running.current=request;setOpen(true);setNotice('');setBusy(true);
  try{
   const r=await call(access,scope,photo?{action:'photo-view',jobId,photoId:photo.photoId}:{action:'photo-list',jobId},request.signal);
   if(request.signal.aborted)return;
   if(!photo){setPhotos(r.photos);setCanConfirm(r.canConfirm===true);setCanOdometer(r.canOdometer===true);return;}
   if(typeof r.image!=='string'||r.image.length>699052)throw new Error('เปิดรูปไม่สำเร็จ');
   const bytes=Uint8Array.from(atob(r.image),c=>c.charCodeAt(0));
   if(bytes.length>524288)throw new Error('เปิดรูปไม่สำเร็จ');
   url.current=URL.createObjectURL(new Blob([bytes],{type:'image/jpeg'}));setImage(url.current);
  }catch(e){if(!request.signal.aborted){clear();setNotice(message(e));}}
  finally{if(running.current===request){running.current=null;if(!request.signal.aborted)setBusy(false);}}
 }
 useEffect(()=>{
  if(!open)return;
  const request=new AbortController();
  const expiry=window.setInterval(()=>{
   void call(access,scope,{action:'photo-list',jobId},request.signal).catch(()=>{if(!request.signal.aborted)close();});
  },25000);
  return()=>{request.abort();window.clearInterval(expiry);};
 },[open,image,access.token,jobId]);
 async function save(entry:object){
  if(running.current)return;
  clear();const request=new AbortController();running.current=request;setBusy(true);setNotice('');
  try{await call(access,scope,{action:'photo-confirm',jobId,entry},request.signal);
   if(!request.signal.aborted){close();onRecorded();}
  }catch(e){if(!request.signal.aborted)setNotice(message(e));}
  finally{if(running.current===request){running.current=null;if(!request.signal.aborted)setBusy(false);}}
 }
 if(!evidencePhotosEnabled)return null;
 if(!open)return <Button variant="secondary" type="button" onClick={()=>void run()}>ดูรูปหลักฐาน</Button>;
 return <div className="space-y-2 rounded-xl border border-border p-2">
  <Button type="button" variant="secondary" onClick={close}>ปิดรูปหลักฐาน</Button>
  {photos.map((p,i)=><Button key={p.photoId} type="button" disabled={busy} variant="secondary" onClick={()=>void run(p)}>
   {label(p.kind)}{p.kind==='BILL'?' '+(photos.slice(0,i).filter(x=>x.kind==='BILL').length+1):''}
  </Button>)}
  {canConfirm&&photos.length>0&&<ConfirmEntry eventType={eventType} canOdometer={canOdometer} photos={photos} save={entry=>void save(entry)} busy={busy}/>}
  {image&&<img src={image} className="max-h-96 object-contain" alt="รูปหลักฐานชั่วคราว"/>}
  {notice&&<p role="alert">{notice}</p>}
 </div>;
}
