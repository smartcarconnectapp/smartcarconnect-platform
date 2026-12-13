import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {Camera,Image as ImageIcon} from 'lucide-react';
import type {GarageAccess} from './identity';
import {prepareImage} from './local-ocr';
type Evidence={id:string;recordId:string;state:string;reviewedKm:number|null;reviewedAt:string|null;clearedAt:string|null;recordKm:number;superseded:boolean};
const cap=524288;
async function compact(file:File){
 const original=await prepareImage(file),c=document.createElement('canvas');
 try{
  const scale=Math.min(1,1600/Math.max(original.width,original.height));
  c.width=Math.max(1,Math.round(original.width*scale));c.height=Math.max(1,Math.round(original.height*scale));
  const ctx=c.getContext('2d');if(!ctx)throw Error('เปิดภาพไม่ได้');
  ctx.drawImage(original,0,0,c.width,c.height);
  for(const quality of [.86,.72,.58]){
   const b=await new Promise<Blob|null>(resolve=>c.toBlob(resolve,'image/jpeg',quality));
   if(b&&b.size<=cap)return b;
  }
  throw Error('ภาพยังใหญ่เกิน 512 KB กรุณาเลือกภาพเฉพาะหน้าปัด');
 }finally{original.width=0;original.height=0;c.width=0;c.height=0;}
}
async function base64(b:Blob){const bytes=new Uint8Array(await b.arrayBuffer());let s='';for(let i=0;i<bytes.length;i+=8192)s+=String.fromCharCode(...bytes.subarray(i,i+8192));return btoa(s);}
export function TemporaryEvidencePanel({access,vehicleId,record,onClose}:{access:GarageAccess;vehicleId:string;record:{id:string;valueKm:number;superseded?:boolean};onClose:()=>void}){
 const [row,setRow]=useState<Evidence|null>(null),[loaded,setLoaded]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[preview,setPreview]=useState(''),[selected,setSelected]=useState(false),[viewed,setViewed]=useState(false);
 const blob=useRef<Blob|null>(null),id=useRef(''),objectUrl=useRef(''),seq=useRef(0),locked=useRef(false),request=useRef<AbortController|null>(null),camera=useRef<HTMLInputElement>(null),gallery=useRef<HTMLInputElement>(null);
 function clear(){if(objectUrl.current)URL.revokeObjectURL(objectUrl.current);objectUrl.current='';setPreview('');setViewed(false);}
 function show(b:Blob){clear();objectUrl.current=URL.createObjectURL(b);setPreview(objectUrl.current);}
 async function run(action:string,extra:Record<string,string>={}){
  if(locked.current)return;
  const n=++seq.current,ctrl=new AbortController();request.current=ctrl;locked.current=true;setBusy(true);setMessage('');
  try{
   const response=await fetch('/api/evidence/odometer',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action,recordId:record.id,...extra}}),cache:'no-store',signal:ctrl.signal});
   if(n!==seq.current)return;
   if(!response.ok){if(response.status===401||response.status===403){clear();blob.current=null;setSelected(false);setLoaded(false);setRow(null);}throw Error(response.status===429?'จำนวนภาพรอตรวจสอบเต็ม กรุณาจัดการรายการเดิม':response.status===409?'รายการเปลี่ยนแปลง กรุณาโหลดใหม่':'ยังไม่สามารถยืนยันผลได้ กรุณาลองโหลดสถานะใหม่');}
   const data=await response.json();if(n!==seq.current)return;
   if(data.status!=='ready'||(data.evidence!==null&&data.evidence?.recordId!==record.id))throw Error('ข้อมูลหลักฐานไม่ตรงรายการ');
   setLoaded(true);setRow(data.evidence);
   if(data.evidence?.state!=='RESERVED'){blob.current=null;id.current='';setSelected(false);}
   if(action!=='view'&&data.evidence?.state!=='RESERVED')clear();
   if(action==='view'&&data.evidence?.state==='READY'&&typeof data.image==='string'&&data.image.length<=699052){
    const bytes=Uint8Array.from(atob(data.image),c=>c.charCodeAt(0));if(bytes.length>cap)throw Error('ภาพใหญ่เกินขอบเขต');
    show(new Blob([bytes],{type:'image/jpeg'}));
   }
   if(data.pending)setMessage('ยังมีงานรอดำเนินการ กรุณาลองโหลดสถานะใหม่');
  }catch(e){if(n===seq.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่สามารถยืนยันผล');}
  finally{if(n===seq.current){locked.current=false;setBusy(false);}}
 }
 useEffect(()=>{clear();setRow(null);setLoaded(false);blob.current=null;setSelected(false);id.current='';void run('list');return()=>{++seq.current;request.current?.abort();locked.current=false;if(objectUrl.current)URL.revokeObjectURL(objectUrl.current);blob.current=null;};},[access.token,vehicleId,record.id]);
 async function select(e:React.ChangeEvent<HTMLInputElement>){
  const f=e.currentTarget.files?.[0];e.currentTarget.value='';if(!f||locked.current||row||record.superseded)return;
  const n=++seq.current;locked.current=true;setBusy(true);clear();setSelected(false);blob.current=null;setMessage('');
  try{const b=await compact(f);if(n!==seq.current)return;blob.current=b;id.current=crypto.randomUUID();show(b);setSelected(true);}
  catch(e){if(n===seq.current)setMessage(e instanceof Error?e.message:'เตรียมภาพไม่สำเร็จ');}
  finally{if(n===seq.current){locked.current=false;setBusy(false);}}
 }
 async function upload(){if(!blob.current||!id.current||locked.current)return;const b=blob.current,requestId=id.current,n=seq.current;locked.current=true;setBusy(true);try{const image=await base64(b);if(n!==seq.current)return;locked.current=false;setBusy(false);await run('upload',{attachmentId:requestId,image});}catch{if(n===seq.current){locked.current=false;setBusy(false);setMessage('เตรียมภาพไม่สำเร็จ');}}}
 const state=row?.state;
 return <section className="mt-3 space-y-2 rounded-xl border border-border p-3" aria-label="หลักฐานเลขไมล์ชั่วคราว">
  <div className="flex justify-between items-center gap-2"><p className="font-semibold">ภาพหลักฐานชั่วคราว</p><Button type="button" disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={onClose}>ปิด</Button></div>
  <p className="text-sm">{record.valueKm.toLocaleString('th-TH')} กม. · เจ้าของตรวจสอบภาพเอง ไม่ใช่การรับรองโดยฝ่ายบัญชี</p>
  <p className="text-xs text-muted-foreground">ระบบจะลบภาพหลังยืนยัน ภาพที่ยังส่งไม่สำเร็จหมดอายุใน 24 ชั่วโมง ส่วนภาพที่ส่งสำเร็จจะเก็บเป็นส่วนตัวจนกว่าจะยืนยันหรือลบโดยผู้มีสิทธิ์ เก็บเฉพาะผลการตรวจสอบที่ยืนยันแล้ว</p>
  {message&&<p role="status" className="text-sm">{message}</p>}
  {preview&&<img alt="ภาพหลักฐานเลขไมล์" className="max-h-72 w-full object-contain" src={preview} onLoad={()=>{if(state==='READY')setViewed(true);}}/>}
  {loaded&&!row&&!record.superseded&&<><input ref={camera} type="file" capture="environment" accept="image/jpeg,image/png" className="hidden" onChange={select}/><input ref={gallery} type="file" accept="image/jpeg,image/png" className="hidden" onChange={select}/><div className="flex flex-wrap gap-2"><Button type="button" disabled={busy||selected} onClick={()=>camera.current?.click()}><Camera size={16}/> ถ่ายภาพหลักฐาน</Button><Button type="button" disabled={busy||selected} onClick={()=>gallery.current?.click()}><ImageIcon size={16}/> เลือกภาพหลักฐาน</Button></div></>}
  {selected&&(state===undefined||state==='RESERVED')&&<Button type="button" disabled={busy} onClick={()=>void upload()}>ส่งภาพชั่วคราว</Button>}
  {state==='RESERVED'&&<p className="text-sm">ยังไม่ยืนยันการอัปโหลด</p>}
  {state==='READY'&&!row?.superseded&&<><Button type="button" disabled={busy} onClick={()=>void run('view',{attachmentId:row!.id})}>เปิดภาพเพื่อตรวจสอบ</Button><Button type="button" disabled={busy||!viewed} onClick={()=>{clear();void run('confirm',{attachmentId:row!.id,reviewedKm:String(record.valueKm)});}}>ตรวจแล้วตรงกับเลขไมล์ — ยืนยันและลบภาพ</Button></>}
  {(state==='RESERVED'||state==='READY')&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{clear();blob.current=null;setSelected(false);void run('remove',{attachmentId:row!.id});}}>ยกเลิกและลบภาพ</Button>}
  {state==='CONFIRMED_PENDING_DELETE'&&<p role="status">ยืนยันแล้ว · ยังรอตรวจสอบการลบไฟล์</p>}
  {state==='REMOVAL_PENDING_DELETE'&&<p role="status">ยังรอการลบภาพ</p>}
  {state==='CONFIRMED_CLEARED'&&<p role="status">เจ้าของยืนยันแล้ว {row?.reviewedKm?.toLocaleString('th-TH')} กม. · ลบภาพจาก Storage แล้ว{row?.superseded?' (เป็นรายการเดิมที่ถูกแก้ไขแล้ว)':''}</p>}
  <Button type="button" disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{clear();void run('list');}}>{busy?'กำลังดำเนินการ':'โหลดสถานะใหม่'}</Button>
 </section>;
}
