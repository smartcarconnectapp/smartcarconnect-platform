import {useEffect,useState} from 'react';
type Answer={status:'ready';validForMs:number;operational:string;source:string|null;
 cost:'unknown'|'cash_only'|'comparable';attention:{topic:string;state:string;observedAtMs:number}[];pendingRoute:boolean};
const titles:Record<string,string>={attention:'มีเรื่องที่ควรตรวจสอบ',intentionally_inactive:'ผู้ขับกดหยุดติดตามแล้ว',
 recent_operational_evidence:'มีข้อมูลล่าสุดตามเงื่อนไขที่ตรวจได้',unknown:'ข้อมูลยังไม่พอสรุป'};
const names:Record<string,string>={route_review:'เส้นทาง',maintenance:'การซ่อมบำรุง',cost_review:'ต้นทุน',coverage:'ความต่อเนื่องของข้อมูล'};
export function B07OwnerAnswer({assignmentId,token}:{assignmentId:string;token:string}){
 const [opened,setOpened]=useState(false),[reload,setReload]=useState(0);
 const [answer,setAnswer]=useState<Answer|null>(null),[note,setNote]=useState('');
 useEffect(()=>{
  if(!opened)return;
  let c:AbortController|undefined,expiry:ReturnType<typeof setTimeout>|undefined,requestTimeout:ReturnType<typeof setTimeout>|undefined,disposed=false;
  function reset(){c?.abort();c=undefined;if(expiry)clearTimeout(expiry);if(requestTimeout)clearTimeout(requestTimeout);}
  async function load(){
   if(disposed||document.hidden)return;reset();setAnswer(null);setNote('กำลังโหลดสรุป');
   const req=new AbortController(),start=performance.now();c=req;
   requestTimeout=setTimeout(()=>req.abort(),8000);
   try {
    const res=await fetch('/api/b07/owner-answer',{method:'POST',cache:'no-store',redirect:'error',signal:req.signal,
     headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({assignmentId})});
    if(!res.ok)throw new Error();
    const r=await res.json() as Answer;
    if(disposed||document.hidden||c!==req)return;
    if(r.status!=='ready'||!Object.hasOwn(titles,r.operational)||!Array.isArray(r.attention)||!Number.isFinite(r.validForMs))throw new Error();
    const ms=Math.min(30000,r.validForMs)-(performance.now()-start);
    if(ms<=0){setNote('ข้อมูลหมดอายุ กรุณาโหลดใหม่');return;}
    setAnswer(r);setNote('');
    expiry=setTimeout(()=>{setAnswer(null);setNote('กรุณาโหลดใหม่เพื่อตรวจสถานะล่าสุด');},ms);
   }catch{if(!disposed&&c===req)setNote('ยังเปิดสรุปไม่ได้ กรุณาลองใหม่');}
   finally{if(c===req&&requestTimeout)clearTimeout(requestTimeout);}
  }
  function visibility(){reset();setAnswer(null);setNote('');if(!document.hidden)void load();}
  document.addEventListener('visibilitychange',visibility);void load();
  return ()=>{disposed=true;reset();document.removeEventListener('visibilitychange',visibility);};
 },[opened,reload,assignmentId,token]);
 const routeReview=answer?.attention.some(x=>x.topic==='route_review')??false;
 return <section className="rounded-lg border p-3 space-y-2">
  <button type="button" aria-expanded={opened} className="text-sm font-medium underline" onClick={()=>{setAnswer(null);setNote('');setOpened(x=>!x);}}>
   {opened?'ซ่อนสรุปการใช้รถ':'ดูสรุปการใช้รถ'}
  </button>
  {opened&&<>
   <div className="text-sm" role="status">{answer?titles[answer.operational]:note}</div>
   {answer&&<>
    {answer.source==='phone_only'&&<p className="text-xs">เป็นข้อมูลโทรศัพท์ ไม่ได้ยืนยันพิกัดของตัวรถ</p>}
    {answer.attention.length>0&&<ul className="space-y-1 text-xs">{answer.attention.map((x,index)=><li key={x.topic+':'+x.observedAtMs+':'+index}>
     {names[x.topic]??'ข้อมูลประกอบ'} · {x.state==='awaiting_context'?'รอคำชี้แจง':'รอตรวจสอบ'} · {new Date(x.observedAtMs).toLocaleString('th-TH')}</li>)}</ul>}
    {answer.pendingRoute&&!routeReview&&<p className="text-xs">ข้อมูลโทรศัพท์อยู่นอกแนวที่ตั้งไว้ ควรตรวจข้อมูลและบริบทก่อนสรุป</p>}
    <p className="text-xs">{answer.cost==='comparable'?'มีค่าใช้จ่ายและระยะทางที่เทียบได้ในช่วงเดียวกัน':answer.cost==='cash_only'?'มีค่าใช้จ่าย แต่ระยะทางยังไม่พอเทียบ':'ยังไม่มีข้อมูลต้นทุนที่ยืนยันได้ในช่วงนี้'}</p>
    <nav className="flex flex-wrap gap-3 text-xs">
     <a className="underline" href={'#scc-visibility-'+assignmentId}>ดูหลักฐานจากโทรศัพท์</a>
     {routeReview&&<a className="underline" href={'#scc-review-'+assignmentId}>ดูคำชี้แจงและตรวจสอบ</a>}
     {answer.pendingRoute&&<a className="underline" href={'#scc-routes-'+assignmentId}>ดูกติกาเส้นทาง</a>}
     {answer.cost!=='unknown'&&<a className="underline" href={'#scc-cost-'+assignmentId}>ดูรายงานต้นทุน</a>}
    </nav>
   </>}
   <button className="rounded border px-2 text-xs" type="button" onClick={()=>{setAnswer(null);setReload(x=>x+1);}}>โหลดสถานะล่าสุด</button>
  </>}
 </section>;
}
