import {useEffect,useLayoutEffect,useRef,useState} from 'react';
import {ownerReceiptKey,readOwnerReceipt,reserveOwnerReceipt,clearOwnerReceipt,hasReceiptRow} from './owner-write-receipt';
import {readOwnerDraft,keepOwnerDraft,discardOwnerDraft,recoveryEpoch,clearOwnerDraft} from './owner-draft-recovery';
import {useNavigationGuard} from './navigation';
import {Button} from './components/ui/button';
import {Wallet,Download} from 'lucide-react';
import type {GarageAccess} from './identity';
import {ActivityChoices,frequentCategories} from './activity-choices';
type Total={currency:string;amount:string;count:number};
type Row={id:string;vehicleId:string;vehicleName:string;occurredAt:string;amount:string;currency:string;kind:string;category:string;categoryName:string;note:string|null;recordedByName?:string|null};
type Snapshot={canAppend?:boolean;canRead?:boolean;status:'ready';vehicleId:string;periodId?:string;period:string;scope:'vehicle'|'all';entries:Row[];totals:Total[];byCategory:(Total&{code:string;name:string})[];byVehicle:(Total&{vehicleId:string;vehicleName:string})[];categories:{code:string;name:string}[];count:number;truncated:boolean;cashPerKm:{from:string;to:string;distanceKm:number;cashPerKm:string}|null};
type Draft={id:string;category:string;amount:string;when:string;note:string;km:string};
const date=(s:string)=>new Intl.DateTimeFormat('th-TH',{timeZone:'Asia/Bangkok',dateStyle:'medium',timeStyle:'short'}).format(new Date(s));
const now=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date()).replace(' ','T');
const money=(s:string)=>{const [a,b='']=s.split('.');return a.replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+b.padEnd(2,'0');};
const control='w-full rounded-xl border border-border bg-surface px-3 py-3 text-base';
const csvText=(value:string)=>'"'+(/^[\s\uFEFF]*[=+\-@]/.test(value)||/^[\t\r\n]/.test(value)?"'"+value:value).replace(/"/g,'""')+'"';
export function ExpensePanel({access,vehicleId,vehicleName,refreshRevision,onSaved,shared=false,readOnly=false,captureEntry=false,fleet=false,fleetUseId,ownedPeriodId,companyPolicy=false}:{access:GarageAccess;ownedPeriodId?:string;companyPolicy?:boolean;vehicleId:string;vehicleName:string;refreshRevision:number;onSaved?:(id?:string)=>void;shared?:boolean;readOnly?:boolean;captureEntry?:boolean;fleet?:boolean;fleetUseId?:string}){
 const recoveryScope=ownedPeriodId&&!shared&&!readOnly&&!captureEntry&&!fleet&&!fleetUseId?{accountId:access.accountId,vehicleId,periodId:ownedPeriodId,kind:'expense' as const}:null;
 const initial=readOwnerDraft<Draft>(recoveryScope)?.view;
 const [month,setMonth]=useState(initial?.month??now().slice(0,7)),[yearMode,setYearMode]=useState(initial?.yearMode??false),[scope,setScope]=useState<'vehicle'|'all'>(initial?.scope??'vehicle'),[data,setData]=useState<Snapshot|null>(null),[draft,setDraft]=useState<Draft|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const mayWrite=!readOnly&&(!companyPolicy||data?.canAppend===true);
 const mayRead=!companyPolicy||data?.canRead===true;
 const draftDirty=useRef(false),draftStartedAt=useRef('');
 useNavigationGuard(!!draft&&(draftDirty.current||draft.when!==draftStartedAt.current||!!draft.amount||!!draft.note||!!draft.km));
 const seenRevision=useRef(refreshRevision);
 const pending=useRef<Record<string,unknown>|null>(null),seq=useRef(0),lock=useRef(false),abort=useRef<AbortController|null>(null);
 const period=yearMode?month.slice(0,4):month;
 const admission=useRef(-1),receiptKey=useRef<string|null>(null),receiptId=useRef<string|null>(null),recoveredCommitted=useRef(false),receiptStorageUnavailable=useRef(false);
 function retain(d:Draft|null){keepOwnerDraft(recoveryScope,admission.current,d,pending.current,{month,yearMode,scope});}
 function forget(){discardOwnerDraft(recoveryScope);admission.current=recoveryEpoch();}
 useLayoutEffect(()=>{if(draft)retain(draft);},[draft,busy,error,month,yearMode,scope]);
 const choiceScope=JSON.stringify([access.accountId,access.token,vehicleId,fleetUseId,period,scope]),choiceReceipt=useRef('');
 async function call(payload:Record<string,unknown>,retry=false){
  if(lock.current)return false;
  if(!navigator.onLine){setError('ออฟไลน์ กรุณาเชื่อมต่ออินเทอร์เน็ต');return false;}
  lock.current=true;const n=++seq.current;const ctrl=new AbortController();abort.current=ctrl;setBusy(true);setError('');setNotice('');
  const timer=setTimeout(()=>ctrl.abort(),15000);
  try{
   const read=payload.action==='list';
   const request=()=>fetch('/api/expenses/'+(read?'list':'record'),{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{...payload,...(fleetUseId?{fleetUseId}:{})}}),cache:'no-store',signal:ctrl.signal});
   let r:Response;let retried=false;
   try{r=await request();}catch(e){
    if(!read||ctrl.signal.aborted||!navigator.onLine)throw e;
    await new Promise(resolve=>setTimeout(resolve,600));
    if(ctrl.signal.aborted||n!==seq.current)return false;
    retried=true;r=await request();
   }
   // The list endpoint has no business write effect. Retry once, never automatically retry recording.
   if(read&&!retried&&[502,503,504].includes(r.status)&&!ctrl.signal.aborted&&navigator.onLine){
    await new Promise(resolve=>setTimeout(resolve,600));
    if(ctrl.signal.aborted||n!==seq.current)return false;
    r=await request();
   }
   if(n!==seq.current)return false;
   if(!r.ok){
    if(r.status===401||r.status===403){if(recoveryScope)clearOwnerDraft();else forget();admission.current=-1;receiptKey.current=null;receiptId.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setData(null);setDraft(null);pending.current=null;throw Error(r.status===401?'เซสชันหมดอายุ กรุณาเข้าสู่ระบบอีกครั้ง (401)':'ไม่สามารถเข้าถึงบัญชีค่าใช้จ่ายของรถนี้ (403)');}
    if(r.status===400){if(!read&&!retry)pending.current=null;throw Error(retry?'ยังไม่สามารถยืนยันผลรายการเดิม กรุณาตรวจสอบประวัติ':read?'ช่วงเวลาหรือขอบเขตไม่ถูกต้อง (400)':'ตรวจสอบหมวด วันที่ และยอดเงิน');}
    if(read){let reason='บริการตอบกลับไม่สำเร็จ';try{const body=await r.json();if(body?.error==='identity_unavailable')reason='ระบบยืนยันตัวตนไม่พร้อม';else if(body?.error==='expenses_unavailable')reason='ระบบอ่านบัญชีค่าใช้จ่ายไม่พร้อม';}catch{}throw Error(reason+' ('+r.status+') กรุณากดอัปเดตค่าใช้จ่าย');}
    throw Error('ยังไม่สามารถยืนยันผล กรุณาตรวจสอบและลองรายการเดิม');
   }
   const d=await r.json() as Snapshot;
   if(n!==seq.current)return false;
   if(d.status!=='ready'||d.vehicleId!==vehicleId||d.period!==payload.period||d.scope!==payload.scope||!Array.isArray(d.entries)||!Array.isArray(d.totals)||!Array.isArray(d.categories)||!Array.isArray(d.byCategory)||!Array.isArray(d.byVehicle))throw Error('ข้อมูลค่าใช้จ่ายไม่พร้อม');
   if(recoveryScope&&d.periodId!==recoveryScope.periodId){if(recoveryScope)clearOwnerDraft();else forget();admission.current=-1;receiptKey.current=null;receiptId.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setDraft(null);pending.current=null;setData(null);throw Error('สิทธิ์รถเปลี่ยนแปลง กรุณากลับไปเลือกรถใหม่');}
   if(read&&recoveryScope){
    const key=await ownerReceiptKey(recoveryScope);if(n!==seq.current)return false;
    receiptKey.current=key;receiptId.current=readOwnerReceipt(key);
    if(receiptId.current&&hasReceiptRow(receiptId.current,d.entries.filter(row=>row.vehicleId===vehicleId))){
     clearOwnerReceipt(key,receiptId.current);receiptId.current=null;recoveredCommitted.current=true;
     discardOwnerDraft(recoveryScope);pending.current=null;setDraft(null);
     setNotice('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ');
    }
   }
   choiceReceipt.current=choiceScope;setData(d);
   if(read&&recoveryScope){admission.current=recoveryEpoch();const recovered=readOwnerDraft<Draft>(recoveryScope);if(recovered&&recovered.view?.month===month&&recovered.view.yearMode===yearMode&&recovered.view.scope===scope){pending.current=recovered.pending;setDraft(recovered.draft);setNotice(recovered.pending?'ยังไม่ยืนยันผลรายการเดิม กรุณาตรวจสอบ / บันทึกรายการเดิม':'กู้คืนข้อมูลที่ยังไม่ได้ส่งแล้ว กรุณาตรวจสอบก่อนบันทึก');}}
   return true;
  }catch(e){if(n===seq.current)setError(e instanceof Error&&e.name!=='AbortError'&&e.name!=='TypeError'?e.message:payload.action==='list'?'ยังไม่สามารถตรวจสอบข้อมูล กรุณาลองใหม่':'ยังไม่สามารถยืนยันผล กรุณาตรวจสอบและลองรายการเดิม');return false;}
  finally{clearTimeout(timer);if(n===seq.current){lock.current=false;setBusy(false);}}
 }
 useEffect(()=>{admission.current=-1;receiptKey.current=null;receiptId.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setData(null);setDraft(null);pending.current=null;void call({action:'list',period,scope});return()=>{++seq.current;abort.current?.abort();lock.current=false;};},[access.accountId,access.token,vehicleId,period,scope,fleetUseId,ownedPeriodId]);
 useEffect(()=>{const warn=(e:BeforeUnloadEvent)=>{if(pending.current){e.preventDefault();e.returnValue='';}};window.addEventListener('beforeunload',warn);return()=>window.removeEventListener('beforeunload',warn);},[]);
 useEffect(()=>{if(seenRevision.current!==refreshRevision&&!draft&&!busy){seenRevision.current=refreshRevision;void call({action:'list',period,scope});}},[refreshRevision,draft,busy,period,scope]);
 function begin(){if(!data||busy||!mayWrite)return;const when=now();draftDirty.current=false;draftStartedAt.current=when;recoveredCommitted.current=false;setDraft({id:receiptId.current??crypto.randomUUID(),category:data.categories.find(c=>c.code==='OTHER')?.code??'',amount:'',when,note:'',km:''});setNotice(receiptId.current?'รายการก่อนหน้ายังไม่ยืนยันผล กรุณาตรวจประวัติ หรือกรอกข้อมูลเดิม ระบบจะใช้รหัสรายการเดิมเพื่อป้องกันการบันทึกซ้ำ':'');setError('');}
 const captureStarted=useRef(false);
 useEffect(()=>{if(captureEntry&&data&&!busy&&!draft&&!captureStarted.current){captureStarted.current=true;begin();}},[captureEntry,data,busy,draft]);
 const directEntryScope=JSON.stringify([access.accountId,vehicleId,fleetUseId]);
 const directEntryStarted=useRef('');
 useEffect(()=>{
  if(captureEntry||!mayWrite||!data||data.vehicleId!==vehicleId||busy||draft||choiceReceipt.current!==choiceScope||directEntryStarted.current===directEntryScope||recoveredCommitted.current)return;
  directEntryStarted.current=directEntryScope;
  begin();
 },[captureEntry,mayWrite,data,busy,draft,choiceScope,directEntryScope,vehicleId]);
 function edit(k:keyof Draft,v:string){if(!pending.current){draftDirty.current=true;setDraft(d=>d?{...d,[k]:v}:d);}}
 async function save(e:React.FormEvent){e.preventDefault();if(!draft||lock.current||!mayWrite||!navigator.onLine){setError('กรุณาเชื่อมต่อก่อนบันทึก');return;}
  const retry=!!pending.current;if(!pending.current){const when=new Date(draft.when+':00+07:00');if(!Number.isFinite(when.valueOf())){setError('ตรวจสอบวันเวลา');return;}
  pending.current={action:'record',period,scope,requestId:draft.id,category:draft.category,amount:draft.amount.trim(),occurredAt:when.toISOString(),note:draft.note.trim()||null,...(draft.km.trim()?{odometerKm:draft.km.trim()}:{})};retain(draft);}
  const requestId=draft.id,key=receiptKey.current;
  if(recoveryScope){const result=reserveOwnerReceipt(key,requestId);if(result==='conflict'){setError('มีรายการเดิมจากหน้าต่างอื่นที่ยังไม่ยืนยัน กรุณาเปิดหน้าจอใหม่เพื่อตรวจสอบ');return;}receiptStorageUnavailable.current=result==='unavailable';if(result==='saved')receiptId.current=requestId;}
  if(await call(pending.current,retry)){const id=draft.id;clearOwnerReceipt(key,id);receiptId.current=null;forget();pending.current=null;setDraft(null);setNotice('บันทึกค่าใช้จ่ายสำเร็จ (หากวันที่อยู่นอกช่วงที่เลือก ให้เปลี่ยนช่วงเวลา)');onSaved?.(id);} else if(receiptStorageUnavailable.current){setNotice("เครื่องนี้เก็บรหัสรายการหลังปิดแอปไม่ได้ กรุณาตรวจสอบประวัติก่อนสร้างรายการใหม่");}
 }
 function download(){if(!data||data.truncated||busy||data.period!==period||data.scope!==scope)return;
  const rows=[['วันที่ (ไทย)','รถ','หมวด','ชนิด','ยอดเงิน','สกุลเงิน','หมายเหตุ','รหัสรายการ'],...data.entries.map(e=>[date(e.occurredAt),e.vehicleName,e.categoryName,e.kind,e.amount,e.currency,e.note??'',e.id])];
  const blob=new Blob(['\uFEFF'+rows.map(r=>r.map(csvText).join(',')).join('\r\n')],{type:'text/csv;charset=utf-8'});const url=URL.createObjectURL(blob);const a=document.createElement('a');a.href=url;a.download='smartcarconnect-expenses-'+period+'.csv';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
 }
 return <section aria-label="บัญชีค่าใช้จ่ายรถ" className="rounded-2xl border border-border bg-surface p-4 space-y-4">
  <div className="flex items-center gap-2"><Wallet size={22}/><h2 className="font-semibold text-lg">ค่าใช้จ่ายรถ</h2></div><p className="text-sm text-muted-foreground">รถที่เลือก · {vehicleName}</p>
  {error&&<p role="alert" className="text-sm text-red-700">{error}</p>}{notice&&<p role="status" className="text-sm text-action-ink">{notice}</p>}
  {mayWrite&&!draft&&<Button className="w-full" disabled={!data||busy} onClick={begin}>+ บันทึกค่าใช้จ่าย</Button>}
  {draft&&<form onSubmit={save} className="space-y-3">
   <ActivityChoices label="หมวดที่ใช้บ่อยในช่วงที่เลือก" choices={choiceReceipt.current===choiceScope&&data?.vehicleId===vehicleId&&data.period===period&&data.scope===scope?frequentCategories(data.entries,vehicleId,data.categories):[]} disabled={busy||!!pending.current} onChoose={v=>edit('category',v)}/>
   <label className="block">หมวดค่าใช้จ่าย<select className={control} value={draft.category} required disabled={busy||!!pending.current} onChange={e=>edit('category',e.target.value)}>{data?.categories.map(c=><option key={c.code} value={c.code}>{c.name}</option>)}</select></label>
   <label className="block">ยอดค่าใช้จ่าย (บาท)<input className={control} inputMode="decimal" required value={draft.amount} maxLength={19} disabled={busy||!!pending.current} onChange={e=>edit('amount',e.target.value)}/></label>
   {!companyPolicy&&<label className="block">เลขไมล์จริง (กม.) — ไม่บังคับ<input className={control} inputMode="numeric" pattern="[0-9]{1,9}" maxLength={9} value={draft.km} disabled={busy||!!pending.current} onChange={e=>edit('km',e.target.value)}/></label>}<details><summary className="text-action-ink">รายละเอียดเพิ่มเติม</summary><label className="block mt-3">วันเวลา (ประเทศไทย)<input type="datetime-local" className={control} value={draft.when} disabled={busy||!!pending.current} onChange={e=>edit('when',e.target.value)}/></label><label className="block mt-3">หมายเหตุ<input className={control} value={draft.note} maxLength={240} disabled={busy||!!pending.current} onChange={e=>edit('note',e.target.value)}/></label></details>
   <p className="text-xs text-muted-foreground">บันทึกยอดจ่ายจริงครั้งเดียว เติมน้ำมัน/ชาร์จไฟให้ใช้ปุ่มเดิม ค่างวดรวมดอกเบี้ยแล้วไม่ต้องบันทึกดอกเบี้ยซ้ำ</p>
   <Button type="submit" className="w-full" disabled={busy}>{pending.current?'ตรวจสอบ / บันทึกค่าใช้จ่ายเดิม':'บันทึกค่าใช้จ่าย'}</Button>
   <Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} type="button" onClick={()=>{if(pending.current&&!window.confirm('ยังไม่ยืนยันผลรายการนี้ กรุณาตรวจประวัติก่อนสร้างรายการใหม่ ต้องการออกหรือไม่'))return;forget();pending.current=null;setDraft(null);}}>ยกเลิก</Button>
   {receiptId.current&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" type="button" disabled={busy} onClick={()=>{if(!window.confirm('ยืนยันว่าตรวจประวัติรายการเดิมแล้ว และต้องการเริ่มรายการใหม่? โปรดอย่าบันทึกซ้ำหากรายการเดิมสำเร็จแล้ว'))return;clearOwnerReceipt(receiptKey.current,receiptId.current!);receiptId.current=null;pending.current=null;forget();setDraft(null);setNotice('ปิดการตรวจสอบรายการเดิมแล้ว');}}>ตรวจสอบแล้ว เริ่มรายการใหม่</Button>}
  </form>}
  <div className="grid grid-cols-2 gap-2">
   <label className="text-sm">ขอบเขต<select className={control} value={scope} disabled={busy||!!draft} onChange={e=>setScope(e.target.value==='all'?'all':'vehicle')}><option value="vehicle">รถที่เลือก</option>{!shared&&!captureEntry&&!companyPolicy&&<option value="all">{fleet?'รถทุกคันในบริษัท':'รถทุกคันของฉัน'}</option>}</select></label>
   <label className="text-sm">ช่วงเวลา<select className={control} value={yearMode?'year':'month'} disabled={busy||!!draft} onChange={e=>setYearMode(e.target.value==='year')}><option value="month">รายเดือน</option><option value="year">รายปี</option></select></label>
  </div>
  <label className="block text-sm">{yearMode?'ปี (ค.ศ.)':'เดือน'}<input className={control} type={yearMode?'number':'month'} min={yearMode?'1900':'1900-01'} max={yearMode?'2199':'2199-12'} value={yearMode?month.slice(0,4):month} disabled={busy||!!draft} onChange={e=>{const v=e.target.value;if(yearMode?/^\d{4}$/.test(v):/^\d{4}-\d{2}$/.test(v))setMonth(yearMode?v+month.slice(4):v);}}/></label>
  <Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||!!draft} onClick={()=>void call({action:'list',period,scope})}>อัปเดตค่าใช้จ่าย</Button>
  {companyPolicy&&data&&!mayRead&&<p className="text-sm">บัญชีนี้บันทึกค่าใช้จ่ายได้ แต่ไม่มีสิทธิ์ดูประวัติ</p>}
  {data&&mayRead&&<><div className="rounded-xl bg-accent p-3"><p className="text-sm">ยอดจ่ายจริง (กระแสเงินสด)</p>{data.totals.length?data.totals.map(t=><p key={t.currency} className="text-xl font-bold">{money(t.amount)} {t.currency==='THB'?'บาท':t.currency}</p>):<p className="text-xl font-bold">0.00 บาท</p>}<p className="text-xs text-muted-foreground">{data.count} รายการ · เฉพาะรายการที่มีผล</p></div>
   <details open><summary className="font-medium text-action-ink">แยกตามหมวด</summary>{data.byCategory.map(t=><div key={t.code+t.currency} className="flex justify-between gap-2 py-2 border-b border-border text-sm"><span>{t.name}</span><b>{money(t.amount)} {t.currency}</b></div>)}</details>
   <details><summary className="font-medium text-action-ink">แยกตามรถ</summary>{data.byVehicle.map(t=><div key={t.vehicleId+t.currency} className="flex justify-between gap-2 py-2 text-sm"><span>{t.vehicleName}</span><b>{money(t.amount)} {t.currency}</b></div>)}</details>
   <div className="rounded-xl border border-border p-3 text-sm"><p className="font-medium">ยอดจ่ายที่บันทึกต่อกิโลเมตร</p>{data.cashPerKm?<><p className="font-bold">{money(data.cashPerKm.cashPerKm)} บาท/กม.</p><p>{date(data.cashPerKm.from)} – {date(data.cashPerKm.to)} · {data.cashPerKm.distanceKm} กม.</p></>:<p className="text-muted-foreground">ยังไม่มีช่วงเลขไมล์จริงที่เพียงพอ</p>}<p className="text-xs text-muted-foreground">ไม่ใช่ต้นทุนการครอบครอง (TCO) ยังไม่มีข้อมูลแยกเงินต้น ดอกเบี้ย และค่าเสื่อมเพียงพอ</p></div>
   <div className="flex items-center justify-between gap-2"><h3 className="font-semibold">ประวัติค่าใช้จ่าย</h3>{!shared&&<Button disabled={busy||data.truncated} onClick={download}><Download size={16}/> CSV</Button>}</div>
   {data.truncated&&<p role="status" className="text-sm">แสดงล่าสุด 2,000 รายการ ยอดสรุปรวมทั้งช่วง เลือกช่วงเดือนเพื่อส่งออกครบถ้วน</p>}
   {data.entries.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีค่าใช้จ่าย</p>:data.entries.map(e=><div key={e.id} className="rounded-xl border border-border p-3"><div className="flex justify-between gap-2"><span>{e.categoryName}</span><b>{money(e.amount)} {e.currency==='THB'?'บาท':e.currency}</b></div><p className="text-xs text-muted-foreground">{e.vehicleName} · {date(e.occurredAt)}</p>{e.recordedByName&&<p className="text-xs text-muted-foreground">บันทึกโดย {e.recordedByName}</p>}{e.note&&<p className="text-sm break-words">{e.note}</p>}</div>)}
  </>}
 </section>;
}
