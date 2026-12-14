import {useEffect,useState} from 'react';
import type {GarageAccess} from './identity';
type Work='energy'|'expense'|'odometer'|'service'|'tax'|'insurance';
type Row={id:string;when:string|null;label:string;detail:string;work:Work;amount?:string;currency?:string};
type Expense={id:string;vehicleId:string;occurredAt:string;kind:string;categoryName:string;amount:string;currency:string};
type Energy={id:string;kind:string;station?:string|null;quantity?:number|null;quantitySource?:string;odometerRecordId?:string|null};
type Odo={id:string;occurredAt:string;valueKm:number;source?:string;verificationStatus?:string;superseded?:boolean};
type Service={id:string;performedAt:string;workType:string;provider?:string|null;odometerKm?:number|null;payments:{id:string}[]};
type Doc={id:string;type:string;eventDate:string|null;effectiveFrom:string|null;expiresOn:string|null;superseded:boolean;provider?:string|null};
type Total={currency:string;amount:string;count:number};
type Snapshot={usage:{odometer:Odo[];energy:Energy[];historyLimit:number};expenses:{entries:Expense[];totals:Total[];count:number;truncated:boolean};services:{entries:Service[];historyLimit:number};maintenance:{documents:Doc[]}};
type Result={key:string;data:Partial<Snapshot>;failed:string[];loading:boolean};
const monthOf=(d:Date)=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit'}).format(d);
const dayOf=(s:string)=>/^\d{4}-\d{2}-\d{2}$/.test(s)?s:new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(s));
const validDate=(s:unknown):s is string=>typeof s==='string'&&Number.isFinite(Date.parse(s));
const money=(s:string)=>{const [a,b='']=s.split('.');return a.replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+b.padEnd(2,'0');};
const labels:Record<Work,string>={energy:'เติมน้ำมัน / ชาร์จไฟ',expense:'ค่าใช้จ่าย',odometer:'เลขไมล์',service:'ซ่อมบำรุง',tax:'ภาษี / พ.ร.บ.',insurance:'ประกันภัย'};
const docLabels:Record<string,string>={ROAD_TAX:'ภาษีรถ',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัยสมัครใจ',INSPECTION:'ตรวจสภาพรถ',OTHER:'เอกสารอื่น'};
const docNames:Record<string,string>={usage:'การใช้งาน',expenses:'ค่าใช้จ่าย',services:'ซ่อมบำรุง',maintenance:'เอกสาร'};
const amountValid=(v:unknown)=>typeof v==='string'&&/^-?\d+(\.\d{1,2})?$/.test(v);
const cents=(s:string)=>{const neg=s.startsWith('-'),[a,b='']=s.replace(/^-/,'').split('.');return (neg?-1n:1n)*(BigInt(a)*100n+BigInt(b.padEnd(2,'0')));};
function reconcile(entries:Expense[],totals:Total[],truncated:boolean){
 if(truncated)return true; // Native totals include rows outside the bounded list.
 const sums=new Map<string,{amount:bigint;count:number}>();
 for(const e of entries){const v=sums.get(e.currency)??{amount:0n,count:0};v.amount+=cents(e.amount);v.count++;sums.set(e.currency,v);}
 return sums.size===totals.length&&totals.every(t=>{const v=sums.get(t.currency);return v?.amount===cents(t.amount)&&v.count===t.count;});
}
const ids=(a:any):boolean=>Array.isArray(a)&&a.every(x=>x&&typeof x.id==='string')&&new Set(a.map(x=>x.id)).size===a.length;
function derive(data:Partial<Snapshot>,month:string):Row[]{
 const out:Row[]=[],energy=new Map(data.usage?.energy.map(x=>[x.id,x])??[]);
 // The expense ID is the exact native energy identity. Monetary values are sourced only from the ledger.
 for(const e of data.expenses?.entries??[]){
  if(!validDate(e.occurredAt)||dayOf(e.occurredAt).slice(0,7)!==month)continue;
  const isEnergy=e.kind==='FUEL'||e.kind==='CHARGING',en=energy.get(e.id);
  const detail=en?[en.station,en.quantity!=null?en.quantity+(e.kind==='FUEL'?' ลิตร':' kWh')+(en.quantitySource==='CALCULATED'?' (คำนวณ)':''):null].filter(Boolean).join(' · '):'';
  out.push({id:'cash-'+e.id,when:e.occurredAt,label:isEnergy?(e.kind==='FUEL'?'เติมน้ำมัน':'ชาร์จไฟ'):e.categoryName,detail:detail||'รายการจ่ายจริง',work:isEnergy?'energy':'expense',amount:e.amount,currency:e.currency});
 }
 // No separate energy cash row if ledger is missing: show incomplete source instead of inventing a total.
 for(const o of data.usage?.odometer??[])if(validDate(o.occurredAt)&&dayOf(o.occurredAt).slice(0,7)===month&&!o.superseded&&o.source!=='CALCULATED'&&o.verificationStatus!=='REJECTED'&&Number.isFinite(o.valueKm)&&o.valueKm>=0)
  out.push({id:'odo-'+o.id,when:o.occurredAt,label:'บันทึกเลขไมล์จริง',detail:o.valueKm.toLocaleString('th-TH')+' กม.',work:'odometer'});
 for(const s of data.services?.entries??[])if(validDate(s.performedAt)&&dayOf(s.performedAt).slice(0,7)===month)
  out.push({id:'service-'+s.id,when:s.performedAt,label:s.workType,detail:[s.provider,s.odometerKm!=null?s.odometerKm.toLocaleString('th-TH')+' กม.':null,'งานที่ทำ · ยอดจ่ายอยู่ในบัญชีค่าใช้จ่าย'].filter(Boolean).join(' · '),work:'service'});
 for(const d of data.maintenance?.documents??[]){
  const event=validDate(d.eventDate)?d.eventDate:validDate(d.effectiveFrom)?d.effectiveFrom:null;
  if(event&&dayOf(event).slice(0,7)!==month)continue;
  out.push({id:'doc-'+d.id,when:event,label:docLabels[d.type]??'เอกสารรถ',detail:[d.eventDate?'วันที่ดำเนินการ':event?'วันเริ่มมีผล (ไม่ใช่วันชำระเงิน)':'ไม่ทราบวันที่ดำเนินการ',d.provider,d.expiresOn?'หมดอายุ '+d.expiresOn:null,d.superseded?'มีรายการต่ออายุแล้ว':null].filter(Boolean).join(' · '),work:d.type==='VOLUNTARY_INSURANCE'?'insurance':'tax'});
 }
 return out.sort((a,b)=>{
  if(!a.when||!b.when)return Number(!!b.when)-Number(!!a.when)||a.id.localeCompare(b.id);
  const dateOrder=dayOf(b.when).localeCompare(dayOf(a.when));if(dateOrder)return dateOrder;
  const aTimed=a.when.length>10,bTimed=b.when.length>10;
  return Number(bTimed)-Number(aTimed)||(aTimed&&bTimed?Date.parse(b.when)-Date.parse(a.when):0)||a.id.localeCompare(b.id);
 });
}
export function VehicleTimeline({access,vehicleId,periodId,onSelect}:{access:GarageAccess;vehicleId:string;periodId:string;onSelect:(work:Work)=>void}){
 const [month,setMonth]=useState(()=>monthOf(new Date())),[filter,setFilter]=useState<Work|'all'>('all'),[limit,setLimit]=useState(20),[retry,setRetry]=useState(0),[result,setResult]=useState<Result|null>(null);
 const key=JSON.stringify([access.accountId,access.token,vehicleId,periodId,month,retry]);
 useEffect(()=>{
  const c=new AbortController();let active=true;
  setResult({key,data:{},failed:[],loading:true});
  async function read<K extends keyof Snapshot>(name:K,details:Record<string,string>):Promise<[K,Snapshot[K]|null]>{
   try{
    const r=await fetch('/api/'+name+'/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details}),signal:c.signal,cache:'no-store'});
    if(!r.ok)return [name,null];const v=await r.json();
    if(v.status!=='ready'||v.vehicleId!==vehicleId||v.periodId!==periodId)return [name,null];
    if(name==='usage'&&(!ids(v.odometer)||!ids(v.energy)))return [name,null];
    if(name==='services'&&!ids(v.entries))return [name,null];
    if(name==='maintenance'&&!ids(v.documents))return [name,null];
    if(name==='expenses'&&(v.period!==month||v.scope!=='vehicle'||!ids(v.entries)||!Array.isArray(v.totals)||typeof v.truncated!=='boolean'||!Number.isSafeInteger(v.count)||v.count<v.entries.length||(!v.truncated&&v.count!==v.entries.length)||!v.entries.every((e:Expense)=>e.vehicleId===vehicleId&&validDate(e.occurredAt)&&dayOf(e.occurredAt).slice(0,7)===month&&amountValid(e.amount)&&/^[A-Z]{3}$/.test(e.currency))||!v.totals.every((t:Total)=>amountValid(t.amount)&&/^[A-Z]{3}$/.test(t.currency)&&Number.isSafeInteger(t.count)&&t.count>=0)||new Set(v.totals.map((t:Total)=>t.currency)).size!==v.totals.length||v.totals.reduce((n:number,t:Total)=>n+t.count,0)!==v.count||!reconcile(v.entries,v.totals,v.truncated)))return [name,null];
    return [name,v as Snapshot[K]];
   }catch{return [name,null];}
  }
  const timer=window.setTimeout(()=>c.abort(),15000);
  void Promise.all([read('usage',{action:'list'}),read('expenses',{action:'list',scope:'vehicle',period:month}),read('services',{action:'list'}),read('maintenance',{action:'list'})]).then(rows=>{
   if(!active)return;const data:Partial<Snapshot>={},failed:string[]=[];
   for(const [name,value] of rows){if(value===null)failed.push(name);else Object.assign(data,{[name]:value});}
   setResult({key,data,failed,loading:false});
  }).finally(()=>clearTimeout(timer));
  return()=>{active=false;c.abort();clearTimeout(timer);};
 },[key]);
 const current=result?.key===key?result:null,data=current?.data??{},all=derive(data,month),rows=all.filter(r=>filter==='all'||r.work===filter);
 const visible=rows.slice(0,limit),partial=!!current?.failed.length||!!data.expenses?.truncated||(data.usage?.odometer.length??0)>=100||(data.usage?.energy.length??0)>=100||(data.services?.entries.length??0)>=100;
 const control='w-full rounded-xl border border-border bg-surface p-3 text-sm';
 return <section aria-label="ประวัติรถทั้งหมด" className="space-y-3 rounded-2xl border border-border bg-surface p-3">
  <h2 className="text-lg font-semibold">ประวัติรถทั้งหมด</h2>
  <div className="grid grid-cols-2 gap-2"><label className="min-w-0 text-sm">เดือน<input aria-label="เดือนประวัติรถ" type="month" className={control} min="1900-01" max="2199-12" value={month} onChange={e=>{if(/^\d{4}-\d{2}$/.test(e.target.value)){setMonth(e.target.value);setLimit(20);}}}/></label><label className="min-w-0 text-sm">ประเภท<select aria-label="ประเภทประวัติรถ" className={control} value={filter} onChange={e=>{setFilter(e.target.value as Work|'all');setLimit(20);}}><option value="all">ทั้งหมด</option>{Object.entries(labels).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label></div>
  <button type="button" className="min-h-11 text-sm text-action-ink" onClick={()=>setRetry(n=>n+1)}>อัปเดตประวัติ</button>
  {!current||current.loading?<p role="status">กำลังอ่านประวัติ…</p>:<>
   {current.failed.length>0&&<p role="alert" className="text-sm text-error">อ่านข้อมูลไม่ครบ: {current.failed.map(k=>docNames[k]).join(' / ')} กรุณาอัปเดตอีกครั้ง</p>}
   {data.expenses&&<div className="rounded-xl bg-accent p-3"><p className="text-sm">ยอดจ่ายจริงในเดือนที่เลือก (ทุกประเภท)</p>{data.expenses.count===0?<b>ยังไม่มีค่าใช้จ่าย</b>:data.expenses.totals.map(t=><b className="block break-words" key={t.currency}>{money(t.amount)} {t.currency==='THB'?'บาท':t.currency}</b>)}<p className="text-xs">{data.expenses.count} รายการจากบัญชีค่าใช้จ่าย</p></div>}
   <p className="text-xs text-muted-foreground">แสดงประวัติที่อ่านได้: เลขไมล์และงานซ่อมล่าสุดไม่เกิน 100 รายการต่อประเภท ค่าใช้จ่ายไม่เกิน 2,000 รายการต่อเดือน เอกสารไม่ทราบวันแสดงแยกท้ายรายการ ไม่ใช่ประวัติครบตลอดอายุรถ</p>
   {partial&&<p className="text-xs text-muted-foreground">ข้อมูลบางส่วนอาจไม่ครบ โปรดดูรายละเอียดในเมนูเดิม</p>}
   {!rows.length&&<p className="text-sm">{partial?'ยังไม่พบรายการจากข้อมูลที่อ่านได้':'ไม่พบรายการในข้อมูลที่อ่านได้'}</p>}
   {visible.map((r,i)=><div key={r.id}>{(i===0||(!r.when&&visible[i-1].when)||(r.when&&visible[i-1].when&&dayOf(r.when)!==dayOf(visible[i-1].when!)))&&<h3 className="mt-3 text-xs font-medium text-muted-foreground">{r.when?new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeZone:'Asia/Bangkok'}).format(new Date(r.when)):'ไม่ทราบวันที่ดำเนินการ'}</h3>}<button type="button" className="min-h-14 w-full rounded-xl border border-border p-3 text-left mt-1 focus-visible:outline-2" onClick={()=>onSelect(r.work)}><span className="flex flex-wrap items-baseline justify-between gap-2"><b className="break-words">{r.label}</b>{r.amount!==undefined&&<b>{money(r.amount)} {r.currency==='THB'?'บาท':r.currency}</b>}</span><span className="block text-xs text-muted-foreground break-words">{r.detail}</span><span className="text-xs text-action-ink">ดูรายละเอียดใน {labels[r.work]} ›</span></button></div>)}
   {rows.length>limit&&<button type="button" className="min-h-11 text-action-ink" onClick={()=>setLimit(n=>n+20)}>แสดงเพิ่มเติม ({rows.length-limit})</button>}
  </>}
 </section>;
}
