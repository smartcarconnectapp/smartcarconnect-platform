import {useEffect,useState} from 'react';
import {IdentityPanel,type GarageAccess} from './identity';
import {Button} from './components/ui/button';

type Request={challenge:string;state:string;expires:number};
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
function forget(){try{sessionStorage.removeItem(storage);}catch{}}
export function loadB09PhoneRequest():Request|null{
 const hash=window.location.hash;
 if(hash.startsWith('#b09-phone?')){
  const p=new URLSearchParams(hash.slice('#b09-phone?'.length));
  history.replaceState(history.state,'',window.location.pathname+window.location.search);
  const value={challenge:p.get('challenge'),state:p.get('state'),expires:Date.now()+600000};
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
 const [link,setLink]=useState<string|null>(null);
 const token=access?.token;
 useEffect(()=>{
  setAssignments(null);setSelected('');setAccepted(false);setNote('');setFailed(false);setLink(null);
  if(!token)return;
  const abort=new AbortController();
  const timeout=setTimeout(()=>abort.abort(),10000);
  fetch('/api/b09/account-phone/assignments',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
   body:'{}',cache:'no-store',redirect:'error',signal:abort.signal}).then(async r=>{
   const x=await r.json();if(!r.ok||x.status!=='ready'||!Array.isArray(x.assignments)||!x.assignments.every(isAssignment))throw Error();
   if(!abort.signal.aborted){setAssignments(x.assignments);setSelected(x.assignments.length===1?x.assignments[0].assignmentId:'');}
  }).catch(()=>{if(!abort.signal.aborted){setFailed(true);setNote('ยังตรวจสอบรถที่ได้รับมอบหมายไม่ได้ กรุณาลองใหม่');}}).finally(()=>clearTimeout(timeout));
  return ()=>{abort.abort();clearTimeout(timeout);};
 },[token]);
 async function approve(){
  if(!token||!assignments?.some(a=>a.assignmentId===selected)||!accepted||busy||link)return;
  if(!valid(request)){forget();setNote('หมดเวลายืนยันแล้ว กรุณาเปิดจากแอปอีกครั้ง');return;}
  setBusy(true);setNote('');
  try{
   const r=await fetch('/api/b09/account-phone/authorize',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({assignmentId:selected,deviceChallenge:request.challenge,acceptWorkLocationConsent:true}),
    cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
   const x=await r.json();
   if(r.status===409){setNote('มีการยืนยันที่ยังไม่หมดเวลา รอสักครู่แล้วลองอีกครั้ง');return;}
   if(!r.ok||x?.status!=='ready'||typeof x.grant!=='string'||!/^b09g\.[0-9a-f-]{36}\.[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}$/.test(x.grant))throw Error();
   const callback=new URL('/b09/phone-return',callbackOrigin);
   callback.hash=new URLSearchParams({grant:x.grant,state:request.state}).toString();
   forget();setLink(callback.toString());
  }catch{setNote('ยืนยันโทรศัพท์ไม่สำเร็จ กรุณาเปิดจากแอปแล้วลองใหม่');}finally{setBusy(false);}
 }
 return <main className="mx-auto max-w-lg space-y-4 p-4">
  <h1 className="text-xl font-bold">เปิดใช้งาน GPS สำหรับรถที่ได้รับมอบหมาย</h1>
  <p>ใช้บัญชี SmartCarConnect เดิม ไม่ต้องคัดลอกรหัส</p>
  <IdentityPanel profileOpen={!access} onGarageAccess={setAccess}/>
  {access&&!assignments&&!failed&&<p role="status">กำลังตรวจสอบรถที่ได้รับมอบหมาย</p>}
  {assignments?.length===0&&<p>ยังไม่มีรถที่ได้รับมอบหมาย ให้เจ้าของรถตรวจการมอบหมายในระบบเดิม</p>}
  {!link&&!!assignments?.length&&<>
   <label className="flex flex-col gap-2">รถที่ได้รับมอบหมาย
    <select aria-label="รถที่ได้รับมอบหมาย" disabled={busy} value={selected} onChange={e=>{setSelected(e.target.value);setAccepted(false);}}>
     <option value="">เลือกรถ</option>{assignments.map(x=><option key={x.assignmentId} value={x.assignmentId}>{x.vehicle} · {x.organization}</option>)}
    </select>
   </label>
   <label className="flex gap-2"><input type="checkbox" checked={accepted} disabled={busy} onChange={e=>setAccepted(e.target.checked)}/>
    ยินยอมส่งตำแหน่งให้กิจการนี้เฉพาะเมื่อกดเริ่มงาน และหยุดส่งเมื่อหยุดงาน</label>
   <Button disabled={busy||!selected||!accepted} onClick={()=>void approve()}>ยืนยันโทรศัพท์เครื่องนี้</Button>
  </>}
  {link&&<a href={link} className="underline" referrerPolicy="no-referrer">เปิดแอป SmartCarConnect</a>}
  {note&&<p role="status">{note}</p>}
 </main>;
}
