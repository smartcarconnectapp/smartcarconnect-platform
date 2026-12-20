import {useEffect,useRef,useState} from 'react';

type Slice={state:'trip'|'stop'|'unknown';startMs:number;endMs:number;estimatedMeters:number|null;reason:string};
type Point={occurredAtMs:number;latitude:number;longitude:number;accuracyMeters:number};
type History={status:'ready';points:Point[];slices:Slice[];estimatedMeters:number|null;observedMs:number;unknownMs:number;validForMs:number};
const labels={trip:'คาดว่าเดินทาง',stop:'คาดว่าหยุด',unknown:'ข้อมูลไม่พอ'};
const reasons:Record<string,string>={ambiguity:'ข้อมูลจากหลายแหล่งหรือข้อมูลขัดกัน',missing_samples:'ขาดสัญญาณระหว่างทาง',
 quality:'ความแม่นยำไม่พอ',source_or_session_change:'เปลี่ยนโทรศัพท์หรือช่วงทำงาน',implausible:'ตำแหน่งเปลี่ยนผิดปกติ'};
const time=(x:number)=>new Date(x).toLocaleTimeString('th-TH',{hour:'2-digit',minute:'2-digit'});
const localDate=(d:Date)=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');

export function B03History({token,assignmentId}:{token:string;assignmentId:string}) {
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[data,setData]=useState<History|null>(null);
 const [day,setDay]=useState(()=>localDate(new Date())),[cursor,setCursor]=useState(0),[note,setNote]=useState('');
 const request=useRef<AbortController|null>(null),expiry=useRef<ReturnType<typeof setTimeout>|null>(null);
 function clear(){
  request.current?.abort();request.current=null;
  if(expiry.current){clearTimeout(expiry.current);expiry.current=null;}
 }
 useEffect(()=>{
  const hidden=()=>{if(document.hidden){clear();setData(null);setBusy(false);}};
  document.addEventListener('visibilitychange',hidden);
  return ()=>{document.removeEventListener('visibilitychange',hidden);clear();};
 },[token,assignmentId]);
 async function load(){
  clear();setData(null);setCursor(0);setNote('');
  const start=new Date(day+'T00:00:00');
  const next=new Date(start);next.setDate(start.getDate()+1);
  const to=Math.min(Date.now(),next.valueOf(),start.valueOf()+86400000);
  if(!Number.isFinite(to)||to<=start.valueOf()){setNote('เลือกวันที่ที่ผ่านมาหรือวันนี้');return;}
  const c=new AbortController(), started=performance.now();
  request.current=c;setBusy(true);
  const timeout=setTimeout(()=>c.abort(),10000);
  try{
   const res=await fetch('/api/b03/android/history',{method:'POST',cache:'no-store',redirect:'error',signal:c.signal,
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({assignmentId,from:start.toISOString(),to:new Date(to).toISOString()})});
   if(request.current!==c||document.hidden)return;
   if(res.status===422){setNote('ช่วงนี้มีข้อมูลมากเกินไป ยังไม่แสดงผลเพื่อไม่ให้ประวัติขาดหาย');return;}
   if(!res.ok)throw new Error();
   const value=await res.json() as History;
   if(value.status!=='ready'||!Array.isArray(value.points)||!Array.isArray(value.slices)||!Number.isFinite(value.validForMs))throw new Error();
   if(request.current!==c||document.hidden)return;
   const ms=Math.min(60000,value.validForMs)-(performance.now()-started);
   if(ms<=0){setNote('ข้อมูลหมดอายุแล้ว กรุณาโหลดใหม่');return;}
   setData(value);
   expiry.current=setTimeout(()=>{setData(null);setNote('กรุณาโหลดใหม่เพื่อตรวจสิทธิ์และอายุข้อมูล');},ms);
  }catch{if(request.current===c)setNote('เปิดประวัติไม่ได้ ลองใหม่หรือตรวจสิทธิ์บริษัท');}
  finally{clearTimeout(timeout);if(request.current===c){request.current=null;setBusy(false);}}
 }
 const point=data?.points[cursor];
 const first=data?.points[0];
 const east=point&&first?(point.longitude-first.longitude)*Math.cos(first.latitude*Math.PI/180):0;
 const north=point&&first?point.latitude-first.latitude:0;
 const extent=data?.points.reduce((m,p)=>Math.max(m,Math.abs(p.latitude-(first?.latitude??p.latitude)),Math.abs(p.longitude-(first?.longitude??p.longitude))),0)??0;
 const span=Math.max(extent,.0001);
 return <section className="rounded-lg border p-3 space-y-2">
  <button type="button" className="text-sm font-medium underline" aria-expanded={open} onClick={()=>{clear();setData(null);setBusy(false);setNote('');setOpen(v=>!v);}}>
   {open?'ซ่อนประวัติ':'ดูประวัติการเดินทาง'}
  </button>
  {open&&<>
   <p className="text-xs">ข้อมูลประมาณจากโทรศัพท์ ไม่ใช่เลขไมล์ ไม่ยืนยันตำแหน่งรถ และไม่คำนวณระยะในช่วงข้อมูลขาด</p>
   <form className="flex flex-wrap gap-2 items-end" onSubmit={e=>{e.preventDefault();void load();}}>
    <label className="block text-sm">วันที่<input className="block rounded border p-1" type="date" max={localDate(new Date())} value={day} required onChange={e=>{
      clear();setData(null);setBusy(false);setNote('');setDay(e.target.value);
    }}/></label>
    <button className="rounded border px-3 py-1" type="submit" disabled={busy}>โหลดประวัติ</button>
   </form>
   {(busy||note)&&<p className="text-sm" role="status">{busy?'กำลังโหลดประวัติ':note}</p>}
   {data&&<>
    <p className="text-sm">{data.slices.length===0?'ข้อมูลไม่พอแบ่งช่วงเดินทาง':
     data.estimatedMeters===null?'ยังประเมินระยะไม่ได้':'ระยะที่ประเมินได้ '+(data.estimatedMeters/1000).toLocaleString('th-TH',{maximumFractionDigits:2})+' กม.'}
    {data.unknownMs>0&&' · ข้อมูลไม่พอ '+Math.ceil(data.unknownMs/60000)+' นาที'}</p>
    <ol className="max-h-64 overflow-auto divide-y">{data.slices.map(s=><li className="py-1 text-xs" key={s.startMs}>
      {time(s.startMs)} ถึง {time(s.endMs)} · {labels[s.state]}{s.state==='unknown'&&reasons[s.reason]?' ('+reasons[s.reason]+')':''}</li>)}</ol>
    {point&&<figure>
     <svg viewBox="0 0 200 100" className="w-full max-w-xs rounded bg-background" role="img" aria-label="ตำแหน่งสัมพัทธ์ของจุดที่เลือก ไม่มีเส้นทางที่ระบบคาดเดา">
      <path d="M0 25h200M0 50h200M0 75h200M50 0v100M100 0v100M150 0v100" fill="none" stroke="currentColor" opacity=".2"/>
      <circle cx={100+east/span*40} cy={50-north/span*40} r="4" fill="currentColor"/>
     </svg>
     <figcaption className="text-xs">จุดที่ {cursor+1} จาก {data.points.length} · {time(point.occurredAtMs)} · คลาดเคลื่อนประมาณ ±{Math.ceil(point.accuracyMeters)} ม.</figcaption>
     <label className="text-xs">เลือกจุดย้อนหลัง <input type="range" className="align-middle" min={0} max={data.points.length-1} value={cursor} onChange={e=>setCursor(Number(e.target.value))} /></label>
    </figure>}
   </>}
  </>}
 </section>;
}
