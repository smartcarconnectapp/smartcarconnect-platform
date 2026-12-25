import {useEffect,useLayoutEffect,useRef,useState} from 'react';
import {ownerReceiptKey,readOwnerReceipt,reserveOwnerReceipt,clearOwnerReceipt,hasReceiptRow} from './owner-write-receipt';
import {readOwnerDraft,keepOwnerDraft,discardOwnerDraft,recoveryEpoch,clearOwnerDraft} from './owner-draft-recovery';
import {Fuel,Gauge,History,Pencil} from 'lucide-react';
import {useNavigationGuard} from './navigation';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {ActivityChoices,textChoices} from './activity-choices';
import {TemporaryEvidencePanel} from './temporary-evidence';
import {validGpsEstimate,gpsMileageIsApproximate} from './gps-mileage-estimate';

type Kind='odometer'|'fuel'|'charging'|'estimate'|'reset'|'correction';
type Odo={id:string;occurredAt:string;valueKm:number;superseded?:boolean;correctionOfId?:string|null;resetReason?:string|null};
type Estimate={id:string;estimatedAt:string;estimatedKm:number};
type Energy={id:string;occurredAt:string;kind:'FUEL'|'CHARGING';amount:number;quantity:number|null;unitPrice:number|null;fuelType:string|null;fullTank:boolean|null;quantitySource:string|null;station:string|null;note:string|null};
type Metrics={from:string;to:string;distanceKm:number;litres:number;kmPerL:number;lPer100Km:number;fuelCostPerKm:number;derivedQuantity:boolean};
type Snapshot={status:'ready';vehicleId:string;periodId:string;latestActual:Odo|null;latestEstimate:Estimate|null;gpsEstimate?:unknown;odometer:Odo[];estimates:Estimate[];energy:Energy[];metrics:Metrics|null;historyLimit:number};
const labels:Record<Kind,string>={odometer:'เลขไมล์จริง',fuel:'เติมเชื้อเพลิง',charging:'ชาร์จไฟ',estimate:'เลขไมล์ประมาณการ',reset:'เปลี่ยนหรือรีเซ็ตมิเตอร์',correction:'แก้ไขเลขไมล์'};
const fuelTypes:Record<string,string>={DIESEL:'ดีเซล',GASOLINE:'เบนซิน',GASOHOL:'แก๊สโซฮอล์',LPG:'LPG',CNG:'CNG / NGV (บันทึกยอดเงิน)',OTHER:'อื่น ๆ'};
const inputClass='w-full rounded-xl border border-border bg-surface px-3 py-3 text-base';
const today=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date()).replace(' ','T');
const date=(s:string)=>new Intl.DateTimeFormat('th-TH',{timeZone:'Asia/Bangkok',dateStyle:'medium',timeStyle:'short'}).format(new Date(s));
const number=(v:number)=>Number(v).toLocaleString('th-TH',{maximumFractionDigits:4});
type Draft={id:string;kind:Kind;when:string;amount:string;quantity:string;unitPrice:string;km:string;fuelType:string;fullTank:string;station:string;note:string;resetReason:string;chargingMode:string;correctionOfId?:string};
const fresh=(kind:Kind,record?:Odo):Draft=>({id:crypto.randomUUID(),kind,when:today(),amount:'',quantity:'',unitPrice:'',km:record?String(record.valueKm):'',fuelType:'',fullTank:'',station:'',note:'',resetReason:'',chargingMode:'',correctionOfId:record?.id});
export function UsagePanel({access,vehicleId,vehicleName,onSaved,refreshRevision=0,mode,readOnly=false,shared=false,captureEntry=false,ownedPeriodId}:{access:GarageAccess;ownedPeriodId?:string;vehicleId:string;vehicleName:string;onSaved?:(id?:string,kind?:'odometer'|'expense')=>void;refreshRevision?:number;mode:'odometer'|'energy';readOnly?:boolean;shared?:boolean;captureEntry?:boolean}){
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null),[draft,setDraft]=useState<Draft|null>(null),[advanced,setAdvanced]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');

 const [evidenceRecord,setEvidenceRecord]=useState<string|null>(null);
 const seenRevision=useRef(refreshRevision);
 const choiceScope=JSON.stringify([access.accountId,access.token,vehicleId]),choiceReceipt=useRef('');
 const request=useRef<AbortController|null>(null),seq=useRef(0),locked=useRef(false),pendingPayload=useRef<Record<string,unknown>|null>(null);
 const draftHasUserInput=!!draft&&(!!pendingPayload.current||draft.when!==today()||!!draft.amount.trim()||!!draft.quantity.trim()||!!draft.unitPrice.trim()||!!draft.km.trim()||!!draft.fuelType||!!draft.fullTank||!!draft.station.trim()||!!draft.note.trim()||!!draft.resetReason.trim()||!!draft.chargingMode||!!draft.correctionOfId);
 useNavigationGuard(draftHasUserInput);
 const recoveryScope=ownedPeriodId&&!shared&&!readOnly&&!captureEntry?{accountId:access.accountId,vehicleId,periodId:ownedPeriodId,kind:mode}:null;
 const admission=useRef(-1),receiptKey=useRef<string|null>(null),receiptId=useRef<string|null>(null),recoveredCommitted=useRef(false),receiptStorageUnavailable=useRef(false);
 function retain(d:Draft|null){keepOwnerDraft(recoveryScope,admission.current,d,pendingPayload.current);}
 function forget(){discardOwnerDraft(recoveryScope);admission.current=recoveryEpoch();}
 useLayoutEffect(()=>{if(draft)retain(draft);},[draft,busy,error]);

 async function call(payload:Record<string,unknown>,retry=false){
  if(!navigator.onLine){setError('ออฟไลน์ กรุณาเชื่อมต่อก่อนตรวจสอบรายการ');return false;}if(locked.current)return false;
  const mine=++seq.current;request.current?.abort();const ctrl=new AbortController();request.current=ctrl;locked.current=true;setBusy(true);setError('');setNotice('');
  const timer=setTimeout(()=>ctrl.abort(),15000);
  try{
   const response=await fetch(payload.action==='list'?'/api/usage/list':'/api/usage/record',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:payload}),signal:ctrl.signal,cache:'no-store'});
   if(mine!==seq.current)return false;
   if(!response.ok){
    if(response.status===401||response.status===403){if(recoveryScope)clearOwnerDraft();else forget();admission.current=-1;receiptKey.current=null;receiptId.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setSnapshot(null);setDraft(null);pendingPayload.current=null;throw Error('ไม่สามารถยืนยันสิทธิ์รถหรือบัญชี กรุณาตรวจสอบการเข้าสู่ระบบ');}
    if(response.status===400){if(payload.action!=='list'&&!retry)pendingPayload.current=null;throw Error(retry?'ยังไม่สามารถยืนยันผลรายการเดิม กรุณาตรวจสอบประวัติ':'ตรวจสอบข้อมูล วันที่ หรือยอดเงินและปริมาณอีกครั้ง');}
    throw Error('ยังไม่สามารถยืนยันผล กรุณาตรวจสอบการเชื่อมต่อและลองรายการเดิม');
   }
   const data=await response.json() as Snapshot;
   if(mine!==seq.current)return false;
   if(data.status!=='ready'||data.vehicleId!==vehicleId||!Array.isArray(data.energy)||!Array.isArray(data.odometer)||!Array.isArray(data.estimates))throw Error('ข้อมูลการใช้งานยังไม่พร้อม');
   if(recoveryScope&&data.periodId!==recoveryScope.periodId){if(recoveryScope)clearOwnerDraft();else forget();admission.current=-1;receiptKey.current=null;receiptId.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setDraft(null);pendingPayload.current=null;setSnapshot(null);throw Error('สิทธิ์รถเปลี่ยนแปลง กรุณากลับไปเลือกรถใหม่');}
   if(payload.action==='list'&&recoveryScope){
    const key=await ownerReceiptKey(recoveryScope);if(mine!==seq.current)return false;
    receiptKey.current=key;receiptId.current=readOwnerReceipt(key);
    if(receiptId.current&&hasReceiptRow(receiptId.current,[...data.energy,...data.odometer,...data.estimates,data.latestActual,data.latestEstimate])){
     clearOwnerReceipt(key,receiptId.current);receiptId.current=null;recoveredCommitted.current=true;
     discardOwnerDraft(recoveryScope);pendingPayload.current=null;setDraft(null);
     setNotice('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ');
    }
   }
   choiceReceipt.current=choiceScope;setSnapshot(data);
   if(payload.action==='list'&&recoveryScope){admission.current=recoveryEpoch();const recovered=readOwnerDraft<Draft>(recoveryScope);if(recovered){pendingPayload.current=recovered.pending;setDraft(recovered.draft);setNotice(recovered.pending?'ยังไม่ยืนยันผลรายการเดิม กรุณาตรวจสอบ / บันทึกรายการเดิม':'กู้คืนข้อมูลที่ยังไม่ได้ส่งแล้ว กรุณาตรวจสอบก่อนบันทึก');}}
   return true;
  }catch(e){if(mine===seq.current)setError(e instanceof Error&&e.name!=='AbortError'&&e.name!=='TypeError'?e.message:payload.action!=='list'?'ยังไม่สามารถยืนยันผลรายการ กรุณาตรวจสอบและลองรายการเดิม':'หมดเวลาตรวจสอบข้อมูล กรุณาลองใหม่');return false;}
  finally{clearTimeout(timer);if(mine===seq.current){locked.current=false;setBusy(false);}}
 }
 useEffect(()=>{
  admission.current=-1;receiptKey.current=null;receiptId.current=null;recoveredCommitted.current=false;receiptStorageUnavailable.current=false;setSnapshot(null);setDraft(null);setEvidenceRecord(null);pendingPayload.current=null;void call({action:'list'});
  return()=>{++seq.current;request.current?.abort();locked.current=false;};
 },[access.accountId,access.token,vehicleId,ownedPeriodId,mode]);
 useEffect(()=>{
  const warn=(event:BeforeUnloadEvent)=>{if(pendingPayload.current){event.preventDefault();event.returnValue='';}};
  window.addEventListener('beforeunload',warn);return()=>window.removeEventListener('beforeunload',warn);
 },[]);
 useEffect(()=>{if(seenRevision.current!==refreshRevision&&!draft&&!busy){seenRevision.current=refreshRevision;void call({action:'list'});}},[refreshRevision,draft,busy]);
 function begin(kind:Kind,record?:Odo){if(evidenceRecord||locked.current||readOnly||(shared&&(kind==='reset'||kind==='correction'||kind==='estimate')))return;pendingPayload.current=null;const next=fresh(kind,record);if(receiptId.current)next.id=receiptId.current;recoveredCommitted.current=false;setDraft(next);setAdvanced(false);setError('');setNotice(receiptId.current?'รายการก่อนหน้ายังไม่ยืนยันผล กรุณาตรวจประวัติ หรือกรอกข้อมูลเดิม ระบบจะใช้รหัสรายการเดิมเพื่อป้องกันการบันทึกซ้ำ':'');}
 const autoStartEnergy=mode==='energy'&&!!ownedPeriodId&&!readOnly&&!shared&&!captureEntry;
 const [energyEntryStarted,setEnergyEntryStarted]=useState(false);
 useEffect(()=>{
  if(!autoStartEnergy||!snapshot||busy||energyEntryStarted)return;
  setEnergyEntryStarted(true);
  if(!draft&&!recoveredCommitted.current)begin('fuel');
 },[autoStartEnergy,snapshot,busy,energyEntryStarted,draft]);
 const autoStartOdometer=mode==='odometer'&&!!ownedPeriodId&&!readOnly&&!captureEntry;
 const odometerStartedScope=useRef('');
 const odometerScope=JSON.stringify([access.accountId,vehicleId,ownedPeriodId]);
 useEffect(()=>{
  if(!autoStartOdometer||!snapshot||snapshot.vehicleId!==vehicleId||busy||draft||choiceReceipt.current!==choiceScope||odometerStartedScope.current===odometerScope||recoveredCommitted.current)return;
  odometerStartedScope.current=odometerScope;
  begin('odometer');
 },[autoStartOdometer,snapshot,busy,draft,vehicleId,choiceScope,odometerScope]);
 const captureStarted=useRef(false);
 useEffect(()=>{if(captureEntry&&mode==='odometer'&&snapshot&&!busy&&!draft&&!captureStarted.current){captureStarted.current=true;begin('odometer');}},[captureEntry,mode,snapshot,busy,draft]);
 function change<K extends keyof Draft>(key:K,value:Draft[K]){if(pendingPayload.current)return;setDraft(d=>d?{...d,[key]:value}:d);}
 async function save(e:React.FormEvent){
  e.preventDefault();if(!draft||locked.current||readOnly)return;if(!navigator.onLine){setError('ออฟไลน์ กรุณาเชื่อมต่อก่อนบันทึก');return;}
  const retry=!!pendingPayload.current;let payload=pendingPayload.current;
  if(!payload){
   const d=draft;payload={action:d.kind,requestId:d.id,odometerKm:d.km.trim()||null};
   if(d.kind==='correction')payload.correctionOfId=d.correctionOfId;
   else {const time=new Date(d.when+':00+07:00');if(!Number.isFinite(time.valueOf())){setError('ตรวจสอบวันเวลา');return;}payload.occurredAt=time.toISOString();}
   if(d.kind==='reset')payload.resetReason=d.resetReason.trim();
   if(d.kind==='fuel'||d.kind==='charging'){
    Object.assign(payload,{amount:d.amount.trim(),quantity:d.quantity.trim()||null,unitPrice:d.unitPrice.trim()||null,station:d.station.trim()||null,note:d.note.trim()||null});
    if(d.kind==='fuel')Object.assign(payload,{fuelType:d.fuelType||null,fullTank:d.fullTank===''?null:d.fullTank==='yes'});
    else payload.chargingMode=d.chargingMode||null;
   }
   pendingPayload.current=payload;retain(draft);
  }
  const id=String(payload.requestId??'');const key=receiptKey.current;
  if(recoveryScope){const result=reserveOwnerReceipt(key,id);if(result==='conflict'){setError('มีรายการเดิมจากหน้าต่างอื่นที่ยังไม่ยืนยัน กรุณาเปิดหน้าจอใหม่เพื่อตรวจสอบ');return;}receiptStorageUnavailable.current=result==='unavailable';if(result==='saved')receiptId.current=id;}
  if(await call(payload,retry)){clearOwnerReceipt(key,id);receiptId.current=null;forget();pendingPayload.current=null;setDraft(null);setNotice('บันทึกการใช้งานสำเร็จ');onSaved?.(typeof payload.requestId==='string'?payload.requestId:undefined,payload.action==='fuel'||payload.action==='charging'?'expense':payload.action==='odometer'||payload.action==='reset'||payload.action==='correction'?'odometer':undefined);} else if(receiptStorageUnavailable.current){setNotice("เครื่องนี้เก็บรหัสรายการหลังปิดแอปไม่ได้ กรุณาตรวจสอบประวัติก่อนสร้างรายการใหม่");}
 }
 const field=(label:string,key:keyof Draft,options:{required?:boolean;numeric?:boolean;maxLength?:number}={})=><label className="block space-y-1"><span className="text-sm">{label}</span><input className={inputClass} value={String(draft?.[key]??'')} required={options.required} maxLength={options.maxLength??120} inputMode={options.numeric?'decimal':'text'} disabled={busy||!!pendingPayload.current} onChange={e=>change(key,e.target.value)}/></label>;
 const isEnergy=draft?.kind==='fuel'||draft?.kind==='charging';
 function switchEnergyMode(){
  if(!draft||!isEnergy||busy||pendingPayload.current||locked.current)return;
  setDraft(current=>current?{...current,kind:current.kind==='fuel'?'charging':'fuel',quantity:'',unitPrice:'',fuelType:'',fullTank:'',chargingMode:''}:current);
  setAdvanced(false);setError('');setNotice('');
 }
 const history=choiceReceipt.current===choiceScope&&snapshot?.vehicleId===vehicleId?snapshot:null;
 const sameEnergy=history?.energy.filter(x=>x.kind===(draft?.kind==='fuel'?'FUEL':'CHARGING'))??[];
 const fuelChoices=textChoices(sameEnergy.map(x=>x.fuelType)).filter(x=>Object.hasOwn(fuelTypes,x.value)).map(x=>({...x,label:fuelTypes[x.value]}));
 const gps=validGpsEstimate(snapshot?.gpsEstimate,snapshot?.latestActual);
 return <section className="rounded-2xl border border-border bg-surface p-4 space-y-4" aria-label="บันทึกการใช้งานรถ">
  <div><p className="text-xs text-muted-foreground">รถที่เลือก · {vehicleName}</p><h2 className="font-semibold text-lg">{mode==='odometer'?'เลขไมล์':'เติมน้ำมัน'}</h2></div>
  {error&&<p role="alert" className="text-sm text-red-700">{error}</p>}
  {notice&&<p role="status" className="text-sm text-emerald-700">{notice}</p>}
  {!snapshot&&!draft&&<Button disabled={busy} onClick={()=>void call({action:'list'})}>{busy?'กำลังโหลด':'โหลดข้อมูลการใช้งาน'}</Button>}
  {snapshot&&<>{mode==='odometer'&&<div className="rounded-xl bg-accent p-3"><p className="text-xs text-muted-foreground">เลขไมล์ล่าสุด</p><p className="font-semibold text-xl" title={gps&&gpsMileageIsApproximate(gps)?'ประมาณจาก GPS'+(gps.missingRounds?' · ข้อมูลบางรอบไม่ครบ':''):undefined}>{gps?(gpsMileageIsApproximate(gps)?'≈ ':'')+number(gps.estimatedKm)+' กม.':snapshot.latestActual?number(snapshot.latestActual.valueKm)+' กม.':'ยังไม่มี'}</p></div>}
   {!readOnly&&!draft&&mode==='odometer'&&<><div className="grid grid-cols-1 gap-2"><Button className="col-span-2 bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>begin('odometer')}><Gauge size={18}/> บันทึกเลขไมล์</Button></div>{!shared&&!captureEntry&&<details className="text-sm"><summary className="cursor-pointer font-medium text-action-ink">ตัวเลือกเลขไมล์เพิ่มเติม</summary><div className="mt-2 flex flex-wrap gap-2"><Button disabled={busy} onClick={()=>begin('estimate')}>บันทึกค่าประมาณ</Button><Button disabled={busy} onClick={()=>begin('reset')}>เปลี่ยน / รีเซ็ตมิเตอร์</Button></div></details>}</>}
   {autoStartEnergy&&energyEntryStarted&&!draft&&snapshot&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>begin('fuel')}>เติมน้ำมันรายการใหม่</Button>}
   {draft&&<form onSubmit={save} className="space-y-3 border-t border-border pt-3">
    <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">{labels[draft.kind]}</h3>
     {isEnergy&&<button type="button" aria-label={draft.kind==='fuel'?'บันทึกค่าไฟแทน':'กลับไปบันทึกน้ำมัน'} className="min-h-9 px-2 text-xs font-medium text-action-ink underline underline-offset-2" disabled={busy||!!pendingPayload.current} onClick={switchEnergyMode}>{draft.kind==='fuel'?'บันทึกค่าไฟแทน':'กลับไปบันทึกน้ำมัน'}</button>}
    </div>
    {isEnergy&&field('ยอดเงิน (บาท)', 'amount',{required:true,numeric:true,maxLength:14})}
    {isEnergy&&field('เลขไมล์จริง (กม.) — ไม่บังคับ','km',{numeric:true,maxLength:9})}
    {draft.kind==='fuel'&&<ActivityChoices label="ชนิดเชื้อเพลิงที่เคยใช้" choices={fuelChoices} disabled={busy||!!pendingPayload.current} onChoose={v=>{if(pendingPayload.current)return;setDraft(d=>d?{...d,fuelType:v,...(v==='CNG'?{quantity:'',unitPrice:''}:{})}:d);setAdvanced(true);}}/>}
    {isEnergy&&<ActivityChoices label="สถานีที่เคยใช้" choices={textChoices(sameEnergy.map(x=>x.station),120)} disabled={busy||!!pendingPayload.current} onChoose={v=>{change('station',v);setAdvanced(true);}}/>}
    {draft.kind!=='estimate'&&draft.kind!=='correction'&&history?.latestActual&&<p className="text-xs text-muted-foreground">เลขไมล์ล่าสุด {gps?(gpsMileageIsApproximate(gps)?'≈ ':'')+number(gps.estimatedKm):number(history.latestActual.valueKm)} กม. (ไม่กรอกแทนอัตโนมัติ)</p>}
    {!isEnergy&&field('เลขไมล์ (กม.)','km',{required:true,numeric:true,maxLength:9})}
    {draft.kind==='reset'&&field('เหตุผลที่เปลี่ยนหรือรีเซ็ตมิเตอร์','resetReason',{required:true,maxLength:240})}
    {draft.kind==='estimate'&&<p className="text-xs text-muted-foreground">ต้องมีเลขไมล์จริงก่อน ค่าประมาณไม่ทับข้อมูลจริง</p>}
    {isEnergy&&<button type="button" className="font-medium text-action-ink underline text-sm" onClick={()=>setAdvanced(a=>!a)}>{advanced?'ซ่อนรายละเอียด':'เพิ่มรายละเอียด (ไม่บังคับ)'}</button>}
    {(!isEnergy||advanced)&&draft.kind!=='correction'&&<label className="block space-y-1"><span className="text-sm">วันเวลา (ประเทศไทย)</span><input className={inputClass} type="datetime-local" required value={draft.when} disabled={busy||!!pendingPayload.current} onChange={e=>change('when',e.target.value)}/></label>}
    {isEnergy&&advanced&&<>
     {draft.kind==='fuel'&&<label className="block space-y-1"><span className="text-sm">ชนิดเชื้อเพลิง</span><select className={inputClass} value={draft.fuelType} disabled={busy||!!pendingPayload.current} onChange={e=>{const v=e.target.value;setDraft(d=>d?{...d,fuelType:v,...(v==='CNG'?{quantity:'',unitPrice:''}:{})}:d);}}><option value="">ยังไม่ระบุ</option>{Object.entries(fuelTypes).map(([v,n])=><option key={v} value={v}>{n}</option>)}</select></label>}
     {draft.fuelType!=='CNG'&&<>{field(draft.kind==='fuel'?'ปริมาณ (ลิตร)':'พลังงาน (kWh)','quantity',{numeric:true,maxLength:13})}{field(draft.kind==='fuel'?'ราคาต่อลิตร':'ราคาต่อ kWh','unitPrice',{numeric:true,maxLength:13})}<p className="text-xs text-muted-foreground">หากไม่มีปริมาณ แต่มีราคา ระบบคำนวณปริมาณจากยอดเงินได้</p></>}
     {draft.kind==='fuel'&&<label className="block space-y-1"><span className="text-sm">เต็มถังหรือไม่</span><select className={inputClass} value={draft.fullTank} disabled={busy||!!pendingPayload.current} onChange={e=>change('fullTank',e.target.value)}><option value="">ไม่ทราบ</option><option value="yes">เต็มถัง</option><option value="no">ไม่เต็มถัง</option></select></label>}
     {draft.kind==='charging'&&<label className="block space-y-1"><span className="text-sm">ประเภทการชาร์จ</span><select className={inputClass} value={draft.chargingMode} disabled={busy||!!pendingPayload.current} onChange={e=>change('chargingMode',e.target.value)}><option value="">ไม่ระบุ</option><option>AC</option><option>DC</option><option value="HOME">ที่บ้าน</option><option value="OTHER">อื่น ๆ</option></select></label>}
     {field('สถานี','station')}{field('หมายเหตุ','note',{maxLength:240})}
    </>}
    <Button className="w-full" type="submit" disabled={busy}>{pendingPayload.current?'ตรวจสอบ / บันทึกรายการเดิม':'บันทึก'}</Button>
        {!pendingPayload.current&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" type="button" disabled={busy} onClick={()=>{forget();setDraft(null);}}>ยกเลิก</Button>}
    {receiptId.current&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" type="button" disabled={busy} onClick={()=>{if(!window.confirm('ยืนยันว่าตรวจประวัติรายการเดิมแล้ว และต้องการเริ่มรายการใหม่? โปรดอย่าบันทึกซ้ำหากรายการเดิมสำเร็จแล้ว'))return;clearOwnerReceipt(receiptKey.current,receiptId.current!);receiptId.current=null;pendingPayload.current=null;forget();setDraft(null);setNotice('ปิดการตรวจสอบรายการเดิมแล้ว');}}>ตรวจสอบแล้ว เริ่มรายการใหม่</Button>}
    {pendingPayload.current&&<p className="text-xs text-muted-foreground">ยังไม่ยืนยันผล อย่าเพิ่มรายการใหม่ ให้ลองรายการเดิม หากออกจากหน้านี้ ให้ตรวจประวัติก่อนกรอกใหม่</p>}
   </form>}
   {mode==='energy'&&<><div className="rounded-xl border border-border p-3 space-y-2"><h3 className="font-semibold">อัตราสิ้นเปลือง</h3>{snapshot.metrics?<><div className="grid grid-cols-2 gap-2"><div><p className="text-xs text-muted-foreground">กม./ลิตร</p><p className="text-xl font-bold">{number(snapshot.metrics.kmPerL)}</p></div><div><p className="text-xs text-muted-foreground">ค่าเชื้อเพลิง บาท/กม.</p><p className="text-xl font-bold">{number(snapshot.metrics.fuelCostPerKm)}</p></div></div><p className="text-xs text-muted-foreground">{number(snapshot.metrics.distanceKm)} กม. · {number(snapshot.metrics.litres)} ลิตร · {date(snapshot.metrics.from)} ถึง {date(snapshot.metrics.to)}{snapshot.metrics.derivedQuantity?' · มีปริมาณจากการคำนวณ':''}</p></>:<p className="text-sm text-muted-foreground">ยังมีข้อมูลไม่พอ ต้องมีการเติมเต็มถังสองครั้ง เลขไมล์และปริมาณเชื้อเพลิงครบ ไม่ประมาณค่าที่ขาด</p>}</div>
   <details open className="space-y-2"><summary className="font-medium text-action-ink"><History size={16} className="inline"/> ประวัติเติมเชื้อเพลิง / ชาร์จไฟ</summary>{snapshot.energy.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีรายการ</p>:snapshot.energy.map(x=><div key={x.id} className="rounded-xl border border-border p-3"><div className="flex justify-between gap-2"><p className="font-medium">{x.kind==='FUEL'?'เติมเชื้อเพลิง':'ชาร์จไฟ'}</p><p className="font-semibold">{Number(x.amount).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2})} บาท</p></div><p className="text-xs text-muted-foreground">{date(x.occurredAt)}{x.quantity!=null?' · '+number(x.quantity)+(x.kind==='FUEL'?' ลิตร':' kWh'):''}{x.quantitySource==='CALCULATED'?' (คำนวณ)':''}{x.fuelType?' · '+(fuelTypes[x.fuelType]??x.fuelType):''}{x.fullTank===true?' · เต็มถัง':x.fullTank===false?' · ไม่เต็มถัง':''}</p>{x.station&&<p className="text-sm">{x.station}</p>}{x.note&&<p className="text-xs">{x.note}</p>}</div>)}</details></>}
   {mode==='odometer'&&<><details className="space-y-2"><summary className="font-medium text-action-ink">ประวัติเลขไมล์จริง</summary>{snapshot.odometer.map(x=><div className="rounded-xl border border-border p-3" key={x.id}><p className="font-medium">{number(x.valueKm)} กม.{x.superseded?' (ถูกแก้ไขแล้ว)':''}</p><p className="text-xs text-muted-foreground">{date(x.occurredAt)}{x.resetReason?' · เปลี่ยน/รีเซ็ตมิเตอร์: '+x.resetReason:''}{x.correctionOfId?' · รายการแก้ไข':''}</p>{!readOnly&&!shared&&!draft&&!captureEntry&&<Button type="button" disabled={busy||!!evidenceRecord} className="mt-2 bg-surface text-action-ink ring-1 ring-border" onClick={()=>setEvidenceRecord(x.id)}>ภาพหลักฐานชั่วคราว</Button>}{!readOnly&&!shared&&!draft&&!captureEntry&&evidenceRecord===x.id&&<TemporaryEvidencePanel key={access.accountId+':'+vehicleId+':'+x.id} access={access} vehicleId={vehicleId} record={x} onClose={()=>setEvidenceRecord(null)}/>}{!readOnly&&!shared&&!x.superseded&&!draft&&<Button disabled={busy||!!evidenceRecord} className="mt-2 bg-surface text-action-ink ring-1 ring-border" onClick={()=>begin('correction',x)}><Pencil size={14}/> แก้ไขโดยเก็บประวัติ</Button>}</div>)}</details>
   <details className="space-y-2"><summary className="font-medium text-action-ink">ประวัติค่าประมาณ</summary>{snapshot.estimates.map(x=><p key={x.id} className="text-sm">{date(x.estimatedAt)} · ประมาณ {number(x.estimatedKm)} กม.</p>)}</details></>}
   <p className="text-xs text-muted-foreground">แสดงล่าสุดไม่เกิน {snapshot.historyLimit} รายการต่อประเภท</p>
  </>}
 </section>;
}
