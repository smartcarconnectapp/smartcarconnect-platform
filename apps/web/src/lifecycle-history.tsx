import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
type Period={id:string;vehicleId:string;label:string;startedAt:string;endedAt:string|null};
type Fact={id:string;kind:'odometer'|'service'|'expense';when:string;detail:string;km:number|null;amount:string|null;currency:string|null;superseded:boolean};
const kindLabel={odometer:'เลขไมล์',service:'ซ่อมบำรุง',expense:'ค่าใช้จ่าย'};
const date=(s:string)=>new Date(s).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'});
// Excel-compatible CSV with spreadsheet formula injection protection for text values.
const csv=(v:unknown)=>{let s=String(v??'');if(/^[\s]*[=+@\-]|^[\t\r\n]/.test(s))s="'"+s;return '"'+s.replace(/"/g,'""')+'"';};
export function LifecycleHistory({access}:{access:GarageAccess}){
 const [periods,setPeriods]=useState<Period[]>([]),[selected,setSelected]=useState(''),[includeExpenses,setIncludeExpenses]=useState(false),[rows,setRows]=useState<Fact[]|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState('');
 const request=useRef<AbortController|null>(null);
 async function load(details:{periodId?:string;includeExpenses?:boolean},save=false){
  request.current?.abort();const ctrl=new AbortController();request.current=ctrl;setBusy(true);setError('');setRows(null);
  try{
   const response=await fetch('/api/lifecycle/history',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(details),cache:'no-store',signal:ctrl.signal});
   if(!response.ok)throw Error(response.status===409?'ประวัติมีจำนวนมากเกินขอบเขตการส่งออกครั้งเดียว':response.status===401||response.status===403?'ไม่มีสิทธิ์เข้าถึงประวัตินี้':'ยังโหลดประวัติไม่สำเร็จ');
   const data=await response.json();if(ctrl.signal.aborted)return;
   if(!details.periodId){if(!Array.isArray(data.periods))throw Error('ข้อมูลไม่สมบูรณ์');setPeriods(data.periods);return;}
   if(data.periodId!==details.periodId||!Array.isArray(data.rows))throw Error('ข้อมูลไม่ตรงช่วงการครอบครอง');
   const facts=data.rows as Fact[];setRows(facts);
   if(save){
    const period=periods.find(p=>p.id===details.periodId);if(!period)throw Error('ไม่พบช่วงการครอบครอง');
    const lines=[['รถ','เริ่มครอบครอง','สิ้นสุดการครอบครอง','ประเภท','วันเวลา','รายละเอียด','เลขไมล์ (กม.)','ยอดเงิน','สกุลเงิน','สถานะ'],...facts.map(f=>[period.label,date(period.startedAt),period.endedAt?date(period.endedAt):'',kindLabel[f.kind],date(f.when),f.detail,f.km,f.amount,f.currency,f.superseded?'ถูกแก้ไขแล้ว':''])];
    const url=URL.createObjectURL(new Blob(['\ufeff'+lines.map(row=>row.map(csv).join(',')).join('\r\n')],{type:'text/csv;charset=utf-8'}));const a=document.createElement('a');a.href=url;a.download='smartcarconnect-history-'+period.id.slice(-6)+'.csv';document.body.appendChild(a);a.click();a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);
   }
  }catch(e){if(!ctrl.signal.aborted){setError(e instanceof Error?e.message:'ยังโหลดไม่สำเร็จ');if(!details.periodId)setPeriods([]);}}
  finally{if(request.current===ctrl&&!ctrl.signal.aborted)setBusy(false);}
 }
 useEffect(()=>{setPeriods([]);setSelected('');setIncludeExpenses(false);void load({});return()=>request.current?.abort();},[access.token]);
 return <section aria-label="ประวัติการครอบครองและส่งออก" className="rounded-2xl border border-border bg-surface p-4 space-y-3">
  <h2 className="font-semibold text-lg">ประวัติการครอบครองและส่งออก</h2><p className="text-sm text-muted-foreground">ดูประวัติในช่วงที่คุณเป็นเจ้าของรถ ส่งออกเฉพาะข้อมูลที่เลือก ไม่ส่งต่อข้อมูลให้บัญชีอื่น</p>
  <label className="block space-y-1 text-sm">เลือกรถและช่วงการครอบครอง<select className="w-full rounded-xl border border-border bg-surface p-3" value={selected} disabled={busy} onChange={e=>{setSelected(e.target.value);setRows(null);setError('');}}><option value="">เลือกช่วงการครอบครอง</option>{periods.map(p=><option key={p.id} value={p.id}>{p.label} · {date(p.startedAt)} – {p.endedAt?date(p.endedAt):'ปัจจุบัน'}</option>)}</select></label>
  {!busy&&!periods.length&&!error&&<p className="text-sm">ยังไม่มีประวัติการครอบครอง</p>}
  <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={includeExpenses} disabled={busy} onChange={e=>{setIncludeExpenses(e.target.checked);setRows(null);}}/>รวมค่าใช้จ่ายส่วนตัวในไฟล์</label>
  <p className="text-xs text-muted-foreground">ไม่รวมทะเบียนรถ เลขตัวถัง ภาพหลักฐาน หรือข้อมูลบัญชี</p>
  <Button type="button" className="w-full" disabled={!selected||busy} onClick={()=>void load({periodId:selected,includeExpenses})}>ดูประวัติ</Button>
  {error&&<p role="alert" className="text-sm text-error">{error}</p>}{busy&&<p role="status">กำลังโหลดประวัติ</p>}
  {rows&&<><p className="text-sm">พบ {rows.length} รายการ{rows.length>20?' (แสดง 20 รายการล่าสุด ส่งออกทั้งหมดได้)':''}</p>{rows.slice(0,20).map(f=><div key={f.kind+':'+f.id} className="rounded-xl border border-border p-3 text-sm"><p className="font-semibold">{kindLabel[f.kind]} · {date(f.when)}</p><p>{f.km!==null?f.km.toLocaleString('th-TH')+' กม.':f.detail}{f.amount!==null?' · '+f.amount+' '+(f.currency??''):''}{f.superseded?' (ถูกแก้ไขแล้ว)':''}</p></div>)}<Button type="button" className="w-full" disabled={busy} onClick={()=>void load({periodId:selected,includeExpenses},true)}>ดาวน์โหลด CSV</Button></>}
 </section>;
}
