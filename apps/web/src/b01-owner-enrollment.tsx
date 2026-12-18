import {useState} from 'react';
import {Button} from './components/ui/button';
import {B09OwnerWorkWindow} from './b09-owner-work-window';

type Device={sourceId:string;enrolledAt:string;state:'PENDING'|'ENROLLED'};
export function B01OwnerEnrollment({assignmentId,token,disabled}:{assignmentId:string;token:string;disabled:boolean}){
 const [devices,setDevices]=useState<Device[]|null>(null),[busy,setBusy]=useState(false),[note,setNote]=useState('');
 async function run(action:'revoke'|'list',sourceId?:string){
  if(busy||disabled||action==='revoke'&&!sourceId)return;
  setBusy(true);setNote('');
  try{
   const r=await fetch('/api/b01/android/'+action,{method:'POST',cache:'no-store',redirect:'error',
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},signal:AbortSignal.timeout(10000),
    body:JSON.stringify({assignmentId,...(action==='revoke'?{sourceId}:{})})});
   const x=await r.json();if(!r.ok||x?.status!=='ready')throw Error();
   if(action==='list'){
    if(!Array.isArray(x.devices))throw Error();
    setDevices(x.devices.filter((d:Device)=>d&&typeof d.sourceId==='string'&&typeof d.enrolledAt==='string'&&['PENDING','ENROLLED'].includes(d.state)));
   }else{setDevices(v=>v?.filter(d=>d.sourceId!==sourceId)??null);setNote('ยกเลิกสิทธิ์โทรศัพท์แล้ว');}
  }catch{setNote('ตรวจโทรศัพท์ไม่ได้ กรุณาลองใหม่');}
  finally{setBusy(false);}
 }
 return <div className="space-y-2">
  <p className="text-sm">คนขับเปิดใช้ GPS จากแอปด้วยบัญชีของตัวเองหลังได้รับมอบหมายรถ ไม่ต้องส่งโค้ดให้คนขับ</p>
  {import.meta.env.VITE_SCC_B09_ACCOUNT_ENROLL_ENABLED==='true'&&<B09OwnerWorkWindow assignmentId={assignmentId} token={token} disabled={disabled||busy}/>}
  <Button type="button" disabled={disabled||busy} onClick={()=>void run('list')}>ดูโทรศัพท์ที่ได้รับอนุญาต</Button>
  {devices?.length===0&&<p className="text-sm">คนขับยังไม่ได้ลงทะเบียนโทรศัพท์</p>}
  {devices?.map(d=><div key={d.sourceId} className="flex flex-wrap gap-2 text-sm"><span>{d.state==='ENROLLED'?'อนุญาตแล้ว':'รอยืนยัน'} · {d.sourceId.slice(-6)}</span>
   <Button type="button" disabled={disabled||busy} onClick={()=>{if(window.confirm('ยกเลิกสิทธิ์โทรศัพท์นี้ใช่ไหม?'))void run('revoke',d.sourceId);}}>ยกเลิกสิทธิ์</Button></div>)}
  {note&&<p role="status">{note}</p>}
 </div>;
}
