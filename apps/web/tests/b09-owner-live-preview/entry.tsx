import { useEffect, useState } from 'react';
import {createRoot} from 'react-dom/client';
import {B09OwnerLiveMap} from '../../src/b09-owner-live-map';
import {type LocationPoint} from '../../src/b09-location-model';
import '../../src/style.css';

type Scenario = 'live'|'waiting'|'stale'|'stopped'|'driver';
const labels: Record<Scenario,string>={live:'กำลังรับพิกัด',waiting:'รอพิกัด',stale:'พิกัดขาดช่วง',stopped:'หยุดแชร์',driver:'มุมมองคนขับ'};
const route=[[100.48,13.74],[100.62,13.82],[100.76,13.92],[100.69,13.86],[100.54,13.79]] as const;
const th=new Intl.DateTimeFormat('th-TH',{timeStyle:'medium',timeZone:'Asia/Bangkok'});
function sample(i:number, age=0): LocationPoint {
 const [longitude,latitude]=route[i%route.length];
 return {latitude,longitude,accuracyMeters:18,occurredAt:new Date(Date.now()-age).toISOString()};
}
function Demo(){
 const [scenario,setScenario]=useState<Scenario>('live');
 const [area,setArea]=useState<'personal'|'company'>('personal');
 const [point, setPoint]=useState(()=>sample(0));
 useEffect(()=>{
  if(scenario!=='live')return;
  let i=0;
  const timer=window.setInterval(()=>setPoint(sample(++i)),5000);
  return ()=>window.clearInterval(timer);
 },[scenario,area]);
 function choose(s:Scenario){
  if(s==='live'||s==='stale')setPoint(sample(0,s==='stale'?8*60_000:0));
  setScenario(s);
 }
 const showing=scenario==='live'||scenario==='stale';
 const button='min-h-11 rounded-lg border border-border px-3 py-2 text-sm font-semibold aria-pressed:bg-emerald-100 aria-pressed:text-emerald-950';
 return <main className="mx-auto max-w-2xl space-y-5 px-4 py-6">
  <p className="text-xs font-bold uppercase tracking-wider text-emerald-700">SmartCarConnect · Staging</p>
  <h1 className="text-2xl font-bold">แผนที่ตำแหน่งรถ</h1>
  <p className="rounded-lg bg-amber-50 px-3 py-2 text-sm text-amber-950">พิกัดจำลองเท่านั้น ไม่ใช้ GPS ของเครื่องนี้ ตัวอย่างเลื่อนหมุดทุก 5 วินาทีเพื่อให้เห็นการอัปเดต ส่วนระบบจริงตั้งรอบส่งประมาณ 5 นาที</p>
  <div className="flex flex-wrap gap-2" aria-label="ประเภทรถ">
   <button type="button" className={button} aria-pressed={area==='personal'} onClick={()=>{setArea('personal');choose('live');}}>รถส่วนตัว</button>
   <button type="button" className={button} aria-pressed={area==='company'} onClick={()=>{setArea('company');choose('live');}}>รถบริษัท</button>
  </div>
  <section aria-label="สถานะตำแหน่งรถ" className="space-y-4 rounded-2xl border border-border bg-surface p-4">
   <h2 className="text-lg font-semibold">{area==='personal'?'รถส่วนตัวทดสอบ':'รถบริษัททดสอบ'}</h2>
   <div className="flex flex-wrap gap-2" aria-label="สถานการณ์จำลอง">
    {(Object.keys(labels) as Scenario[]).map(s=><button key={s} type="button" className={button} aria-pressed={scenario===s} onClick={()=>choose(s)}>{labels[s]}</button>)}
   </div>
   {showing?<><B09OwnerLiveMap point={point} fresh={scenario==='live'}/>
    <p className="text-sm">เวลาของพิกัด: <time dateTime={point.occurredAt}>{th.format(new Date(point.occurredAt))} น.</time> · ความแม่นยำประมาณ {point.accuracyMeters} ม.</p></>:
    <p role="status" className="rounded-lg bg-accent px-3 py-3 text-sm font-medium">{scenario==='waiting'?'เปิดแชร์แล้ว รอตำแหน่งจากโทรศัพท์':scenario==='stopped'?'หยุดแชร์ตำแหน่งแล้ว':'คนขับดูสถานะการแชร์ได้ แต่ไม่เห็นแผนที่หรือพิกัด'}</p>}
  </section>
 </main>;
}
createRoot(document.getElementById('root')!).render(<Demo/>);
