import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {Camera,Image as ImageIcon} from 'lucide-react';
import type {GarageAccess} from './identity';
import {compact,base64} from './private-image';
import {useNavigationGuard} from './navigation';
type Kind='odometer'|'expense'|'service'|'compliance';
type Work='odometer'|'energy'|'expense'|'service'|'tax'|'insurance';
type Fact={id:string;kind:Kind;when:string;value:string;version:string;type?:string;category?:string;payments?:{amount:string;currency:string}[];currency?:string;expiresOn?:string|null;effectiveFrom?:string|null;quantity?:string|null;unitPrice?:string|null;paymentState?:string};
type Capture={id:string;state:string;capturedAt:string;verifiedFact?:Fact|null;reviewedAt?:string|null;clearedAt?:string|null};
const dt=(s:string)=>new Date(s).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'});
const coreLabel=(f:Fact)=>f.kind==='odometer'?f.value+' กม.':f.kind==='expense'?(f.type==='FUEL'?'เติมน้ำมัน':f.type==='CHARGING'?'ชาร์จไฟ':f.category??'ค่าใช้จ่าย')+' '+f.value+' '+(f.currency??'THB')+(f.quantity?' · ปริมาณ '+f.quantity:'')+(f.unitPrice?' · ราคา/หน่วย '+f.unitPrice:''):f.kind==='service'?'ซ่อมบำรุง · '+f.value+' · '+(f.paymentState??''):(({ROAD_TAX:'ภาษีรถยนต์',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย',INSPECTION:'ตรวจสภาพรถ',OTHER:'เอกสารอื่น'} as Record<string,string>)[f.value]??f.value)+' · หมดอายุ '+(f.expiresOn??'ไม่ระบุ')+' · เริ่ม '+(f.effectiveFrom??'ไม่ระบุ');
const label=(f:Fact)=>coreLabel(f)+(f.payments?.length?' · ยอดที่บันทึก '+f.payments.map(p=>p.amount+' '+p.currency).join(' + '):'');
export function PendingCapturePanel({access,vehicleId,onWork}:{access:GarageAccess;vehicleId:string;onWork:(work:Work)=>void}){
 const [items,setItems]=useState<Capture[]>([]),[selected,setSelected]=useState<Capture|null>(null),[targets,setTargets]=useState<Fact[]>([]),[chosen,setChosen]=useState(''),[preview,setPreview]=useState(''),[viewed,setViewed]=useState(false),[busy,setBusy]=useState(false),[unsent,setUnsent]=useState(false),[message,setMessage]=useState(''),[open,setOpen]=useState(false),[ready,setReady]=useState(false);
 const lock=useRef(false),seq=useRef(0),request=useRef<AbortController|null>(null),url=useRef(''),draft=useRef<{id:string;blob:Blob}|null>(null),camera=useRef<HTMLInputElement>(null),gallery=useRef<HTMLInputElement>(null);
 useNavigationGuard(busy||unsent);
 useEffect(()=>{const warn=(e:BeforeUnloadEvent)=>{if(draft.current||lock.current){e.preventDefault();e.returnValue='';}};window.addEventListener('beforeunload',warn);return()=>window.removeEventListener('beforeunload',warn);},[]);
 function clearImage(){if(url.current)URL.revokeObjectURL(url.current);url.current='';setPreview('');setViewed(false);}
 function show(b:Blob){clearImage();url.current=URL.createObjectURL(b);setPreview(url.current);}
 async function call(details:Record<string,unknown>,signal:AbortSignal){
  const r=await fetch('/api/evidence/capture',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details}),cache:'no-store',signal});
  if(signal.aborted)throw new DOMException('aborted','AbortError');
  if(!r.ok){if(r.status===401||r.status===403){clearImage();setSelected(null);setItems([]);setTargets([]);setChosen('');setReady(false);draft.current=null;setUnsent(false);}throw Error(r.status===429?'จำนวนภาพชั่วคราวเต็ม กรุณาบันทึกรายการเดิมก่อน':r.status===409?'ข้อมูลเปลี่ยนแปลง กรุณาโหลดรายการใหม่':r.status===503?'ระบบถ่ายภาพไว้ก่อนยังไม่พร้อม หรือยังไม่ยืนยันผล':'ยังไม่ยืนยันผล กรุณาลองรายการเดิม');}
  return await r.json() as {status:string;items?:Capture[];capture?:Capture;targets?:Fact[];image?:string;pending?:boolean};
 }
 async function run(job:(signal:AbortSignal,n:number)=>Promise<void>){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');const n=++seq.current,c=new AbortController();request.current=c;
  try{await job(c.signal,n);}catch(e){if(n===seq.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่ยืนยันผล');}
  finally{if(n===seq.current){lock.current=false;setBusy(false);}}
 }
 async function refresh(signal:AbortSignal,n:number){const r=await call({action:'list'},signal);if(n!==seq.current)return;setItems(r.items??[]);setReady(true);}
 useEffect(()=>{clearImage();setSelected(null);setTargets([]);setChosen('');setReady(false);setItems([]);setOpen(false);draft.current=null;setUnsent(false);void run(refresh);return()=>{++seq.current;request.current?.abort();lock.current=false;if(url.current)URL.revokeObjectURL(url.current);draft.current=null;};},[access.token,vehicleId]);
 async function upload(signal:AbortSignal,n:number){
  const d=draft.current;if(!d)return;const image=await base64(d.blob);if(n!==seq.current)return;
  const r=await call({action:'upload',attachmentId:d.id,image},signal);if(n!==seq.current)return;
  if(r.capture?.id!==d.id)throw Error('ยังไม่ยืนยันภาพที่ส่ง');
  if(r.capture.state!=='READY'){setMessage('ยังไม่ยืนยันการเก็บภาพ กรุณาส่งรายการเดิมซ้ำ');return;}
  draft.current=null;setUnsent(false);clearImage();setSelected(null);setTargets([]);setChosen('');setOpen(true);setMessage('เก็บภาพไว้แล้ว กลับมาบันทึกภายหลังได้');await refresh(signal,n);
 }
 function capture(e:React.ChangeEvent<HTMLInputElement>){
  const file=e.currentTarget.files?.[0];e.currentTarget.value='';if(!file||draft.current||lock.current)return;
  void run(async(signal,n)=>{const b=await compact(file);if(n!==seq.current)return;draft.current={id:crypto.randomUUID(),blob:b};setUnsent(true);show(b);setSelected(null);setOpen(true);await upload(signal,n);});
 }
 function view(item:Capture){void run(async(signal,n)=>{clearImage();setSelected(null);setTargets([]);setChosen('');const r=await call({action:'view',attachmentId:item.id},signal);if(n!==seq.current)return;if(r.capture?.id!==item.id)throw Error('ภาพไม่ตรงรายการ');setSelected(r.capture);if(!r.image){setMessage('ยังไม่พบภาพที่ส่งสำเร็จ กรุณาลองเปิดอีกครั้งหรือยกเลิกรายการนี้');return;}if(r.image.length>699052)throw Error('ภาพใหญ่เกินขอบเขต');const bytes=Uint8Array.from(atob(r.image),c=>c.charCodeAt(0));if(bytes.length>524288)throw Error('ภาพใหญ่เกินขอบเขต');show(new Blob([bytes],{type:'image/jpeg'}));const t=await call({action:'targets'},signal);if(n===seq.current)setTargets(t.targets??[]);await refresh(signal,n);});}
 function finish(action:'confirm'|'remove'|'retryCleanup',item:Capture,fact?:Fact){void run(async(signal,n)=>{const r=await call({action,attachmentId:item.id,...(fact?{fact}:{})},signal);if(n!==seq.current)return;if(r.capture?.id!==item.id)throw Error('ยังไม่ยืนยันผล');clearImage();setSelected(r.capture);setTargets([]);setChosen('');setMessage(r.capture.state==='CONFIRMED_CLEARED'?'ยืนยันข้อมูลและลบภาพชั่วคราวแล้ว':r.capture.state==='REMOVED'?'ลบภาพที่ไม่ใช้แล้ว':'ยังรอตรวจสอบการลบภาพ กดลองลบอีกครั้งได้');await refresh(signal,n);});}
 const fact=targets.find(f=>f.kind+':'+f.id===chosen);
 const pending=items.filter(x=>!['REMOVED','CONFIRMED_CLEARED'].includes(x.state));
 return <section aria-label="ถ่ายภาพไว้ก่อน" className="rounded-2xl border border-border bg-surface p-3 space-y-2">
 <div className="flex flex-wrap gap-2"><Button type="button" disabled={!ready||busy||unsent} onClick={()=>camera.current?.click()}><Camera size={16}/> ถ่ายภาพไว้ก่อน</Button><Button type="button" disabled={!ready||busy||unsent} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>gallery.current?.click()}><ImageIcon size={16}/> เลือกภาพ</Button></div>
 <input ref={camera} type="file" accept="image/jpeg,image/png" capture="environment" className="hidden" aria-label="ถ่ายภาพไว้ก่อนจากกล้อง" onChange={capture}/><input ref={gallery} type="file" accept="image/jpeg,image/png" className="hidden" aria-label="เลือกภาพไว้ก่อน" onChange={capture}/>
 <p className="text-xs text-muted-foreground">ถ่ายเมื่อจอดรถอย่างปลอดภัย ยังไม่ต้องกรอกข้อมูล ภาพที่ส่งสำเร็จจะอยู่ในรายการรอบันทึก ไม่สร้างยอดเงินอัตโนมัติ</p>
 <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>{setOpen(!open);if(!open)void run(refresh);}}>รายการรอบันทึก ({pending.length})</Button>
 {message&&<p role="status" className="text-sm">{message}</p>}
 {unsent&&<div className="space-y-2"><p>ภาพยังไม่ยืนยันการส่ง อย่าปิดหน้านี้</p><Button type="button" disabled={busy} onClick={()=>void run(upload)}>ส่งภาพเดิมอีกครั้ง</Button><Button type="button" disabled={busy} onClick={()=>{if(!window.confirm('ออกจากการส่งภาพนี้? ภาพที่ส่งถึงระบบแล้วอาจยังอยู่ในรายการรอบันทึก'))return;draft.current=null;setUnsent(false);clearImage();void run(refresh);}}>เลิกส่งภาพ</Button></div>}
 {open&&<><Button type="button" disabled={busy||unsent} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void run(refresh)}>โหลดรายการใหม่</Button>
 {pending.map(x=><article key={x.id} className="rounded-xl border border-border p-2 space-y-1"><p className="text-sm">ถ่ายเมื่อ {dt(x.capturedAt)}</p><p className="text-xs">{x.state==='READY'?'รอบันทึก':x.state==='RESERVED'?'ยังไม่ยืนยันการส่ง':'รอตรวจสอบการลบภาพ'}</p>{['READY','RESERVED'].includes(x.state)?<><Button type="button" disabled={busy||unsent} onClick={()=>view(x)}>เปิดภาพ / บันทึกภายหลัง</Button><Button type="button" disabled={busy||unsent} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(window.confirm('ลบภาพนี้โดยไม่บันทึกข้อมูลหรือไม่?'))finish('remove',x);}}>ลบภาพที่ไม่ใช้</Button></>:<Button type="button" disabled={busy||unsent} onClick={()=>finish('retryCleanup',x)}>ตรวจสอบการลบอีกครั้ง</Button>}</article>)}
 {preview&&<img alt="ภาพชั่วคราวที่เลือก" src={preview} className="max-h-72 w-full object-contain" onLoad={()=>{if(selected?.state==='READY')setViewed(true);}}/>}
 {selected?.state==='READY'&&preview&&<div className="space-y-2"><p className="text-sm font-medium">เลือกแบบฟอร์มและบันทึกข้อมูลตามจริง หรือเลือกข้อมูลที่บันทึกไว้แล้ว</p><div className="flex flex-wrap gap-2">{([['odometer','เลขไมล์'],['energy','เติมน้ำมัน / ชาร์จไฟ'],['expense','ค่าใช้จ่าย'],['service','ซ่อมบำรุง'],['tax','ภาษี / พ.ร.บ. / ตรวจสภาพ'],['insurance','ประกันภัย']] as const).map(([k,v])=><Button key={k} type="button" disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>onWork(k)}>{v}</Button>)}</div>
 <Button type="button" disabled={busy} onClick={()=>void run(async(signal,n)=>{const r=await call({action:'targets'},signal);if(n===seq.current){setTargets(r.targets??[]);setChosen('');}})}>โหลดข้อมูลที่บันทึกแล้ว</Button>
 <label className="block text-sm">เลือกข้อมูลที่ตรงกับภาพ<select className="w-full rounded-xl border border-border bg-surface p-2" disabled={busy} value={chosen} onChange={e=>setChosen(e.target.value)}><option value="">เลือกรายการที่ตรวจสอบแล้ว</option>{targets.map(f=><option key={f.kind+':'+f.id} value={f.kind+':'+f.id}>{label(f)} · {dt(f.when)}</option>)}</select></label>
 {fact&&<p className="text-sm">{label(fact)} · {dt(fact.when)}</p>}
 <Button type="button" disabled={busy||!viewed||!fact} onClick={()=>{if(fact&&window.confirm('ยืนยันว่าภาพตรงกับรายการที่เลือก และให้ลบภาพชั่วคราวจริงหรือไม่?'))finish('confirm',selected,fact);}}>ยืนยันรายการและลบภาพ</Button></div>}
 {selected?.state==='CONFIRMED_CLEARED'&&<p role="status">บันทึกการยืนยันแล้ว · ลบภาพจาก Storage แล้ว</p>}
 {items.some(x=>x.state==='CONFIRMED_CLEARED')&&<details><summary>ประวัติยืนยันและลบภาพ</summary>{items.filter(x=>x.state==='CONFIRMED_CLEARED').map(x=><p key={x.id} className="text-sm">{x.verifiedFact?label(x.verifiedFact):'ยืนยันแล้ว'} · {x.reviewedAt?dt(x.reviewedAt):''} · ลบภาพแล้ว</p>)}</details>}
 {!pending.length&&<p className="text-sm text-muted-foreground">ไม่มีภาพรอบันทึก</p>}
 </>}
 </section>;
}
