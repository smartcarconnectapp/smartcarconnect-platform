import {useEffect,useRef,useState} from 'react';
import type {GarageAccess} from './identity';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
type Offer={id:string;seller:string;sellerStatus:string;variantKey:string;availability:string;observedAt:string};
type Product={id:string;title:string;status:string;revision:number;url:string;variant:string;offers:Offer[]};
type Draft={sellerName:string;sellerReference:string;variantKey:string;reason:string;confirmed:boolean};
const blank:Draft={sellerName:'',sellerReference:'',variantKey:'',reason:'',confirmed:false};
export function SellerOffers({access,productId='',onAffiliate}:{access:GarageAccess;productId?:string;onAffiliate?:(offerId:string)=>void}){
 const [products,setProducts]=useState<Product[]>([]),[selected,setSelected]=useState<Product|null>(null),[draft,setDraft]=useState(blank),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[pending,setPending]=useState<Record<string,unknown>|null>(null);
 const [context,setContext]=useState(productId);
 const lock=useRef(false),sequence=useRef(0),ctrl=useRef<AbortController|null>(null);
 useNavigationGuard(busy||!!pending||!!selected);
 async function call(p:Record<string,unknown>){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');if(p.action!=='list')setPending(p);
  const n=++sequence.current;
  const c=new AbortController();ctrl.current=c;const timer=setTimeout(()=>c.abort(),15000);
  try{
   const r=await fetch('/api/catalog/offers',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(p),cache:'no-store',signal:c.signal});
   const d=await r.json();if(n!==sequence.current||c.signal.aborted)return;
   if(!r.ok){
    if([400,401,403,409].includes(r.status)){setPending(null);if(r.status===401||r.status===403){setProducts([]);setSelected(null);}setMessage(r.status===400?'ตรวจสอบหลักฐาน ชื่อร้าน และตัวเลือกรายการ':r.status===409?'ข้อมูลเปลี่ยนแปลง กรุณาโหลดใหม่':'ไม่ได้รับสิทธิ์');return;}
    throw Error();
   }
   if(d.status!=='ready'||!Array.isArray(d.items))throw Error();
   setProducts(d.items);setPending(null);if(p.action!=='list'){setSelected(null);setDraft(blank);setMessage('บันทึกการตรวจหลักฐานร้านค้า/รายการแล้ว');}
  }catch{if(n===sequence.current){setMessage('ยังยืนยันผลไม่ได้ กรุณาลองคำขอเดิม');if(p.action!=='list')setPending(p);}}
  finally{clearTimeout(timer);if(n===sequence.current){lock.current=false;setBusy(false);}}
 }
 useEffect(()=>{void call({action:'list'});return()=>{sequence.current++;ctrl.current?.abort();lock.current=false;};},[access.accountId]);
 const field=(key:Exclude<keyof Draft,'confirmed'>,label:string)=><label className="block text-sm">{label}<input required className="admin-input mt-1" value={draft[key]} onChange={e=>setDraft({...draft,[key]:e.target.value})}/></label>;
 return <section className="admin-panel space-y-4" aria-label="ตรวจร้านค้าและรายการจำหน่าย">
  <h2 className="text-xl font-bold">ร้านค้าและรายการจำหน่าย</h2><p className="text-sm text-muted-foreground">ตรวจจากรายการจริงที่คัดสรรไว้ การตรวจร้านค้าไม่ใช่การรับรองความเข้ากันได้หรือของแท้ และไม่เปิด Affiliate</p>
  <Button disabled={busy||!!pending} onClick={()=>void call({action:'list'})}>โหลดรายการใหม่</Button>
  {message&&<p role="status">{message}</p>}
  {pending&&<Button disabled={busy} onClick={()=>void call(pending)}>ลองคำขอเดิม</Button>}
  {context&&<div className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-accent p-3 text-sm"><span>{products.find(p=>p.id===context)?.title??'รายการสินค้าที่เลือก — หากไม่พบให้โหลดใหม่'}</span><Button className="admin-secondary" type="button" disabled={busy||!!pending||!!selected} onClick={()=>setContext('')}>ดูสินค้าทั้งหมด</Button></div>}
  {selected?<form className="space-y-3 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();if(!draft.confirmed)return;void call({action:'review',requestId:crypto.randomUUID(),productId:selected.id,expectedRevision:selected.revision,sellerName:draft.sellerName,sellerReference:draft.sellerReference,offerReference:selected.url,variantKey:draft.variantKey,reason:draft.reason,confirmed:true});}}>
   <h3 className="font-semibold">{selected.title}</h3><p className="break-all text-sm">{selected.url}</p><p className="text-sm">ตัวเลือกที่คัดสรร: {selected.variant}</p>
   <a href={selected.url} target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิดรายการจริงเพื่อตรวจ</a>
   {field('sellerName','ชื่อร้านที่ตรวจพบ')}{field('sellerReference','URL หลักฐานร้านค้า')}{field('variantKey','รหัสตัวเลือกจากหลักฐาน (หรือชื่อเฉพาะที่แยกตัวเลือกได้)')}{field('reason','เหตุผลและหลักฐานที่ตรวจแล้ว')}
   <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={draft.confirmed} onChange={e=>setDraft({...draft,confirmed:e.target.checked})}/>ยืนยันว่าตรวจร้าน รายการเดียวกัน ตัวเลือกตรง และพบว่าพร้อมจำหน่ายจริง ณ เวลานี้</label>
   <Button disabled={busy||!!pending||!draft.confirmed}>บันทึกผลตรวจ</Button> <Button type="button" disabled={busy||!!pending} onClick={()=>setSelected(null)}>ยกเลิก</Button>
  </form>:products.filter(p=>!context||p.id===context).length===0?<p>{context?'ไม่พบรายการที่เลือกในข้อมูลที่โหลด':'ยังไม่มีสินค้าคัดสรรที่มี URL รายการ Shopee แบบตรง'}</p>:products.filter(p=>!context||p.id===context).map(p=><article key={p.id} className="space-y-2 rounded-xl border border-border p-3">
   <h3 className="font-semibold">{p.title}</h3><p className="text-sm">{p.variant} · {p.status}</p>
   {p.status!=='RETIRED'&&<Button disabled={busy||!!pending} onClick={()=>{setSelected(p);setDraft(blank);}}>ตรวจร้านค้าและรายการ</Button>}
   {p.offers.map(o=><div key={o.id} className="space-y-2 rounded-lg bg-accent p-3 text-sm"><p>{o.seller} · {o.sellerStatus} · {o.availability}</p><p>ตรวจเมื่อ {new Date(o.observedAt).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})} · ต้องตรวจใหม่ภายใน 7 วัน</p>
    {o.availability==='AVAILABLE'&&o.sellerStatus==='ACTIVE'&&onAffiliate&&<Button type="button" className="admin-secondary" disabled={busy||!!pending} onClick={()=>onAffiliate(o.id)}>จัดทำ Affiliate Link</Button>}{o.availability==='AVAILABLE'&&<Button disabled={busy||!!pending} onClick={()=>{if(window.confirm('ถอนรายการจำหน่ายนี้?'))void call({action:'withdrawOffer',requestId:crypto.randomUUID(),offerId:o.id,expectedObservedAt:o.observedAt});}}>ถอนรายการ</Button>}
    {o.sellerStatus==='ACTIVE'&&<Button disabled={busy||!!pending} onClick={()=>{if(window.confirm('ถอนการรับรองร้านค้านี้ทุกสินค้า?'))void call({action:'withdrawSeller',requestId:crypto.randomUUID(),offerId:o.id,expectedObservedAt:o.observedAt});}}>ถอนการรับรองร้านค้า</Button>}
   </div>)}
  </article>)}
 </section>;
}
