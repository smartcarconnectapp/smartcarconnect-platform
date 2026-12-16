import {useEffect,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import type {ExcelCell} from './analytics-workbook';
type Total={currency:string;amount:string;n:number};
type Car={vid:string;label:string};
type Distance=Car&{pid:string;lo:string;hi:string;km:number;cost_per_km:string|null};
type Report={status:'ready';vehicleId:string;period:string;scope:'vehicle'|'all';from:string;toExclusive:string;totals:Total[];categories:(Total&{code:string;name:string})[];months:(Total&{month:string})[];cars:(Total&Car)[];vehicles:Car[];distance:Distance[];fuel:(Distance&{fuel_type:string;litres:string;km_per_l:string;derived:boolean})[];energy:(Car&{unit:string;energy_type:string;n:number;known:number;quantity:string|null;derived_count:number})[];services:(Car&{n:number})[];serviceCash:(Total&Car)[];economicTco:null;evEfficiency:null};
const today=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit'}).format(new Date());
const money=(v:string)=>{const [a,b='']=v.split('.');return a.replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+b.padEnd(2,'0');};
const day=(v:string)=>new Intl.DateTimeFormat('th-TH',{timeZone:'Asia/Bangkok',dateStyle:'medium',timeStyle:'short'}).format(new Date(v));
// Excel keeps up to 15 significant digits; preserve larger exact decimal values as text.
const excelDecimal=(value:string|null)=>value!=null&&/^-?\d+(?:\.\d+)?$/.test(value)&&value.replace(/[-.]/g,'').replace(/^0+/,'').replace(/0+$/,'').length<=15&&Number.isFinite(Number(value))?Number(value):value;
const scopeLabel=(scope:Report['scope'])=>scope==='vehicle'?'รถคันนี้':'รถทุกคัน';
const periodLabel=(period:string)=>new Intl.DateTimeFormat('th-TH',{timeZone:'Asia/Bangkok',year:'numeric',...(period.length===7?{month:'long' as const}:{})}).format(new Date(period+(period.length===4?'-01-01':'-01')+'T00:00:00+07:00'));
const hasCharging=(d:Report)=>d.energy.some(t=>t.unit.toLowerCase()==='kwh'||t.energy_type==='EV');
// A zero net sum in the covered interval is not proof that spending was zero.
// The current report does not expose the count of expenses within each mileage interval.
const distanceCost=(d:Report,t:Distance):{value:string|null;note:string}=>{
 if(t.cost_per_km===null)return {value:null,note:'ข้อมูลไม่เพียงพอ'};
 if(!d.cars.some(c=>c.vid===t.vid))return {value:null,note:'ยังไม่มีรายการค่าใช้จ่ายที่บันทึก'};
 if(Number(t.cost_per_km)===0)return {value:t.cost_per_km,note:'ยอดจ่ายสุทธิที่บันทึกเป็นศูนย์ อาจยังไม่มีรายการในช่วงเลขไมล์'};
 return {value:t.cost_per_km,note:'เฉพาะยอดจ่ายที่บันทึกในช่วงเลขไมล์'};
};
const card='rounded-2xl border border-border bg-surface p-4 space-y-3 min-w-0';
const input='w-full min-w-0 rounded-xl border border-border bg-surface px-3 py-3';
const fuelNames:Record<string,string>={DIESEL:'ดีเซล',GASOLINE:'เบนซิน',GASOHOL:'แก๊สโซฮอล์',LPG:'LPG',EV:'ไฟฟ้า',UNKNOWN:'ไม่ระบุ'};
export function AnalyticsPanel({access,vehicleId,vehicleName}:{access:GarageAccess;vehicleId:string;vehicleName:string}){
 const [month,setMonth]=useState(today()),[yearMode,setYearMode]=useState(false),[scope,setScope]=useState<'vehicle'|'all'>('vehicle'),[data,setData]=useState<Report|null>(null),[error,setError]=useState(''),[loading,setLoading]=useState(true),[reload,setReload]=useState(0);
 const period=yearMode?month.slice(0,4):month;
 const report=data?.vehicleId===vehicleId&&data.period===period&&data.scope===scope?data:null;
 useEffect(()=>{const controller=new AbortController();let current=true;setData(null);setError('');setLoading(true);
  void (async()=>{try{const r=await fetch('/api/analytics/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list',period,scope}}),cache:'no-store',signal:controller.signal});
   if(!r.ok)throw Error(r.status===401?'เซสชันหมดอายุ':r.status===403?'ไม่มีสิทธิ์อ่านรายงาน':'ไม่สามารถโหลดรายงานได้');
   const d=await r.json() as Report;if(d.status!=='ready'||d.vehicleId!==vehicleId||d.period!==period||d.scope!==scope||!['totals','categories','months','cars','vehicles','distance','fuel','energy','services','serviceCash'].every(k=>Array.isArray(d[k as keyof Report])))throw Error('รายงานไม่สมบูรณ์');
   if(current)setData(d);
  }catch(e){if(current)setError(e instanceof Error?e.message:'ไม่สามารถอ่านรายงาน');}finally{if(current)setLoading(false);}})();
  return()=>{current=false;controller.abort();};
 },[access.accountId,access.token,vehicleId,period,scope,reload]);
 async function exportReport(){if(!report||loading)return;const d=report;const rows:ExcelCell[][]=[
 ['SmartCarConnect | รายงานวิเคราะห์ค่าใช้จ่าย'],
 [d.scope==='all'?'รถทุกคันในโรงรถของคุณ':vehicleName],
 ['ช่วงเวลา',periodLabel(d.period),'ขอบเขต',scopeLabel(d.scope)],
 ['เริ่ม (เวลาไทย)',day(d.from),'ก่อน (ไม่รวม)',day(d.toExclusive)],
 ['รายงานจากข้อมูลที่บันทึกเท่านั้น ไม่ใช่ต้นทุนจริงทั้งหมด • เวลาไทย (UTC+7)'],
 ['รายการ','รถ / หมวด / เดือน','สกุลเงิน / หน่วย','ยอด / ค่า','จำนวน / หมายเหตุ','เริ่ม (เวลาไทย)','สิ้นสุด (เวลาไทย)']];
 if(!d.totals.length)rows.push(['ค่าใช้จ่ายรวม','','','ไม่มีรายการบันทึก',0]);
 for(const t of d.totals)rows.push(['ค่าใช้จ่ายรวม','',t.currency,excelDecimal(t.amount),t.n]);
 for(const t of d.categories)rows.push(['หมวด',t.name,t.currency,excelDecimal(t.amount),t.n]);
 for(const t of d.months)rows.push(['เดือน',periodLabel(t.month),t.currency,excelDecimal(t.amount),t.n]);
 for(const t of d.cars)rows.push(['รถ',t.label,t.currency,excelDecimal(t.amount),t.n]);
 for(const v of d.vehicles)if(!d.cars.some(c=>c.vid===v.vid))rows.push(['รถ',v.label,'','ไม่มีรายการบันทึก',0]);
 for(const t of d.distance){const cost=distanceCost(d,t);rows.push(['ระยะทางช่วงมีเลขไมล์',t.label,'กม.',t.km,'เฉพาะช่วงเลขไมล์จริง',day(t.lo),day(t.hi)]);rows.push(['ค่าใช้จ่ายที่บันทึกต่อ กม.',t.label,'บาท/กม.',excelDecimal(cost.value)??'ข้อมูลไม่เพียงพอ',cost.note,day(t.lo),day(t.hi)]);}
 if(!d.distance.length)rows.push(['ระยะทางช่วงมีเลขไมล์','','','ข้อมูลไม่เพียงพอ']);
 for(const t of d.fuel)rows.push(['เต็มถังถึงเต็มถัง',t.label,'กม./ลิตร',excelDecimal(t.km_per_l),(fuelNames[t.fuel_type]??t.fuel_type)+' · '+(t.derived?'ปริมาณคำนวณ':'ปริมาณบันทึก'),day(t.lo),day(t.hi)]);
 for(const t of d.energy)rows.push(['ปริมาณซื้อ',t.label+' '+(fuelNames[t.energy_type]??t.energy_type),t.unit==='L'?'ลิตร':t.unit,excelDecimal(t.quantity)??'ไม่ระบุ',t.known+'/'+t.n+' รายการมีปริมาณ; คำนวณ '+t.derived_count]);
 for(const t of d.services)rows.push(['จำนวนงานซ่อม',t.label,'ครั้ง',t.n]);
 for(const t of d.serviceCash)rows.push(['ยอดจ่ายเชื่อมงานซ่อม',t.label,t.currency,excelDecimal(t.amount),t.n]);
 if(!d.fuel.length&&!d.energy.length)rows.push(['เชื้อเพลิงและพลังงาน','','','ข้อมูลไม่เพียงพอ']);
 if(!d.services.length)rows.push(['จำนวนงานซ่อม','','','ไม่มีงานซ่อมในช่วงนี้',0]);
 rows.push(['ต้นทุนเชิงเศรษฐกิจ TCO','','','ข้อมูลไม่เพียงพอ']);
 if(hasCharging(d))rows.push(['ประสิทธิภาพรถไฟฟ้า','','กม./kWh','ข้อมูลไม่เพียงพอ','ปริมาณซื้อไฟไม่เท่ากับพลังงานที่รถใช้จริง']);
 try {
  const {createAnalyticsWorkbook}=await import('./analytics-workbook');
  const url=URL.createObjectURL(createAnalyticsWorkbook(rows));
  const link=document.createElement('a');
  link.href=url;
  link.download='smartcarconnect-analytics-'+d.period+'.xlsx';
  link.click();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
 }catch{setError('ไม่สามารถส่งออกรายงาน Excel ได้');}
 }
 return <section aria-label="วิเคราะห์ค่าใช้จ่าย" className="space-y-3">
 <div className={card}><h2 className="text-xl font-bold">วิเคราะห์ค่าใช้จ่าย</h2><p className="text-sm text-muted-foreground">{scope==='all'?'รถทุกคันในโรงรถของคุณ':vehicleName}</p>
 <div className="grid grid-cols-2 gap-2"><label className="text-sm">ขอบเขต<select className={input} value={scope} onChange={e=>setScope(e.target.value as 'vehicle'|'all')}><option value="vehicle">รถคันนี้</option><option value="all">รถทุกคัน</option></select></label>
 <label className="text-sm">รูปแบบ<select className={input} value={yearMode?'year':'month'} onChange={e=>setYearMode(e.target.value==='year')}><option value="month">รายเดือน</option><option value="year">รายปี</option></select></label></div>
 <label className="block text-sm">{yearMode?'เลือกปีจากเดือน':'เลือกเดือน'}<input type="month" className={input} min="1900-01" max="2199-12" value={month} onChange={e=>{if(/^\d{4}-\d{2}$/.test(e.target.value))setMonth(e.target.value);}}/></label>
 <Button type="button" disabled={loading} onClick={()=>setReload(x=>x+1)} className="w-full">อัปเดตรายงาน</Button></div>
 {loading&&<p role="status">กำลังโหลดรายงาน…</p>}{error&&<p role="alert" className="text-sm text-red-700">{error}</p>}
 {report&&!loading&&<>
 <article className={card}><h3 className="font-semibold">ค่าใช้จ่ายรวม</h3>{report.totals.length?report.totals.map(t=><div key={t.currency}><p className="text-2xl font-bold text-action-ink">{money(t.amount)} {t.currency==='THB'?'บาท':t.currency}</p><p className="text-xs text-muted-foreground">{t.n} รายการที่บันทึก</p></div>):<p>ไม่มีรายการค่าใช้จ่ายในช่วงนี้</p>}<p className="text-xs text-muted-foreground">ยอดจ่ายที่บันทึก ไม่ใช่ต้นทุนเชิงเศรษฐกิจทั้งหมด (TCO ยังไม่มีข้อมูลเพียงพอ)</p></article>
 <article className={card}><h3 className="font-semibold">ค่าใช้จ่ายตามหมวด</h3>{report.categories.map(t=><div key={t.currency+t.code} className="flex flex-wrap justify-between gap-2 text-sm"><span>{t.name}</span><strong>{money(t.amount)} {t.currency}</strong></div>)}{!report.categories.length&&<p className="text-sm">ไม่มีข้อมูล</p>}</article>
 <article className={card}><h3 className="font-semibold">แนวโน้มรายเดือน</h3>{report.months.map(t=><div key={t.month+t.currency} className="space-y-1"><div className="flex flex-wrap justify-between gap-2 text-sm"><span>{periodLabel(t.month)}</span><strong>{money(t.amount)} {t.currency}</strong></div><div className="h-2 rounded-full bg-accent"><div className="h-2 rounded-full bg-action" style={{width:Math.max(0,Math.min(100,Number(t.amount)/Math.max(...report.months.filter(x=>x.currency===t.currency).map(x=>Number(x.amount)),1)*100))+'%'}}/></div></div>)}{!report.months.length&&<p className="text-sm">ไม่มีข้อมูล</p>}</article>
 <article className={card}><h3 className="font-semibold">{scope==='all'?'เปรียบเทียบรถแต่ละคัน':'ค่าใช้จ่ายของรถคันนี้'}</h3>{report.vehicles.map(v=><div key={v.vid} className="border-b border-border pb-2"><p className="font-medium break-words">{v.label}</p>{report.cars.filter(t=>t.vid===v.vid).map(t=><p key={t.currency} className="text-sm">{money(t.amount)} {t.currency}</p>)}{!report.cars.some(t=>t.vid===v.vid)&&<p className="text-sm">ไม่มีรายการจ่าย</p>}</div>)}</article>
 <article className={card}><h3 className="font-semibold">ระยะทางและค่าใช้จ่ายต่อกิโลเมตร</h3>{report.distance.map(t=>{const cost=distanceCost(report,t);return <div key={t.pid} className="border-b border-border pb-2"><p>{t.label} · {t.km.toLocaleString('th-TH')} กม.</p><p className="text-sm">{cost.value===null?cost.note:money(cost.value)+' บาท/กม. (ที่บันทึก)'}</p>{cost.value!==null&&<p className="text-xs text-muted-foreground">{cost.note}</p>}<p className="text-xs text-muted-foreground">{day(t.lo)} – {day(t.hi)} (เฉพาะช่วงเลขไมล์จริงที่บันทึก)</p></div>})}{!report.distance.length&&<p className="text-sm">ข้อมูลเลขไมล์จริงไม่เพียงพอ หรือมีการรีเซ็ต/ขัดแย้ง</p>}</article>
 <article className={card}><h3 className="font-semibold">เชื้อเพลิงและพลังงาน</h3>{report.fuel.map(t=><div key={t.pid}><p>{t.label} · {t.km_per_l} กม./ลิตร</p><p className="text-sm">{fuelNames[t.fuel_type]??t.fuel_type} · {t.derived?'มีปริมาณคำนวณจากราคา':'ปริมาณบันทึก'} · เต็มถังถึงเต็มถัง</p><p className="text-xs text-muted-foreground">{day(t.lo)} – {day(t.hi)}</p></div>)}{!report.fuel.length&&<p className="text-sm">ข้อมูลประสิทธิภาพเต็มถังถึงเต็มถังไม่เพียงพอ</p>}{report.energy.map(t=><p className="text-sm" key={t.vid+t.unit+t.energy_type}>{t.label} · {fuelNames[t.energy_type]??t.energy_type}: {t.quantity??'ไม่ระบุ'} {t.unit} ({t.known}/{t.n} รายการมีปริมาณ; คำนวณ {t.derived_count})</p>)}{hasCharging(report)&&<p className="text-xs text-muted-foreground">ปริมาณซื้อไฟไม่เท่ากับพลังงานที่รถใช้จริง จึงยังไม่แสดง กม./kWh</p>}</article>
 <article className={card}><h3 className="font-semibold">ซ่อมบำรุง</h3>{report.services.map(t=><p className="text-sm" key={t.vid}>{t.label} · งานซ่อม {t.n} ครั้ง</p>)}{report.serviceCash.map(t=><p className="text-sm" key={t.vid+t.currency}>{t.label} · ยอดจ่ายที่เชื่อมงานซ่อม {money(t.amount)} {t.currency}</p>)}{!report.services.length&&<p className="text-sm">ไม่มีงานซ่อมในช่วงนี้</p>}<p className="text-xs text-muted-foreground">ยอดจ่ายเชื่อมงานซ่อมเป็นส่วนหนึ่งของค่าใช้จ่ายรวม ไม่บวกซ้ำ</p></article>
 <Button onClick={()=>void exportReport()} className="w-full">ดาวน์โหลด Excel (.xlsx)</Button>
 </>}
 </section>;
}
