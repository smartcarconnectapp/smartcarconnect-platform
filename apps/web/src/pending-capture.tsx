import {useContext,useEffect,useRef,useState,type ReactNode} from 'react';
import {Button} from './components/ui/button';
import {Camera,Image as ImageIcon} from 'lucide-react';
import type {GarageAccess} from './identity';
import {compact,base64} from './private-image';
import {NavigationContext,useNavigationGuard} from './navigation';
export type CaptureTargetKind='odometer'|'expense'|'service'|'compliance';
export type CaptureWork='odometer'|'energy'|'expense'|'service'|'tax'|'insurance';
type Fact={id:string;kind:CaptureTargetKind;when:string;value:string;version:string;type?:string;category?:string;payments?:{amount:string;currency:string}[];currency?:string;expiresOn?:string|null;effectiveFrom?:string|null;quantity?:string|null;unitPrice?:string|null;paymentState?:string};
type Capture={captureActivity?:CaptureWork|null;id:string;state:string;capturedAt:string;verifiedFact?:Fact|null;reviewedAt?:string|null;clearedAt?:string|null};
const dt=(s:string)=>new Date(s).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'});
const coreLabel=(f:Fact)=>f.kind==='odometer'?f.value+' กม.':f.kind==='expense'?(f.type==='FUEL'?'เติมน้ำมัน':f.type==='CHARGING'?'ชาร์จไฟ':f.category??'ค่าใช้จ่าย')+' '+f.value+' '+(f.currency??'THB')+(f.quantity?' · ปริมาณ '+f.quantity:'')+(f.unitPrice?' · ราคา/หน่วย '+f.unitPrice:''):f.kind==='service'?'ซ่อมบำรุง · '+f.value+' · '+(f.paymentState??''):(({ROAD_TAX:'ภาษีรถยนต์',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย',INSPECTION:'ตรวจสภาพรถ',OTHER:'เอกสารอื่น'} as Record<string,string>)[f.value]??f.value)+' · หมดอายุ '+(f.expiresOn??'ไม่ระบุ')+' · เริ่ม '+(f.effectiveFrom??'ไม่ระบุ');
const label=(f:Fact)=>coreLabel(f)+(f.payments?.length?' · ยอดที่บันทึก '+f.payments.map(p=>p.amount+' '+p.currency).join(' + '):'');
const workOptions=[['odometer','เลขไมล์'],['energy','เติมน้ำมัน / ชาร์จไฟ'],['expense','ค่าใช้จ่าย'],['service','ซ่อมบำรุง'],['tax','ภาษี / พ.ร.บ. / ตรวจสภาพ'],['insurance','ประกันภัย']] as const;
const workLabel=(work:CaptureWork)=>workOptions.find(([k])=>k===work)?.[1]??'';
function fits(f:Fact,w:CaptureWork){if(w==='odometer')return f.kind==='odometer';if(w==='energy')return f.kind==='expense'&&['FUEL','CHARGING'].includes(f.type??'');if(w==='expense')return f.kind==='expense'&&!['FUEL','CHARGING'].includes(f.type??'');if(w==='service')return f.kind==='service';return f.kind==='compliance'&&(w==='insurance'?f.value==='VOLUNTARY_INSURANCE':f.value!=='VOLUNTARY_INSURANCE');}
export function PendingCapturePanel({access,vehicleId,onReviewChange,renderEntry,fleetMode,fleetUseId,ownerReviewUseId,activity,showEmptyInbox=false,onBlockChange}:{access:GarageAccess;vehicleId:string;onReviewChange:(open:boolean)=>void;renderEntry:(work:CaptureWork,onSaved:(kind:CaptureTargetKind,id:string)=>void)=>ReactNode;fleetMode?:'driver'|'reviewer';fleetUseId?:string;ownerReviewUseId?:string;activity?:CaptureWork|null;showEmptyInbox?:boolean;onBlockChange?:(blocked:boolean)=>void}){
 const {canLeave}=useContext(NavigationContext);const driver=fleetMode==='driver',reviewer=fleetMode==='reviewer';
 const allowedActivity=(work:CaptureWork)=>workOptions.some(([k])=>k===work)&&(!fleetMode||!['tax','insurance'].includes(work));
 const canCapture=!reviewer&&(activity===undefined||(activity!==null&&allowedActivity(activity)));
 const [entryWork,setEntryWork]=useState<CaptureWork|null>(null),[entryMode,setEntryMode]=useState<'new'|'existing'|null>(null),[saved,setSaved]=useState<{kind:CaptureTargetKind;id:string}|null>(null);
 const reviewRef=useRef<HTMLDivElement>(null),formRef=useRef<HTMLDivElement>(null),resultRef=useRef<HTMLDivElement>(null);
 function resetEntry(){setEntryWork(null);setEntryMode(null);setSaved(null);setChosen('');setTargets([]);}
 function closeReview(){if(!canLeave()||(!driver&&saved&&!window.confirm('ข้อมูลถูกบันทึกแล้ว แต่ยังไม่ได้ยืนยันผูกภาพ หากกลับมาใหม่ให้เลือกรายการที่บันทึกไว้แล้ว ไม่ต้องบันทึกซ้ำ ต้องการออกหรือไม่?')))return;clearImage();setSelected(null);resetEntry();onReviewChange(false);}
 function scrollTo(ref:{current:HTMLDivElement|null}){requestAnimationFrame(()=>ref.current?.scrollIntoView({block:'start',behavior:'smooth'}));}

 const [items,setItems]=useState<Capture[]>([]),[selected,setSelected]=useState<Capture|null>(null),[targets,setTargets]=useState<Fact[]>([]),[chosen,setChosen]=useState(''),[preview,setPreview]=useState(''),[viewed,setViewed]=useState(false),[busy,setBusy]=useState(false),[unsent,setUnsent]=useState(false),[message,setMessage]=useState(''),[open,setOpen]=useState(false),[ready,setReady]=useState(false);
 const lock=useRef(false),seq=useRef(0),request=useRef<AbortController|null>(null),url=useRef(''),draft=useRef<{id:string;blob:Blob;activity?:CaptureWork}|null>(null),camera=useRef<HTMLInputElement>(null),gallery=useRef<HTMLInputElement>(null);
 useNavigationGuard(busy||unsent);
 useEffect(()=>{onBlockChange?.(busy||unsent);return()=>onBlockChange?.(false);},[busy,unsent,onBlockChange]);
 useEffect(()=>{const warn=(e:BeforeUnloadEvent)=>{if(draft.current||lock.current){e.preventDefault();e.returnValue='';}};window.addEventListener('beforeunload',warn);return()=>window.removeEventListener('beforeunload',warn);},[]);
 function clearImage(){if(url.current)URL.revokeObjectURL(url.current);url.current='';setPreview('');setViewed(false);}
 function show(b:Blob){clearImage();url.current=URL.createObjectURL(b);setPreview(url.current);}
 async function call(details:Record<string,unknown>,signal:AbortSignal){
  const r=await fetch('/api/evidence/capture',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{...details,...(fleetUseId?{fleetUseId}:{}),...(ownerReviewUseId?{ownerReviewUseId}:{})}}),cache:'no-store',signal});
  if(signal.aborted)throw new DOMException('aborted','AbortError');
  if(!r.ok){if(r.status===401||r.status===403){clearImage();setSelected(null);setItems([]);resetEntry();onReviewChange(false);setReady(false);draft.current=null;setUnsent(false);}throw Error(r.status===429?'จำนวนภาพชั่วคราวเต็ม กรุณาบันทึกรายการเดิมก่อน':r.status===409?'ข้อมูลเปลี่ยนแปลง กรุณาโหลดรายการใหม่':r.status===503?'ระบบถ่ายภาพไว้ก่อนยังไม่พร้อม หรือยังไม่ยืนยันผล':'ยังไม่ยืนยันผล กรุณาลองรายการเดิม');}
  return await r.json() as {status:string;items?:Capture[];capture?:Capture;targets?:Fact[];image?:string;pending?:boolean};
 }
 async function run(job:(signal:AbortSignal,n:number)=>Promise<void>){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');const n=++seq.current,c=new AbortController();request.current=c;
  try{await job(c.signal,n);}catch(e){if(n===seq.current)setMessage(e instanceof Error&&e.name!=='AbortError'?e.message:'ยังไม่ยืนยันผล');}
  finally{if(n===seq.current){lock.current=false;setBusy(false);}}
 }
 async function refresh(signal:AbortSignal,n:number){const r=await call({action:'list'},signal);if(n!==seq.current)return;setItems(r.items??[]);setReady(true);}
 useEffect(()=>{clearImage();setSelected(null);resetEntry();onReviewChange(false);setReady(false);setItems([]);setOpen(false);draft.current=null;setUnsent(false);void run(refresh);return()=>{++seq.current;request.current?.abort();lock.current=false;if(url.current)URL.revokeObjectURL(url.current);draft.current=null;};},[access.token,vehicleId,fleetUseId,ownerReviewUseId]);
 async function upload(signal:AbortSignal,n:number){
  const d=draft.current;if(!d)return;const image=await base64(d.blob);if(n!==seq.current)return;
  const r=await call({action:'upload',attachmentId:d.id,image,...(d.activity?{captureActivity:d.activity}:{})},signal);if(n!==seq.current)return;
  if(r.capture?.id!==d.id||(r.capture.captureActivity??null)!==(d.activity??null))throw Error('ยังไม่ยืนยันภาพและกิจกรรมที่ส่ง');
  if(r.capture.state!=='READY'){setMessage('ยังไม่ยืนยันการเก็บภาพ กรุณาส่งรายการเดิมซ้ำ');return;}
  draft.current=null;setUnsent(false);clearImage();setSelected(null);resetEntry();onReviewChange(false);setOpen(true);setMessage('เก็บภาพไว้แล้ว กลับมาบันทึกภายหลังได้');await refresh(signal,n);
 }
 function capture(e:React.ChangeEvent<HTMLInputElement>){
  const file=e.currentTarget.files?.[0];e.currentTarget.value='';if(!file||draft.current||lock.current||!canCapture)return;
  const selectedActivity=activity??undefined;
  void run(async(signal,n)=>{const b=await compact(file);if(n!==seq.current)return;draft.current={id:crypto.randomUUID(),blob:b,activity:selectedActivity};setUnsent(true);show(b);setSelected(null);setOpen(true);await upload(signal,n);});
 }
 function view(item:Capture){if(!canLeave())return;void run(async(signal,n)=>{clearImage();setSelected(null);resetEntry();const r=await call({action:'view',attachmentId:item.id},signal);if(n!==seq.current)return;if(r.capture?.id!==item.id)throw Error('ภาพไม่ตรงรายการ');setSelected(r.capture);if(r.capture.captureActivity&&allowedActivity(r.capture.captureActivity))setEntryWork(r.capture.captureActivity);onReviewChange(true);scrollTo(reviewRef);if(!r.image){setMessage('ยังไม่พบภาพที่ส่งสำเร็จ กรุณาลองเปิดอีกครั้งหรือยกเลิกรายการนี้');return;}if(r.image.length>699052)throw Error('ภาพใหญ่เกินขอบเขต');const bytes=Uint8Array.from(atob(r.image),c=>c.charCodeAt(0));if(bytes.length>524288)throw Error('ภาพใหญ่เกินขอบเขต');show(new Blob([bytes],{type:'image/jpeg'}));await refresh(signal,n);});}
 function finish(action:'confirm'|'remove'|'retryCleanup',item:Capture,fact?:Fact){void run(async(signal,n)=>{const r=await call({action,attachmentId:item.id,...(fact?{fact}:{})},signal);if(n!==seq.current)return;if(r.capture?.id!==item.id)throw Error('ยังไม่ยืนยันผล');clearImage();setSelected(null);resetEntry();onReviewChange(false);setMessage(r.capture.state==='CONFIRMED_CLEARED'?'ยืนยันข้อมูลและลบภาพชั่วคราวแล้ว':r.capture.state==='REMOVED'?'ลบภาพที่ไม่ใช้แล้ว':'ยังรอตรวจสอบการลบภาพ กดลองลบอีกครั้งได้');await refresh(signal,n);});}
 async function loadTargets(signal:AbortSignal,n:number,match?:{kind:CaptureTargetKind;id:string}){const r=await call({action:'targets',...(reviewer&&selected?{attachmentId:selected.id}:{})},signal);if(n!==seq.current)return;const ts=r.targets??[];setTargets(ts);if(match){const f=ts.find(x=>x.kind===match.kind&&x.id===match.id&&entryWork&&fits(x,entryWork));if(!f)throw Error('บันทึกข้อมูลแล้ว แต่ยังไม่พบรายการตรงกัน กรุณากดตรวจสอบรายการเดิม ห้ามบันทึกซ้ำ');setChosen(f.kind+':'+f.id);scrollTo(resultRef);}}
 function entrySaved(kind:CaptureTargetKind,id:string){if(!selected||!entryWork)return;const match={kind,id};setSaved(match);setChosen(kind+':'+id);if(driver){setMessage('บันทึกข้อมูลแล้ว เก็บภาพไว้ให้เจ้าของหรือฝ่ายบัญชีตรวจสอบ');return;}setMessage('บันทึกข้อมูลแล้ว ตรวจสอบรายการที่ผูกกับภาพก่อนลบ');void run(async(signal,n)=>{await loadTargets(signal,n,match);});}
 function chooseWork(w:CaptureWork){if(w===entryWork||!canLeave()||saved||selected?.captureActivity)return;setEntryWork(w);setEntryMode(null);setChosen('');scrollTo(formRef);}
 function chooseEntryMode(mode:'new'|'existing'){if(mode===entryMode||saved||!canLeave())return;setEntryMode(mode);setChosen('');if(mode==='existing')void run((signal,n)=>loadTargets(signal,n));}
 const available=entryWork?targets.filter(f=>fits(f,entryWork)): [];
 const fact=saved?available.find(f=>f.kind===saved.kind&&f.id===saved.id):available.find(f=>f.kind+':'+f.id===chosen);
 const pending=items.filter(x=>!['REMOVED','CONFIRMED_CLEARED'].includes(x.state));
 if(activity===null&&!showEmptyInbox&&!reviewer&&ready&&!pending.length&&!open&&!busy&&!unsent&&!message&&!selected)return null;
 return <section aria-label="ถ่ายภาพไว้ก่อน" className="rounded-2xl border border-border bg-surface p-3 space-y-2">
 {canCapture&&<div className="grid grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] items-center gap-2">
  <Button type="button" aria-label={activity?`ถ่ายภาพ · ${workLabel(activity)}`:'ถ่ายภาพไว้ก่อน'} title={activity?`ถ่ายภาพ · ${workLabel(activity)}`:'ถ่ายภาพไว้ก่อน'} className="min-w-0 min-h-11 px-2 text-xs" disabled={!ready||busy||unsent||!!selected} onClick={()=>{if(canLeave())camera.current?.click();}}><Camera size={16}/> ถ่ายภาพ</Button>
  <Button type="button" aria-label="เลือกภาพ" className="min-w-0 min-h-11 px-2 text-xs bg-surface text-action-ink ring-1 ring-border" disabled={!ready||busy||unsent||!!selected} onClick={()=>{if(canLeave())gallery.current?.click();}}><ImageIcon size={16}/> เลือกภาพ</Button>
  <Button type="button" aria-label={`รายการรอบันทึก (${pending.length})`} className="min-h-11 shrink-0 px-2 text-xs bg-surface text-action-ink ring-1 ring-border" disabled={busy||!!selected} onClick={()=>{setOpen(!open);if(!open)void run(refresh);}}>รอบันทึก {pending.length}</Button>
  </div>}
 <input ref={camera} type="file" accept="image/jpeg,image/png" capture="environment" className="hidden" aria-label="ถ่ายภาพไว้ก่อนจากกล้อง" onChange={capture}/><input ref={gallery} type="file" accept="image/jpeg,image/png" className="hidden" aria-label="เลือกภาพไว้ก่อน" onChange={capture}/>
 {(canCapture||reviewer)&&<p className="text-xs text-muted-foreground">{reviewer?'ตรวจสอบภาพของพนักงานกับรายการจริงก่อนยืนยันและลบภาพ':driver?'ภาพจะอยู่ในรายการรอบันทึกให้เจ้าของหรือฝ่ายบัญชีตรวจสอบ':'ภาพจะอยู่ในรายการรอบันทึก และไม่สร้างยอดเงินอัตโนมัติ'}</p>}
 {!canCapture&&<Button type="button" aria-label={`รายการรอบันทึก (${pending.length})`} className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||!!selected} onClick={()=>{setOpen(!open);if(!open)void run(refresh);}}>รายการรอบันทึก ({pending.length})</Button>}
 {message&&<p role="status" className="text-sm">{message}</p>}
 {unsent&&<div className="space-y-2"><p>ภาพยังไม่ยืนยันการส่ง อย่าปิดหน้านี้</p><Button type="button" disabled={busy} onClick={()=>void run(upload)}>ส่งภาพเดิมอีกครั้ง</Button><Button type="button" disabled={busy} onClick={()=>{if(!window.confirm('ออกจากการส่งภาพนี้? ภาพที่ส่งถึงระบบแล้วอาจยังอยู่ในรายการรอบันทึก'))return;draft.current=null;setUnsent(false);clearImage();void run(refresh);}}>เลิกส่งภาพ</Button></div>}
 {open&&<>
 {!selected&&<><Button type="button" disabled={busy||unsent} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void run(refresh)}>โหลดรายการใหม่</Button>
 {pending.map((x,i)=><article key={x.id} className="rounded-xl border border-border p-3 space-y-2"><p className="font-semibold">ภาพรอบันทึก {i+1} · {x.id.slice(-6).toUpperCase()}</p><p className="text-sm">ถ่ายเมื่อ {dt(x.capturedAt)}</p><p className="text-xs">{x.state==='READY'?(x.captureActivity?workLabel(x.captureActivity):'ยังไม่เลือกประเภทข้อมูล'):x.state==='RESERVED'?'ยังไม่ยืนยันการส่ง':'รอตรวจสอบการลบภาพ'}</p>{['READY','RESERVED'].includes(x.state)?<Button type="button" className="w-full" disabled={busy||unsent} onClick={()=>view(x)}>เลือกภาพนี้เพื่อบันทึก</Button>:!driver?<Button type="button" disabled={busy||unsent} onClick={()=>finish('retryCleanup',x)}>ตรวจสอบการลบอีกครั้ง</Button>:<p className="text-xs">รอฝ่ายบัญชีตรวจสอบการลบ</p>}</article>)}
 {unsent&&preview&&<img alt="ภาพที่ยังส่งไม่สำเร็จ" src={preview} className="max-h-72 w-full object-contain"/>}
 {!pending.length&&<p className="text-sm text-muted-foreground">ไม่มีภาพรอบันทึก</p>}
 {items.some(x=>x.state==='CONFIRMED_CLEARED')&&<details><summary>ประวัติยืนยันและลบภาพ</summary>{items.filter(x=>x.state==='CONFIRMED_CLEARED').map(x=><p key={x.id} className="text-sm">{x.verifiedFact?label(x.verifiedFact):'ยืนยันแล้ว'} · {x.reviewedAt?dt(x.reviewedAt):''} · ลบภาพแล้ว</p>)}</details>}</>}
 {selected&&<div ref={reviewRef} className="rounded-xl border-2 border-action-ink p-3 space-y-3 scroll-mt-4" aria-label="ภาพที่กำลังบันทึก">
 <div className="rounded-xl bg-accent p-3"><p className="font-bold">ภาพที่เลือก · {selected.id.slice(-6).toUpperCase()}</p><p className="text-sm">ถ่ายเมื่อ {dt(selected.capturedAt)}</p><p className="font-medium">{entryWork?'กำลังบันทึก: '+workLabel(entryWork):'เลือกประเภทข้อมูลในขั้นถัดไป'}</p></div>
 {preview&&<img alt="ภาพหลักฐานที่กำลังบันทึก" src={preview} className="max-h-72 w-full object-contain" onLoad={()=>{if(selected.state==='READY')setViewed(true);}}/>}
 {selected.state==='READY'&&preview&&<>
 {!saved&&!selected.captureActivity&&<><h3 className="font-semibold">ภาพนี้จะบันทึกข้อมูลอะไร?</h3><div className="grid grid-cols-2 gap-2">{workOptions.filter(([k])=>!fleetMode||!['tax','insurance'].includes(k)).map(([k,v])=><Button key={k} type="button" aria-pressed={entryWork===k} disabled={busy} className={entryWork===k?'ring-2 ring-action-ink':'bg-surface text-action-ink ring-1 ring-border'} onClick={()=>chooseWork(k)}>{entryWork===k?'✓ ':''}{v}</Button>)}</div></>}
 {selected.captureActivity&&!entryWork&&<p role="status">กิจกรรมนี้ไม่อยู่ในขอบเขตที่อนุญาตให้บันทึก</p>}
 {entryWork&&!saved&&<div ref={formRef} className="space-y-2 scroll-mt-4"><p className="font-semibold">บันทึก {workLabel(entryWork)} จากภาพนี้</p><p className="text-sm">{driver?'หากกรอกข้อมูลไว้แล้ว ให้กลับรายการภาพเพื่อรอการตรวจสอบ ไม่ต้องบันทึกซ้ำ':reviewer?'เลือกรายการที่พนักงานบันทึกไว้แล้วและตรงกับภาพเท่านั้น':'เลือกวิธีบันทึก หากเคยบันทึกข้อมูลแล้ว ให้ใช้รายการเดิม'}</p><div className="grid gap-2">{!driver&&<Button type="button" aria-pressed={entryMode==='existing'} className={entryMode==='existing'?'ring-2 ring-action-ink':'bg-surface text-action-ink ring-1 ring-border'} disabled={busy} onClick={()=>chooseEntryMode('existing')}>{entryMode==='existing'?'✓ ':''}ใช้รายการที่บันทึกไว้แล้ว</Button>}{!reviewer&&<Button type="button" aria-pressed={entryMode==='new'} className={entryMode==='new'?'ring-2 ring-action-ink':'bg-surface text-action-ink ring-1 ring-border'} disabled={busy} onClick={()=>chooseEntryMode('new')}>{entryMode==='new'?'✓ ':''}กรอกข้อมูลใหม่</Button>}</div>
 {entryMode==='new'&&<div key={selected.id+':'+entryWork}>{renderEntry(entryWork,entrySaved)}</div>}
 {entryMode==='existing'&&<><label className="block text-sm">เลือกรายการ {workLabel(entryWork)}<select className="w-full rounded-xl border border-border bg-surface p-2" disabled={busy} value={chosen} onChange={e=>setChosen(e.target.value)}><option value="">เลือกรายการที่ตรงกับภาพ</option>{available.map(f=><option key={f.kind+':'+f.id} value={f.kind+':'+f.id}>{label(f)} · {dt(f.when)}</option>)}</select></label>{!available.length&&<p className="text-sm">ยังไม่พบรายการประเภทนี้</p>}</>}</div>}
 {saved&&driver&&<p className="rounded-xl bg-accent p-3">บันทึกข้อมูลแล้ว ภาพยังอยู่ในรายการให้เจ้าของหรือฝ่ายบัญชีตรวจสอบ</p>}
 {saved&&!driver&&<div ref={resultRef} className="rounded-xl bg-accent p-3 space-y-2 scroll-mt-4"><p className="font-semibold">บันทึกข้อมูลแล้ว · {workLabel(entryWork!)}</p>{!fact&&<><p className="text-sm">ยังไม่ยืนยันการผูกภาพ กรุณาตรวจสอบรายการเดิม ไม่ต้องกรอกซ้ำ</p><Button type="button" disabled={busy} onClick={()=>void run((signal,n)=>loadTargets(signal,n,saved))}>ตรวจสอบรายการที่บันทึกแล้ว</Button></>}</div>}
 {fact&&!driver&&<div className="rounded-xl border border-border p-3 space-y-2"><p className="font-semibold">รายการที่จะผูกกับภาพนี้</p><p>{label(fact)} · {dt(fact.when)}</p><Button type="button" className="w-full" disabled={busy||!viewed} onClick={()=>{if(window.confirm('ยืนยันว่าข้อมูลตรงกับภาพนี้และลบภาพชั่วคราวหรือไม่?'))finish('confirm',selected,fact);}}>ยืนยันข้อมูลและลบภาพ</Button></div>}
 </>}
 <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={closeReview}>กลับรายการรอบันทึก (เก็บภาพไว้)</Button>
 {!saved&&!driver&&<button type="button" className="text-sm underline text-muted-foreground" disabled={busy} onClick={()=>{if(canLeave()&&window.confirm('ลบภาพนี้โดยไม่ผูกกับข้อมูลหรือไม่?'))finish('remove',selected);}}>ทิ้งภาพนี้โดยไม่ผูกข้อมูล</button>}
 </div>}
 </>}

 </section>;
}
