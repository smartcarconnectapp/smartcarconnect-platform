import {useEffect,useState} from 'react';
import {IdentityPanel,type GarageAccess} from './identity';
import {Button} from './components/ui/button';

type Request={challenge:string;state:string;expires:number;ownerTrial?:boolean};
type Assignment={assignmentId:string;vehicleId:string;organization:string;vehicle:string};
const storage='scc-b09-native-approval';
const callbackOrigin='https://scc-b09-online-field-staging.onrender.com';
const challengePattern=/^[a-f0-9]{64}$/;
const statePattern=/^[A-Za-z0-9_-]{43}$/;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const valid=(x:unknown):x is Request=>{
 if(!x||typeof x!=='object')return false;const r=x as Request;
 return typeof r.challenge==='string'&&challengePattern.test(r.challenge)&&typeof r.state==='string'&&statePattern.test(r.state)
  &&typeof r.expires==='number'&&r.expires>Date.now()&&r.expires<=Date.now()+600000;
};
type OwnerChoice={trialId:string;vehicleId:string;vehicle:string;scope:string;scopeKind:'PERSONAL'|'COMPANY'};
const ownerChoice=(x:unknown):x is OwnerChoice=>{
 if(!x||typeof x!=='object')return false;const c=x as OwnerChoice;
 return typeof c.trialId==='string'&&uuid.test(c.trialId)&&typeof c.vehicleId==='string'&&uuid.test(c.vehicleId)
  &&typeof c.vehicle==='string'&&typeof c.scope==='string'&&['PERSONAL','COMPANY'].includes(c.scopeKind);
};
function forget(){try{sessionStorage.removeItem(storage);}catch{}}
export function loadB09PhoneRequest():Request|null{
 const hash=window.location.hash;
 const ownerTrial=hash.startsWith('#b09-owner?');
 if(ownerTrial||hash.startsWith('#b09-phone?')){
  const p=new URLSearchParams(hash.slice('#b09-phone?'.length));
  history.replaceState(history.state,'',window.location.pathname+window.location.search);
  const value={challenge:p.get('challenge'),state:p.get('state'),expires:Date.now()+600000,ownerTrial};
  if([...p.keys()].length!==2||!valid(value)){forget();return null;}
  try{sessionStorage.setItem(storage,JSON.stringify(value));}catch{}
  return value;
 }
 // The same tab can return here from the existing SmartCarConnect sign-in.
 try{const raw=sessionStorage.getItem(storage);if(raw){const x=JSON.parse(raw);if(valid(x))return x;}}catch{}
 forget();return null;
}
const isAssignment=(x:unknown):x is Assignment=>{
 if(!x||typeof x!=='object')return false;const a=x as Assignment;
 return typeof a.assignmentId==='string'&&uuid.test(a.assignmentId)&&typeof a.vehicleId==='string'&&uuid.test(a.vehicleId)
  &&typeof a.vehicle==='string'&&typeof a.organization==='string';
};
export function B09PhoneApproval({request}:{request:Request}){
 const [access,setAccess]=useState<GarageAccess|null>(null);
 const [assignments,setAssignments]=useState<Assignment[]|null>(null),[selected,setSelected]=useState(''),[accepted,setAccepted]=useState(false);
 const [note,setNote]=useState(''),[busy,setBusy]=useState(false),[failed,setFailed]=useState(false);
 const [location,setLocation]=useState<{occurredAt:string;latitude:number;longitude:number}|null>(null);
 const [link,setLink]=useState<string|null>(null);
 const token=access?.token;
 const ownerTrial=request.ownerTrial===true;
 const allowedMode=ownerTrial
  ? (window.location.origin==='https://smartcarconnect-platform.vercel.app'
     ? import.meta.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED==='true'
     : window.location.origin==='https://scc-b09-integrated-web-staging.vercel.app'&&import.meta.env.VITE_SCC_B09_ISOLATED_AUTH==='true')
  : import.meta.env.VITE_SCC_B09_ACCOUNT_ENROLL_ENABLED==='true';
 useEffect(()=>{
  setAssignments(null);setSelected('');setAccepted(false);setNote('');setFailed(false);setLink(null);setLocation(null);
  if(!token||!allowedMode)return;
  const abort=new AbortController();
  const timeout=setTimeout(()=>abort.abort(),10000);
  fetch(ownerTrial?'/api/b09/owner-trial/vehicles':'/api/b09/account-phone/assignments',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
   body:'{}',cache:'no-store',redirect:'error',signal:abort.signal}).then(async r=>{
   const x=await r.json();if(!r.ok||x.status!=='ready')throw Error();
   let rows:Assignment[];
   if(ownerTrial){
    if(!Array.isArray(x.vehicles)||!x.vehicles.every(ownerChoice))throw Error();
    rows=x.vehicles.map((c:OwnerChoice)=>({assignmentId:c.trialId,vehicleId:c.vehicleId,vehicle:c.vehicle,
     organization:c.scopeKind==='PERSONAL'?'ส่วนตัว · '+c.scope:'บริษัท · '+c.scope}));
   }else{
    if(!Array.isArray(x.assignments)||!x.assignments.every(isAssignment))throw Error();rows=x.assignments;
   }
   if(!abort.signal.aborted){setAssignments(rows);setSelected(rows.length===1?rows[0].assignmentId:'');}
  }).catch(()=>{if(!abort.signal.aborted){setFailed(true);setNote('ยังตรวจสอบรถที่ได้รับมอบหมายไม่ได้ กรุณาลองใหม่');}}).finally(()=>clearTimeout(timeout));
  return ()=>{abort.abort();clearTimeout(timeout);};
 },[token,ownerTrial,allowedMode]);
 async function approve(){
  if(!token||!assignments?.some(a=>a.assignmentId===selected)||!accepted||busy||link)return;
  if(!valid(request)){forget();setNote('หมดเวลายืนยันแล้ว กรุณาเปิดจากแอปอีกครั้ง');return;}
  setBusy(true);setNote('');
  try{
   const r=await fetch(ownerTrial?'/api/b09/owner-trial/authorize':'/api/b09/account-phone/authorize',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify(ownerTrial?{trialId:selected,deviceChallenge:request.challenge,confirmPhone:true}:
     {assignmentId:selected,deviceChallenge:request.challenge,acceptWorkLocationConsent:true}),
    cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
   const x=await r.json();
   if(r.status===409){setNote('มีการยืนยันที่ยังไม่หมดเวลา รอสักครู่แล้วลองอีกครั้ง');return;}
   if(!r.ok||x?.status!=='ready'||typeof x.grant!=='string'||!/^b09g\.[0-9a-f-]{36}\.[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}$/.test(x.grant))throw Error();
   const onDev=ownerTrial&&window.location.origin==='https://smartcarconnect-platform.vercel.app';
   const callback=new URL(onDev?'/b09/owner-return':'/b09/phone-return',onDev?'https://smartcarconnect-platform.onrender.com':callbackOrigin);
   callback.hash=new URLSearchParams({grant:x.grant,state:request.state}).toString();
   forget();setLink(callback.toString());
  }catch{setNote('ยืนยันโทรศัพท์ไม่สำเร็จ กรุณาเปิดจากแอปแล้วลองใหม่');}finally{setBusy(false);}
 }
 async function refreshLatest(){
  if(!ownerTrial||!link||!token||!selected||busy)return;
  setBusy(true);setLocation(null);setNote('');
  try{
   const r=await fetch('/api/b09/owner-trial/latest',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({trialId:selected}),cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
   const x=await r.json();if(!r.ok||x.status!=='ready')throw Error();
   const p=x.latest;
   if(!p){setNote('ยังไม่มีตำแหน่งที่ได้รับจากมือถือ');return;}
   if(typeof p.occurredAt!=='string'||!Number.isFinite(Date.parse(p.occurredAt))||!Number.isFinite(p.latitude)||!Number.isFinite(p.longitude))throw Error();
   setLocation({occurredAt:p.occurredAt,latitude:p.latitude,longitude:p.longitude});
  }catch{setNote('ดูตำแหน่งไม่ได้ ตรวจสอบว่าช่วงทดสอบยังเปิดอยู่');}finally{setBusy(false);}
 }
 if(!allowedMode)return <main className="p-4">โหมดลงทะเบียนนี้ยังไม่เปิดใช้งาน</main>;
 return <main className="mx-auto max-w-lg space-y-4 p-4">
  <h1 className="text-xl font-bold">{ownerTrial?'เลือกรถสำหรับทดสอบ GPS':'เปิดใช้งาน GPS สำหรับรถที่ได้รับมอบหมาย'}</h1>
  <p>ใช้บัญชี SmartCarConnect เดิม ไม่ต้องคัดลอกรหัส</p>
  <IdentityPanel profileOpen={!access} onGarageAccess={setAccess}/>
  {access&&!assignments&&!failed&&<p role="status">กำลังตรวจสอบรถที่ได้รับมอบหมาย</p>}
  {assignments?.length===0&&<p>{ownerTrial?'บัญชีนี้ยังไม่มีรถที่เปิดช่วงทดสอบ':'ยังไม่มีรถที่ได้รับมอบหมาย ให้เจ้าของรถตรวจการมอบหมายในระบบเดิม'}</p>}
  {!link&&!!assignments?.length&&<>
   <label className="flex flex-col gap-2">{ownerTrial?'รถที่เปิดช่วงทดสอบ':'รถที่ได้รับมอบหมาย'}
    <select aria-label="เลือกรถ" disabled={busy} value={selected} onChange={e=>{setSelected(e.target.value);setAccepted(false);}}>
     <option value="">เลือกรถ</option>{assignments.map(x=><option key={x.assignmentId} value={x.assignmentId}>{x.vehicle} · {x.organization}</option>)}
    </select>
   </label>
   <label className="flex gap-2"><input type="checkbox" checked={accepted} disabled={busy} onChange={e=>setAccepted(e.target.checked)}/>
    {ownerTrial?'ยืนยันว่าเป็นโทรศัพท์ของฉัน การเชื่อมโทรศัพท์ยังไม่ส่งตำแหน่ง ต้องกดยินยอมและเริ่มงานในแอปก่อน':'ยินยอมส่งตำแหน่งให้กิจการนี้เฉพาะเมื่อกดเริ่มงาน และหยุดส่งเมื่อหยุดงาน'}</label>
   <Button disabled={busy||!selected||!accepted} onClick={()=>void approve()}>ยืนยันโทรศัพท์เครื่องนี้</Button>
  </>}
  {link&&<a href={link} className="underline" referrerPolicy="no-referrer">เปิดแอป SmartCarConnect</a>}
  {ownerTrial&&link&&<section className="space-y-2">
   <Button disabled={busy} onClick={()=>void refreshLatest()}>ตรวจตำแหน่งล่าสุด</Button>
   {location&&<div><p>ตำแหน่งล่าสุดจากมือถือ ไม่ใช่ตำแหน่งปัจจุบันของรถ</p>
    <p>{new Date(location.occurredAt).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})} น.</p>
    <p>{location.latitude.toFixed(5)}, {location.longitude.toFixed(5)}</p>
    {Date.now()-Date.parse(location.occurredAt)>600000&&<p>ข้อมูลนี้เก่ากว่า 10 นาที</p>}</div>}
  </section>}
  {note&&<p role="status">{note}</p>}
 </main>;
}
