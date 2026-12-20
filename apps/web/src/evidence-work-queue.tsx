import {HandoffPhotoSubmit,HandoffPhotoReview,HandoffDirectEntry,evidencePhotosEnabled} from './evidence-handoff-photos';
import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {companyEvidenceChanged,companyEvidenceEnabled,evidencePermissionsEnabled} from './vehicle-handoff-owner';

const events={
 ODOMETER:'เลขไมล์',FUEL:'เติมน้ำมัน',CHARGING:'ชาร์จไฟ',EXPENSE:'ค่าใช้จ่าย',OIL_CHANGE:'เปลี่ยนถ่ายน้ำมันเครื่อง',
 TIMING_BELT:'เปลี่ยนสายพานไทม์มิง',TIRES:'เปลี่ยนยาง',BRAKES:'งานเบรก',SERVICE:'ซ่อมบำรุง',TAX:'ภาษี',INSURANCE:'ประกันภัย',
};
type Job={jobId:string;eventType:keyof typeof events;state:'PENDING'|'CONFIRMED_PENDING_DELETE';createdAt:string;odometerPhotos:number;billPhotos:number};
type Car={vehicleId:string;periodId:string;label:string;canReview:boolean;canSubmit:boolean;directTypes?:string[];jobs:Job[]};
type Queue={vehicles:Car[];next:string|null};
const date=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
export function EvidenceWorkQueue({access,company=false}:{access:GarageAccess;company?:boolean}){
 const [queue,setQueue]=useState<Queue|null>(null),[cursor,setCursor]=useState<string|null>(null);
 const [error,setError]=useState(false),[revision,setRevision]=useState(0),[waiting,setWaiting]=useState(false);
 const hasScope=useRef(false);
 const [recorded,setRecorded]=useState('');
 useEffect(()=>{
  if(!evidencePermissionsEnabled||(company&&!companyEvidenceEnabled))return;
  let current:AbortController|undefined;
  async function reload(clear=false){
   current?.abort();
   const request=new AbortController();
   current=request;
   if(clear)setQueue(null);
   setWaiting(true);setError(false);
   try{
    const response=await fetch('/api/vehicles/evidence-permissions',{method:'POST',cache:'no-store',signal:request.signal,
     headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},
     body:JSON.stringify({action:'work-queue',...(cursor?{after:cursor}:{}),...(company?{companyEvidence:true}:{})})});
    if(!response.ok)throw new Error('queue');
    const result=await response.json();
    if(result.status!=='ready'||!Array.isArray(result.vehicles))throw new Error('queue');
    if(!request.signal.aborted){hasScope.current=result.vehicles.length>0;setQueue(result);}
   }catch{if(!request.signal.aborted){setQueue(null);setError(true);}}
   finally{if(!request.signal.aborted)setWaiting(false);}
  }
  const visibility=()=>{
   if(document.hidden){current?.abort();setQueue(null);}
   else void reload(true);
  };
  if(!document.hidden)void reload(true);
  document.addEventListener('visibilitychange',visibility);
  if(company)window.addEventListener(companyEvidenceChanged,visibility);
  const interval=window.setInterval(()=>{if(hasScope.current&&!document.hidden)void reload();},30000);
  return()=>{current?.abort();document.removeEventListener('visibilitychange',visibility);window.clearInterval(interval);if(company)window.removeEventListener(companyEvidenceChanged,visibility);};
 },[access.token,cursor,revision,company]);
 if(!evidencePermissionsEnabled||(company&&!companyEvidenceEnabled)||(!queue?.vehicles.length&&!cursor&&!(error&&hasScope.current)&&!recorded))return null;
 return <section aria-label={company?'คิวหลักฐานรถบริษัท':'คิวหลักฐานรถ'} className="space-y-3 rounded-xl border border-border bg-surface p-4">
  <h2 className="font-semibold">{company?'คิวหลักฐานรถบริษัท':'คิวหลักฐานรถ'}</h2>
  <p className="text-sm">แสดงเฉพาะรถที่คุณได้รับสิทธิ์</p>
  {recorded&&<p role="status">{recorded}</p>}
  {queue?.vehicles.map(car=><article key={car.vehicleId} className="space-y-2 rounded-xl border border-border p-3">
   <h3 className="font-medium">{car.label}</h3>
   <p className="text-sm">{car.canReview?'ตรวจหลักฐานได้':'ดูรายการที่คุณส่ง'}</p>
   {evidencePhotosEnabled&&car.canSubmit&&<HandoffPhotoSubmit key={access.token} access={access} scope={{vehicleId:car.vehicleId,periodId:car.periodId,...(company?{companyEvidence:true as const}:{})}}
     events={events} jobs={car.jobs} onChange={()=>setRevision(n=>n+1)}/>}
   {evidencePhotosEnabled&&!!car.directTypes?.length&&<HandoffDirectEntry key={'direct-'+access.token}
    access={access} scope={{vehicleId:car.vehicleId,periodId:car.periodId,...(company?{companyEvidence:true as const}:{})}} types={car.directTypes} events={events}
    onRecorded={()=>{setRecorded('บันทึกเข้าประวัติรถแล้ว');setRevision(n=>n+1);}}/>}
   {car.jobs.length===0?<p className="text-sm">ยังไม่มีรายการในคิว</p>:<ul className="divide-y divide-border">
    {car.jobs.map(job=><li className="py-2" key={job.jobId}>
     <p>{events[job.eventType]} · {job.state==='CONFIRMED_PENDING_DELETE'?'รอเคลียร์ภาพ':job.odometerPhotos+job.billPhotos?'รอตรวจหลักฐาน':'รอรับภาพ'}</p>
     <p className="text-sm">{date.format(new Date(job.createdAt))}
      {job.state==='PENDING'&&' · รูปเลขไมล์ '+job.odometerPhotos+' · รูปบิล '+job.billPhotos}</p>
     {evidencePhotosEnabled&&job.state==='PENDING'&&job.odometerPhotos+job.billPhotos>0&&
      <HandoffPhotoReview key={access.token} access={access} scope={{vehicleId:car.vehicleId,periodId:car.periodId,...(company?{companyEvidence:true as const}:{})}} jobId={job.jobId} eventType={job.eventType} onRecorded={()=>{setRecorded('บันทึกเข้าประวัติรถและล้างรูปชั่วคราวแล้ว');setRevision(n=>n+1);}}/>}
    </li>)}
   </ul>}
  </article>)}
  {error&&<p role="alert">โหลดคิวไม่ได้ กรุณาลองใหม่</p>}
  {cursor&&<Button type="button" variant="secondary" onClick={()=>{setQueue(null);setCursor(null);}}>กลับหน้าแรก</Button>}
  {queue?.next&&<Button type="button" variant="secondary" onClick={()=>{setCursor(queue.next);setQueue(null);}}>รถชุดถัดไป</Button>}
  <Button type="button" variant="secondary" disabled={waiting} onClick={()=>{setQueue(null);setRevision(x=>x+1);}}>อัปเดตคิว</Button>
 </section>;
}
