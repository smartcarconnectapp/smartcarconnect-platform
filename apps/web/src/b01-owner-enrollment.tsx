import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';

type Device={sourceId:string;enrolledAt:string;state:'PENDING'|'ENROLLED'};
type Code={sourceId:string;enrollmentTicket:string;validUntil:string};
export function B01OwnerEnrollment({assignmentId,token,disabled}:{assignmentId:string;token:string;disabled:boolean}) {
 const [devices,setDevices]=useState<Device[]|null>(null);
 const [code,setCode]=useState<Code|null>(null),[busy,setBusy]=useState(false),[note,setNote]=useState('');
 const controller=useRef<AbortController|null>(null);
 useEffect(()=>()=>controller.current?.abort(),[]);
 useEffect(()=>{
  if(!code)return;
  const remaining=Date.parse(code.validUntil)-Date.now();
  const timeout=setTimeout(()=>setCode(null),Math.max(0,remaining));
  return ()=>clearTimeout(timeout);
 },[code]);
 async function run(action:'issue'|'revoke'|'list',sourceId?:string){
  if(busy||disabled||controller.current||action==='revoke'&&!sourceId)return;
  const c=new AbortController();controller.current=c;setBusy(true);setNote('');
  const timeout=setTimeout(()=>c.abort(),10000);
  try{
   const response=await fetch('/api/b01/android/'+action,{method:'POST',cache:'no-store',redirect:'error',
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},signal:c.signal,
    body:JSON.stringify({assignmentId,...(action==='revoke'?{sourceId}:{})})});
   const res=await response.json();
   if(!response.ok||res?.status!=='ready')throw Error();
   if(action==='issue'){
    if(typeof res.sourceId!=='string'||typeof res.enrollmentTicket!=='string'||!res.enrollmentTicket.startsWith('b01p.')||
      typeof res.validUntil!=='string'||!Number.isFinite(Date.parse(res.validUntil)))throw Error();
    setCode({sourceId:res.sourceId,enrollmentTicket:res.enrollmentTicket,validUntil:res.validUntil});
   }else if(action==='list'){
    if(!Array.isArray(res.devices))throw Error();
    setDevices(res.devices.filter((d:Device)=>d&&typeof d.sourceId==='string'&&typeof d.enrolledAt==='string'&&['PENDING','ENROLLED'].includes(d.state)));
   }else{if(code?.sourceId===sourceId)setCode(null);setDevices(previous=>previous?.filter(d=>d.sourceId!==sourceId)??null);setNote('ยกเลิกสิทธิ์โทรศัพท์และรหัสนี้แล้ว');}
  }catch{setNote('ยังดำเนินการไม่ได้ ตรวจสิทธิ์บริษัทและสถานะ DEV');}
  finally{clearTimeout(timeout);controller.current=null;setBusy(false);}
 }
 return <div className="space-y-2">
  {!code&&<Button type="button" disabled={busy||disabled} onClick={()=>void run('issue')}>สร้างรหัสลงทะเบียนโทรศัพท์</Button>}
  {code&&<>
   <p className="text-sm">ให้คนขับที่ได้รับมอบหมายใช้รหัสนี้บนแอป Android ครั้งเดียว รหัสมีอายุไม่เกิน 10 นาที</p>
   <code className="block select-all break-all rounded border border-border px-2 py-1">{code.enrollmentTicket}</code>
   <Button type="button" disabled={disabled||busy} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์ของโทรศัพท์นี้?'))void run('revoke',code.sourceId);}}>ยกเลิกรหัสและสิทธิ์โทรศัพท์นี้</Button>
  </>}
  <Button type="button" disabled={disabled||busy} onClick={()=>void run('list')}>ดูโทรศัพท์ที่ลงทะเบียน</Button>
  {devices?.length===0&&<p className="text-sm">ยังไม่มีโทรศัพท์ที่ใช้งานหรือรอลงทะเบียน</p>}
  {devices?.map(d=><div key={d.sourceId} className="flex flex-wrap items-center gap-2 text-sm"><span>{d.state==='ENROLLED'?'ลงทะเบียนแล้ว':'รอยืนยัน'} · เครื่อง {d.sourceId.slice(-6)}</span><Button type="button" disabled={disabled||busy} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์ของโทรศัพท์นี้?'))void run('revoke',d.sourceId);}}>ยกเลิกสิทธิ์</Button></div>)}
  {note&&<p role="status" className="text-sm">{note}</p>}
 </div>;
}
