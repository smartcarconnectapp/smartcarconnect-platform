import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
const categories=[['ENGINE_OIL','น้ำมันเครื่อง'],['OIL_FILTER','ไส้กรองน้ำมันเครื่อง'],['DRAIN_WASHER','แหวนรองน็อตถ่ายน้ำมัน'],['AIR_FILTER','ไส้กรองอากาศ'],['CABIN_FILTER','ไส้กรองแอร์'],['FUEL_FILTER','ไส้กรองเชื้อเพลิง'],['TRANSMISSION_FLUID','น้ำมันเกียร์'],['DIFFERENTIAL_FLUID','น้ำมันเฟืองท้าย'],['COOLANT','น้ำยาหล่อเย็น'],['BATTERY','แบตเตอรี่'],['WIPER','ใบปัดน้ำฝน'],['BRAKE_PAD','ผ้าเบรก']];
type Result={status:'ready';releaseReady:boolean;variantKnown:boolean;items:{id:string;title:string;seller:string;variant:string;url:string;observedAt:string}[]};
export function CuratedOffers({access,vehicleId,initialCategory='ENGINE_OIL'}:{access:GarageAccess;vehicleId:string;initialCategory?:string}){
 const [category,setCategory]=useState(categories.some(([code])=>code===initialCategory)?initialCategory:'ENGINE_OIL'),[data,setData]=useState<Result|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const ctrl=useRef<AbortController|null>(null);
 useEffect(()=>()=>ctrl.current?.abort(),[access.accountId,vehicleId]);
 async function search(){
  ctrl.current?.abort();const c=new AbortController();ctrl.current=c;setBusy(true);setData(null);setMessage('');
  const timer=setTimeout(()=>c.abort(),15000);
  try{const r=await fetch('/api/catalog/offers',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action:'pull',vehicleId,category}),cache:'no-store',signal:c.signal});const d=await r.json();if(c.signal.aborted)return;if(!r.ok||d.status!=='ready'||!Array.isArray(d.items))throw Error();setData(d);}
  catch{if(ctrl.current===c)setMessage('ยังค้นหาไม่ได้ กรุณาลองอีกครั้ง');}
  finally{clearTimeout(timer);if(ctrl.current===c)setBusy(false);}
 }
 return <section className="space-y-3 rounded-2xl border border-border bg-surface p-4"><h2 className="text-lg font-bold">สินค้าและอะไหล่สำหรับรถ</h2><p className="text-sm text-muted-foreground">เลือกหมวดที่ต้องการ ระบบจะแสดงเฉพาะรายการที่มีหลักฐานตรงรุ่นและร้านค้าที่ผ่านการตรวจ ไม่ใช่การรับประกันสินค้า</p>
  <label className="block text-sm">หมวดสินค้า<select className="w-full rounded-xl border border-border p-3" value={category} disabled={busy} onChange={e=>{setCategory(e.target.value);setData(null);}}>{categories.map(([code,name])=><option key={code} value={code}>{name}</option>)}</select></label>
  <Button disabled={busy} onClick={()=>void search()}>ค้นหาสินค้าสำหรับรถคันนี้</Button>
  {message&&<p role="status">{message}</p>}
  {data&&(!data.releaseReady?<p role="status">ยังไม่เปิดรายการแนะนำจนกว่าการตรวจหลักฐานรถและสินค้าจริงจะครบ</p>:!data.variantKnown?<p role="status">ยังไม่มีข้อมูลรุ่นย่อยที่ยืนยันได้ จึงไม่แนะนำสินค้า</p>:!data.items.length?<p role="status">ยังไม่มีรายการที่ผ่านหลักฐานและยังพร้อมจำหน่าย</p>:data.items.map(i=><article key={i.id} className="space-y-2 rounded-xl border border-border p-3"><h3 className="font-semibold">{i.title}</h3><p>{i.variant} · {i.seller}</p><p className="text-xs">ตรวจรายการเมื่อ {new Date(i.observedAt).toLocaleDateString('th-TH')}</p><a href={i.url} target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิดรายการต้นฉบับ</a></article>))}
 </section>;
}
