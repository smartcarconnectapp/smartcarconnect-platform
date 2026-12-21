import {lazy,Suspense,useEffect,useRef,useState} from 'react';
import type {KnownSource} from './street-location-map';
type Point=[number,number];
type Trip={id:string;startedAt:string;endedAt:string|null};
type DraftReply={route:Point[];revision:number};
const Street=lazy(()=>import('./street-location-map').then(m=>({default:m.StreetLocationMap})));
const when=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
export function OwnerRouteDraft({source,trips,request,onDraft}:{source:KnownSource|null;trips:Trip[];request:(details:Record<string,unknown>,signal:AbortSignal)=>Promise<DraftReply>;onDraft:(route:Point[],revision:number|null)=>void}){
 const [method,setMethod]=useState<'ends'|'trip'>('ends'),[pick,setPick]=useState<number|null>(null);
 const [anchors,setAnchors]=useState<Array<Point|null>>([null,null]),[trip,setTrip]=useState(''),[preview,setPreview]=useState<Point[]>([]);
 const [mapOpen,setMapOpen]=useState(false),[mapReady,setMapReady]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const revision=useRef<number|null>(null);
 const req=useRef<AbortController|null>(null);
 const eligible=trips.filter(t=>t.endedAt!==null);
 useEffect(()=>()=>req.current?.abort(),[]);
 useEffect(()=>{if(mapReady&&preview.length>=2&&revision.current!==null)onDraft(preview,revision.current);},[preview,mapReady]);
 function reset(){
  req.current?.abort();req.current=null;revision.current=null;setBusy(false);setPreview([]);setMessage('');onDraft([],null);
 }
 async function propose(){
  if(busy)return;
  const different=anchors.every(p=>p!==null);
  if(method==='ends'&&!different){setMessage('เลือกต้นทางและปลายทางก่อนครับ');return;}
  if(method==='trip'&&!eligible.some(t=>t.id===trip)){setMessage('เลือกเที่ยวที่จบแล้วก่อนครับ');return;}
  reset();const c=new AbortController();req.current=c;setPick(null);setBusy(true);
  try{
   const r=await request(method==='ends'?{action:'suggest',anchors}:{action:'suggest',tripId:trip},c.signal);
   if(c.signal.aborted)return;
   revision.current=r.revision;setPreview(r.route);setMapOpen(true);
   setMessage(method==='trip'?'แนวนี้คำนวณจากจุดที่บันทึกได้ ไม่ใช่หลักฐานว่ารถผ่านทุกถนน ตรวจแผนที่ก่อนบันทึก':'ตรวจว่าแนวบนแผนที่ตรงกับถนนที่รถใช้ก่อนกดบันทึก');
  }catch(e){if(!c.signal.aborted)setMessage(e instanceof Error?e.message:'ยังเสนอเส้นทางไม่ได้');}
  finally{if(!c.signal.aborted)setBusy(false);}
 }
 function choose(p:Point){
  if(pick===null)return;
  reset();setAnchors(items=>items.map((x,i)=>i===pick?p:x));setPick(pick===0&&!anchors.at(-1)?anchors.length-1:null);
 }
 return <div className="space-y-3">
  <label>วิธีตั้งเส้นทาง <select aria-label="วิธีตั้งเส้นทาง" value={method} onChange={e=>{reset();setPick(null);setMapOpen(false);setMapReady(false);setMethod(e.target.value==='trip'?'trip':'ends');}}>
   <option value="ends">เลือกต้นทาง–ปลายทาง</option><option value="trip">ใช้เที่ยวที่จบแล้วเป็นต้นแบบ</option>
  </select></label>
  {method==='ends'?<>
   <p className="text-sm">แตะเลือกสองจุดบนแผนที่ ระบบจะเสนอเส้นตามถนนให้ตรวจดูก่อน</p>
   <div className="flex flex-wrap gap-2">
   {anchors.map((p,i)=>{
    const label=i===0?'ต้นทาง':i===anchors.length-1?'ปลายทาง':'จุดผ่าน '+i;
    return <span key={i}><button type="button" className="rounded border px-3 py-2" aria-pressed={pick===i} disabled={!source}
     onClick={()=>{setPick(i);setMapOpen(true);}}>{p?'แก้'+label:'เลือก'+label}</button>{p&&<small className="ml-1">เลือกแล้ว</small>}
     {i>0&&i<anchors.length-1&&<button className="ml-2 underline" type="button" aria-label={'ลบ'+label} onClick={()=>{reset();setPick(null);setAnchors(xs=>xs.filter((_x,j)=>j!==i));}}>ลบ</button>}</span>;
   })}
   {anchors[0]&&anchors.at(-1)&&anchors.length<7&&<button type="button" className="underline" onClick={()=>{reset();setAnchors(xs=>[...xs.slice(0,-1),null,xs.at(-1)!]);setPick(anchors.length-1);setMapOpen(true);}}>เพิ่มจุดผ่าน</button>}
   </div>
   {pick!==null&&<p role="status" className="text-sm">แตะตำแหน่งบนแผนที่เพื่อเลือกจุด</p>}
  </>:<>
   {eligible.length?<label>เที่ยวที่จบแล้ว <select aria-label="เที่ยวที่จบแล้ว" value={trip} onChange={e=>{reset();setTrip(e.target.value);}}>
    <option value="">เลือกเที่ยว</option>{eligible.map(t=><option key={t.id} value={t.id}>{when.format(new Date(t.startedAt))}</option>)}
   </select></label>:<p>ยังไม่มีเที่ยวที่จบแล้วและอนุญาตให้ใช้ข้อมูลตำแหน่งในช่วงที่ระบบเก็บไว้</p>}
  </>}
  {mapOpen&&source&&<Suspense fallback={<p>กำลังเปิดแผนที่</p>}>
   <Street point={null} fresh={false} source={source} route={preview} anchors={method==='ends'?anchors.filter((x):x is Point=>x!==null):[]} fitRoute onChoose={method==='ends'&&pick!==null?choose:undefined}
    onReady={()=>setMapReady(true)} onUnavailable={()=>{setMapReady(false);setMessage('โหลดแผนที่ถนนไม่ได้ ยังไม่ควรบันทึกเส้นทางที่ไม่ได้ตรวจ');setPreview([]);onDraft([],null);setMapOpen(false);}}/>
  </Suspense>}
  {!source&&<p className="text-sm">ต้องมีแผนที่ถนนให้ตรวจแนวก่อนบันทึก</p>}
  {message&&<p className="text-sm" role="status">{message}</p>}
  <button type="button" className="rounded border px-3 py-2" disabled={busy||!source||(method==='ends'?anchors.some(x=>!x):!trip)} onClick={()=>void propose()}>
   {busy?'กำลังคำนวณ…':method==='ends'?'เสนอเส้นทางตามถนน':'สร้างแบบร่างจากเที่ยวนี้'}
  </button>
 </div>;
}
