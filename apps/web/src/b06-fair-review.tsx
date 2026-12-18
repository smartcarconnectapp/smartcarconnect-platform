import {useEffect,useRef,useState} from 'react';

type Scope={assignmentId:string}|{organizationId:string;vehicleId:string;periodId:string};
type Entry={version:number;role:string;kind:string;label:string;note?:string;at:string};
type CaseItem={id:string;openedAt:string;status:string};
type Detail={revision:number;caseState:string;items:Entry[];expiresAt?:string};
const states:Record<string,string>={open:'เปิดตรวจสอบ',awaiting_context:'รอคำชี้แจง',resolved:'ตรวจสอบแล้ว'};
const actions:Record<string,string>={explanation:'เพิ่มคำชี้แจง',request_clarification:'ขอคำชี้แจง',corrected:'บันทึกการแก้ข้อมูล',resolved:'ปิดการตรวจสอบ',reopened:'เปิดตรวจสอบอีกครั้ง'};
const reasons:Record<string,string>={normal_exception:'เหตุประกอบที่อธิบายได้',insufficient_evidence:'หลักฐานไม่พอ',record_corrected:'แก้ข้อมูลแล้ว',
 clarification_needed:'ต้องการข้อมูลเพิ่ม',new_evidence:'มีหลักฐานเพิ่ม',other:'อื่น ๆ'};
const options:Record<string,string[]>={explanation:['normal_exception','insufficient_evidence','other'],request_clarification:['clarification_needed','insufficient_evidence'],
 corrected:['record_corrected'],resolved:['normal_exception','insufficient_evidence','record_corrected','other'],reopened:['clarification_needed','new_evidence','other']};
