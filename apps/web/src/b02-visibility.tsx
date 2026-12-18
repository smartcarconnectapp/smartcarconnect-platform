import {useEffect,useState} from 'react';

const stateLabel={
 current:'ได้รับตำแหน่งตามรอบ',stale:'ตำแหน่งล่าสุดไม่อัปเดต',no_recent_signal:'ไม่ได้รับตำแหน่งตามรอบ',
 unknown:'ยังยืนยันตำแหน่งไม่ได้',inactive:'ไม่ได้ติดตามในขณะนี้',ambiguous:'มีหลายแหล่งสัญญาณ ยังยืนยันตำแหน่งไม่ได้',
} as const;
type Point={latitude:number;longitude:number;accuracyMeters:number;occurredAt:string;receivedAt:string};
type Snapshot={state:keyof typeof stateLabel;motion:string;lastSeen?:Point;ageSeconds?:number;freshnessLimitSeconds?:number};

function parsed(v:unknown):Snapshot|null {
 if(!v||typeof v!=='object')return null;
 const r=v as Snapshot&{status?:string};
 if(r.status!=='ready'||!Object.hasOwn(stateLabel,r.state))return null;
 const p=r.lastSeen;
 if(p&&(!['current','stale','no_recent_signal'].includes(r.state)||!Number.isFinite(p.latitude)||Math.abs(p.latitude)>90||
  !Number.isFinite(p.longitude)||Math.abs(p.longitude)>180||!Number.isFinite(p.accuracyMeters)||p.accuracyMeters<=0||
  !Number.isFinite(Date.parse(p.occurredAt))||!Number.isFinite(Date.parse(p.receivedAt))))return null;
 return r;
}

export function B02Visibility({assignmentId,token}:{assignmentId:string;token:string}) {
 const [snap,setSnap]=useState<Snapshot|null>(null);
 const [failed,setFailed]=useState(false);
 const [opened,setOpened]=useState(false);
 useEffect(()=>{
  if(!opened)return;
  let timer:ReturnType<typeof setTimeout>|undefined, expiry:ReturnType<typeof setTimeout>|undefined;
  let current:AbortController|undefined, stopped=false;
  function clear(){
   if(timer)clearTimeout(timer);
   if(expiry)clearTimeout(expiry);
   current?.abort(); current=undefined;
  }
  async function refresh(){
   if(stopped||document.hidden||current)return;
   const c=new AbortController();current=c;
   const started=performance.now();
   const timeout=setTimeout(()=>c.abort(),8000);
   try {
    const res=await fetch('/api/b02/android/visibility',{method:'POST',cache:'no-store',redirect:'error',
     headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},signal:c.signal,
     body:JSON.stringify({assignmentId})});
    const value=res.ok?parsed(await res.json()):null;
    if(stopped||document.hidden||current!==c)return;
    setSnap(value);setFailed(!value);
    if(expiry)clearTimeout(expiry);
    if(value?.state==='current'){
     const delay=Math.max(0,1000*((value.freshnessLimitSeconds??0)-(value.ageSeconds??0))-(performance.now()-started));
     expiry=setTimeout(()=>setSnap(prev=>prev===value?{...prev,state:'stale',motion:'unknown'}:prev),delay);
    }
   }catch{
    if(!stopped&&current===c){setSnap(null);setFailed(true);}
   }finally{
    clearTimeout(timeout);
    if(!stopped&&!document.hidden&&current===c){current=undefined;timer=setTimeout(()=>void refresh(),30000);}
   }
  }
  function visibility(){
   clear();setSnap(null);setFailed(false);
   if(!document.hidden)void refresh();
  }
  document.addEventListener('visibilitychange',visibility);void refresh();
  return ()=>{stopped=true;clear();document.removeEventListener('visibilitychange',visibility);};
 },[opened,assignmentId,token]);
 const p=snap?.lastSeen;
 const motion=snap?.motion==='estimated_moving'?'คาดว่าโทรศัพท์เคลื่อนที่':snap?.motion==='estimated_stationary'?'คาดว่าโทรศัพท์อยู่กับที่':null;
 // No external tile or analytics request receives a location. This first plot is not a street map.
 return <section className="rounded-lg border p-3 space-y-2">
  <button type="button" aria-expanded={opened} className="text-sm font-medium underline" onClick={()=>{
   setSnap(null);setFailed(false);setOpened(v=>!v);
  }}>{opened?'ซ่อนตำแหน่ง':'ดูตำแหน่งจากโทรศัพท์'}</button>
  {opened&&<>
   <p className="text-sm" role="status">{failed?'ดูตำแหน่งไม่ได้ในขณะนี้':snap?stateLabel[snap.state]:'กำลังตรวจสอบสัญญาณ'}</p>
   <p className="text-xs">เป็นตำแหน่งจากโทรศัพท์ ไม่ใช่ตำแหน่งรถที่ยืนยันแล้ว</p>
   {motion&&snap?.state==='current'&&<p className="text-xs">{motion}</p>}
   {p&&<figure className="space-y-1">
    <svg viewBox="0 0 200 100" className="w-full max-w-xs rounded bg-background" role="img" aria-label="ผังจุดที่รายงานและวงความคลาดเคลื่อน ไม่ใช่แผนที่ถนน">
     <path d="M0 25h200M0 50h200M0 75h200M50 0v100M100 0v100M150 0v100" fill="none" stroke="currentColor" opacity=".2"/>
     <circle cx="100" cy="50" r="30" fill="none" stroke="currentColor" strokeDasharray="3 2"/>
     <circle cx="100" cy="50" r="4" fill="currentColor"/>
    </svg>
    <figcaption className="text-xs">พิกัด {p.latitude.toFixed(6)}, {p.longitude.toFixed(6)} · คลาดเคลื่อนประมาณ ±{Math.ceil(p.accuracyMeters)} ม.<br/>
    เวลาระบุตำแหน่ง {new Date(p.occurredAt).toLocaleString('th-TH')} · รับข้อมูล {new Date(p.receivedAt).toLocaleString('th-TH')}</figcaption>
   </figure>}
  </>}
 </section>;
}
