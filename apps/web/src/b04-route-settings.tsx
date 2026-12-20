import {useEffect,useRef,useState} from 'react';
type Route={id:string;toleranceMeters:number;coordinates:{latitude:number;longitude:number}[]};
type Read={status:'ready';revision:number;profileId?:string;routes?:Route[];mode?:'routine'|'free';openReview?:{openedAt:string;lastEvidenceAt:string}|null};
const labels:Record<string,string>={within:'ตัวอย่างตำแหน่งอยู่ในแนวเส้นทาง',review:'พบข้อมูลที่ควรตรวจสอบ',unknown:'ข้อมูลไม่พอประเมิน',
 exception:'ตรงกับช่วงยกเว้นที่อนุมัติ',free_mode:'เดินทางอิสระ ไม่ตรวจการออกนอกเส้นทาง'};
export function B04RouteSettings({assignmentId,token}:{assignmentId:string;token:string}){
 const [open,setOpen]=useState(false),[busy,setBusy]=useState(false),[current,setCurrent]=useState<Read|null>(null);
 const [text,setText]=useState(''),[mode,setMode]=useState<'routine'|'free'>('free'),[tolerance,setTolerance]=useState(120);
 const [minutes,setMinutes]=useState(30),[note,setNote]=useState('');
 const pending=useRef<AbortController|null>(null);
 useEffect(()=>()=>pending.current?.abort(),[token,assignmentId]);
 async function request(action:string,body:Record<string,unknown>={}){
  if(pending.current)return;
  const c=new AbortController();pending.current=c;setBusy(true);setNote('');
  const timeout=setTimeout(()=>c.abort(),8000);
  async function call(which:string,value:Record<string,unknown>){
   const r=await fetch('/api/b04/routes',{method:'POST',cache:'no-store',redirect:'error',signal:c.signal,
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({assignmentId,action:which,...value})});
   if(r.status===409)throw new Error('ข้อมูลเปลี่ยนไปแล้ว กรุณาโหลดการตั้งค่าใหม่');
   if(!r.ok)throw new Error('ดำเนินการไม่สำเร็จ กรุณาตรวจข้อมูลและสิทธิ์');
   return await r.json();
  }
  try{
   let message='';
   if(action!=='read'){
    const result=await call(action,body);
    message=action==='evaluate'?(labels[result.finding]??labels.unknown):action==='exception'?'บันทึกช่วงยกเว้นแล้ว':'บันทึกกติกาเส้นทางแล้ว';
   }
   const next=await call('read',{}) as Read;
   if(c.signal.aborted||pending.current!==c)return;
   setCurrent(next);setMode(next.mode??'free');setTolerance(next.routes?.[0]?.toleranceMeters??120);
   setText((next.routes??[]).map(x=>x.coordinates.map(y=>y.latitude+','+y.longitude).join('\n')).join('\n\n'));
   setNote(message);
  }catch(e){if(pending.current===c)setNote(e instanceof Error?e.message:'ดำเนินการไม่สำเร็จ');}
  finally{clearTimeout(timeout);if(pending.current===c){pending.current=null;setBusy(false);}}
 }
 return <section className="rounded-lg border p-3 space-y-2">
  <button type="button" className="text-sm font-medium underline" aria-expanded={open} onClick={()=>{
   if(open){pending.current?.abort();pending.current=null;setBusy(false);setCurrent(null);setNote('');setOpen(false);}
   else {setOpen(true);void request('read');}
  }}>{open?'ซ่อนกติกาเส้นทาง':'ตั้งกติกาเส้นทางและตรวจข้อมูล'}</button>
  {open&&<>
   <p className="text-xs">อ้างอิงตำแหน่งโทรศัพท์เท่านั้น ข้อมูลที่ควรตรวจสอบไม่ใช่ข้อสรุปว่าผู้ขับทำผิด</p>
   <p role="status" className="text-sm">{busy?'กำลังดำเนินการ':note}</p>
   {!current&&!busy&&<button type="button" onClick={()=>void request('read')}>โหลดการตั้งค่าใหม่</button>}
   {current&&<>
    <form className="space-y-2" onSubmit={e=>{
     e.preventDefault();
     const routes=mode==='free'?[]:text.trim().split(/\r?\n[ \t]*\r?\n+/).map((group,i)=>({
      id:'route-'+(i+1),toleranceMeters:tolerance,coordinates:group.split(/\r?\n/).map(line=>{
       const cols=line.split(',').map(s=>s.trim());
       return cols.length===2&&cols.every(s=>/^[+-]?\d+(?:\.\d+)?$/.test(s))?{latitude:Number(cols[0]),longitude:Number(cols[1])}:null;
      })
     }));
     if(mode==='routine'&&(!text.trim()||routes.some(r=>r.coordinates.length<2||r.coordinates.some(p=>!p)))){
      setNote('แต่ละเส้นทางต้องมีอย่างน้อย 2 จุด รูปแบบละติจูด,ลองจิจูด');return;
     }
     void request('configure',{mode,routes,expectedRevision:current.revision});
    }}>
     <label className="block text-sm">รูปแบบการเดินทาง <select value={mode} onChange={e=>setMode(e.target.value==='free'?'free':'routine')} className="rounded border">
      <option value="free">เดินทางอิสระ</option><option value="routine">มีเส้นทางประจำ</option>
     </select></label>
     {mode==='routine'&&<>
      <label className="block text-xs">พิกัดแต่ละจุด (ละติจูด,ลองจิจูด) หนึ่งจุดต่อบรรทัด เว้นบรรทัดเพื่อขึ้นเส้นทางใหม่
       <textarea className="block w-full rounded border" maxLength={4500} rows={4} value={text} onChange={e=>setText(e.target.value)} required/>
      </label>
      <label className="block text-xs">ระยะเผื่อจากแนวเส้นทาง (เมตร) <input className="rounded border" type="number" min={25} max={3000} value={tolerance} onChange={e=>setTolerance(e.target.valueAsNumber)} required/></label>
     </>}
     <button className="rounded border px-2" type="submit" disabled={busy}>บันทึกกติกา</button>
    </form>
    {current.mode==='routine'&&current.profileId&&<div className="space-y-2">
     <label className="text-xs">ยกเว้นเส้นทางปกติ (นาที) <input className="rounded border" type="number" min={1} max={720} value={minutes} onChange={e=>setMinutes(e.target.valueAsNumber)}/></label>
     <button className="rounded border px-2" type="button" disabled={busy||!Number.isInteger(minutes)||minutes<1||minutes>720} onClick={()=>{
      const start=Date.now();void request('exception',{profileId:current.profileId,from:new Date(start).toISOString(),to:new Date(start+minutes*60000).toISOString()});
     }}>เริ่มช่วงยกเว้น</button>
     <button className="rounded border px-2" type="button" disabled={busy} onClick={()=>void request('evaluate')}>ตรวจข้อมูลล่าสุด</button>
     {current.openReview&&<p className="text-sm">มีข้อมูลรอตรวจสอบตั้งแต่ {new Date(current.openReview.openedAt).toLocaleString('th-TH')}</p>}
    </div>}
   </>}
  </>}
 </section>;
}