export function B06FairReview({token,scope,owner}:{token:string;scope:Scope;owner:boolean}){
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[items,setItems]=useState<CaseItem[]|null>(null);
 const [current,setCurrent]=useState<string|null>(null),[detail,setDetail]=useState<Detail|null>(null);
 const [kind,setKind]=useState('explanation'),[label,setLabel]=useState('normal_exception'),[note,setNote]=useState(''),[message,setMessage]=useState('');
 const controller=useRef<AbortController|null>(null),expiry=useRef<ReturnType<typeof setTimeout>|null>(null);
 const scopeKey='assignmentId' in scope?scope.assignmentId:scope.organizationId+':'+scope.vehicleId+':'+scope.periodId;
 function clear(){controller.current?.abort();controller.current=null;if(expiry.current){clearTimeout(expiry.current);expiry.current=null;}}
 function clearData(){clear();setItems(null);setDetail(null);setCurrent(null);setNote('');setBusy(false);}
 useEffect(()=>{
  const hide=()=>{if(document.hidden){clearData();}};
  document.addEventListener('visibilitychange',hide);
  return ()=>{clear();document.removeEventListener('visibilitychange',hide);};
 },[token,scopeKey]);
 async function request(action:'list'|'read'|'append',caseId?:string){
  clear();const c=new AbortController();controller.current=c;setBusy(true);setMessage('');
  const timeout=setTimeout(()=>c.abort(),8000);
  const fetchIt=async(actionName:string,extra:Record<string,unknown>)=>{
   const res=await fetch('/api/b06/review',{method:'POST',cache:'no-store',redirect:'error',signal:c.signal,
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({...scope,action:actionName,...extra})});
   if(res.status===409)throw new Error('รายการเปลี่ยนแล้ว กรุณาโหลดใหม่ก่อนบันทึก');
   if(!res.ok)throw new Error('เปิดรายการนี้ไม่ได้ กรุณาตรวจสิทธิ์หรือโหลดใหม่');
   const r=await res.json();
   if(r?.status!=='ready')throw new Error('ยังเปิดข้อมูลไม่ได้');
   return r;
  };
  try{
   if(action==='append'&&detail&&caseId){
    await fetchIt('append',{caseId,expectedVersion:detail.revision,kind,label,note:note.trim()||null});
    if(controller.current===c){setNote('');setMessage('บันทึกแล้ว');}
   }
   if(action==='list'){
    const r=await fetchIt('list',{});
    if(controller.current!==c||document.hidden)return;
    setItems(Array.isArray(r.items)?r.items:[]);setDetail(null);setCurrent(null);
   }else if(caseId){
    const r=await fetchIt('read',{caseId});
    if(controller.current!==c||document.hidden)return;
    if(!Number.isInteger(r.revision)||!Array.isArray(r.items)){
     setDetail(null);setCurrent(null);setItems(null);setNote('');setMessage('รายการหมดอายุหรือไม่อยู่ในขอบเขตที่เปิดได้');return;
    }
    setDetail(r);setCurrent(caseId);
    const next=owner&&r.caseState==='resolved'?'reopened':'explanation';
    setKind(next);setLabel(options[next][0]);
    setItems(list=>list?.map(row=>row.id===caseId?{...row,status:r.caseState}:row)??null);
    const ms=typeof r.expiresAt==='string'?Math.max(0,Math.min(30000,Date.parse(r.expiresAt)-Date.now())):30000;
    expiry.current=setTimeout(()=>{clearData();setMessage('กรุณาโหลดใหม่เพื่อตรวจสิทธิ์และอายุรายการ');},Number.isFinite(ms)?ms:0);
    return;
   }
   expiry.current=setTimeout(()=>{clearData();setMessage('กรุณาโหลดใหม่เพื่อตรวจสิทธิ์และอายุรายการ');},30000);
  }catch(e){
   if(controller.current===c){setItems(null);setDetail(null);setCurrent(null);setNote('');setMessage(e instanceof Error?e.message:'เปิดข้อมูลไม่ได้');}
  }finally{clearTimeout(timeout);if(controller.current===c){controller.current=null;setBusy(false);}}
 }
 const allowed=owner?(detail?.caseState==='resolved'?['reopened']:['explanation','request_clarification','corrected','resolved']):['explanation'];
 return <section className="rounded-lg border p-3 space-y-2">
  <button type="button" className="text-sm underline" aria-expanded={open} onClick={()=>{
   if(open){clearData();setMessage('');setOpen(false);}
   else{setOpen(true);void request('list');}
  }}>{open?'ซ่อนเรื่องที่ต้องตรวจสอบ':'เรื่องที่ต้องตรวจสอบและคำชี้แจง'}</button>
  {open&&<>
   <p className="text-xs">ข้อมูลใช้ประกอบการสอบถาม ไม่ใช่ข้อสรุปว่าผู้ขับทำผิด</p>
   {message&&<p role="status" className="text-sm">{message}</p>}
   <button type="button" className="rounded border px-2 text-sm" disabled={busy} onClick={()=>void request('list')}>{busy?'กำลังโหลด':'โหลดรายการใหม่'}</button>
   {items&&<ul className="text-sm space-y-1">{items.length?items.map(x=><li key={x.id}><button type="button" disabled={busy} className="underline" onClick={()=>{setDetail(null);setNote('');void request('read',x.id);}}>
   {new Date(x.openedAt).toLocaleString('th-TH')} · {states[x.status]??'ดูรายละเอียด'}</button></li>):<li>ไม่มีรายการที่เปิดดูได้ในขณะนี้</li>}</ul>}
   {current&&detail&&<>
    <p className="text-sm">{states[detail.caseState]}</p>
    <ol className="max-h-64 overflow-auto divide-y text-xs">{detail.items.map(e=><li className="py-1 break-words" key={e.version}>
      <p>{new Date(e.at).toLocaleString('th-TH')} · {e.role==='owner'?'เจ้าของ':'ผู้ขับ'} · {actions[e.kind]} · {reasons[e.label]}</p>
      {e.note&&<p>{e.note}</p>}
    </li>)}</ol>
    {(owner||detail.caseState!=='resolved')&&<form className="space-y-2 text-sm" onSubmit={e=>{e.preventDefault();void request('append',current);}}>
     <label>การดำเนินการ <select className="rounded border" value={kind} onChange={e=>{setKind(e.target.value);setLabel(options[e.target.value][0]);}}>
     {allowed.map(x=><option key={x} value={x}>{actions[x]}</option>)}</select></label>
     <label>เหตุผล <select className="rounded border" value={label} onChange={e=>setLabel(e.target.value)}>{options[kind]?.map(x=><option key={x} value={x}>{reasons[x]}</option>)}</select></label>
     <label className="block">คำชี้แจง (ไม่ใส่ข้อมูลส่วนตัวที่ไม่เกี่ยวข้อง)<input className="block w-full rounded border" maxLength={500} value={note} onChange={e=>setNote(e.target.value)} required={kind==='corrected'} /></label>
     <button className="rounded border px-2" disabled={busy}>บันทึก</button>
    </form>}
   </>}
  </>}
 </section>;
}
