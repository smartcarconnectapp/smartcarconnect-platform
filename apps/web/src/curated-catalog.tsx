import {useEffect,useState,useRef} from 'react';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
type Fields={title:string;category:string;listingUrl:string;listingVariant:string;imageUrl:string;fitmentNote:string;sourceReference:string;rightsNote:string};
type ReviewFields={manufacturer:string;partIdentity:string;make:string;model:string;engine:string;variant:string;yearFrom:string;yearTo:string;transmission:string;drivetrain:string;variantReference:string;fitmentReference:string;reviewReason:string;specCode:string;viscosity:string;standard:string;requirementReference:string;specReference:string;quantity:string};
const reviewLabels:Record<keyof ReviewFields,string>={manufacturer:'ผู้ผลิตจริง',partIdentity:'รหัสหรือชื่อเฉพาะสินค้าที่แยกตัวเลือกได้ (ไม่บังคับ OEM)',make:'ยี่ห้อรถ',model:'รุ่นรถ',engine:'รหัสเครื่องยนต์',variant:'รหัสรุ่นย่อยตามหลักฐาน',yearFrom:'ปีเริ่มต้น ค.ศ.',yearTo:'ปีสุดท้าย ค.ศ.',transmission:'เกียร์ตามหลักฐาน',drivetrain:'ระบบขับเคลื่อนตามหลักฐาน',variantReference:'URL หลักฐานรุ่นรถไทย',fitmentReference:'URL หลักฐานความเข้ากันได้',reviewReason:'เหตุผลการตรวจรับและสิทธิ์ใช้หลักฐาน',specCode:'รหัสสเปก',viscosity:'ความหนืด (ถ้ามี)',standard:'มาตรฐานน้ำมัน',requirementReference:'URL ข้อกำหนดน้ำมันของรถ',specReference:'URL หลักฐานสเปกสินค้าจริง',quantity:'ปริมาณลิตร (ว่างหากไม่ทราบ)'};
const reviewEmpty=Object.fromEntries(Object.keys(reviewLabels).map(k=>[k,''])) as ReviewFields;
const fluidKeys=['specCode','viscosity','standard','requirementReference','specReference','quantity'];
const isFluid=(category:string)=>['ENGINE_OIL','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','COOLANT'].includes(category);
type Item=Fields&{id:string;revision:number;status:'DRAFT'|'ACTIVE'|'RETIRED';evidenceStatus:string};
type Result={status:'ready';items:Item[];categories:{code:string;name:string}[];truncated:boolean};
const empty:Fields={title:'',category:'',listingUrl:'',listingVariant:'',imageUrl:'',fitmentNote:'',sourceReference:'',rightsNote:''};
const labels:Record<keyof Fields,string>={title:'ชื่อสินค้า',category:'หมวดสินค้า',listingUrl:'URL รายการจำหน่ายจริง',listingVariant:'ตัวเลือกสินค้า (หรือไม่มีตัวเลือก)',imageUrl:'URL รูปภาพที่ได้รับอนุญาต (ไม่บังคับ)',fitmentNote:'รถ/รุ่นปี/สเปกที่ต้องตรวจสอบ',sourceReference:'URL หลักฐานอ้างอิง',rightsNote:'ที่มาและสิทธิ์การใช้ข้อมูล/รูปภาพ'};
export function CuratedCatalog({access}:{access:GarageAccess}){
 const [data,setData]=useState<Result|null>(null),[open,setOpen]=useState(false),[form,setForm]=useState<{item:Item|null;fields:Fields}|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[pending,setPending]=useState<Record<string,unknown>|null>(null);
 const [review,setReview]=useState<{item:Item;fields:ReviewFields;confirmed:boolean}|null>(null),[reject,setReject]=useState<{item:Item;reason:string}|null>(null),[reload,setReload]=useState(0);
 const lock=useRef(false);
 const pendingKey='scc-curated-pending-v1:'+access.accountId;
 const clearPending=()=>{try{sessionStorage.removeItem(pendingKey);}catch{}setPending(null);};
 useNavigationGuard(busy||!!form||!!pending||!!review||!!reject);
 useEffect(()=>{let current=true;const ctrl=new AbortController();setData(null);
  try{const saved=JSON.parse(sessionStorage.getItem(pendingKey)??'null');if(saved&&typeof saved.requestId==='string'){setPending(saved);setOpen(true);}}catch{}
  void fetch('/api/catalog/curated',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action:'list'}),cache:'no-store',signal:ctrl.signal}).then(async r=>{if(!r.ok)return;const d=await r.json();if(current&&d.status==='ready'&&Array.isArray(d.items)&&Array.isArray(d.categories))setData(d);}).catch(()=>{});
  return()=>{current=false;ctrl.abort();};
 },[access.token,pendingKey,reload]);
 async function submit(payload:Record<string,unknown>){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');setPending(payload);try{sessionStorage.setItem(pendingKey,JSON.stringify(payload));}catch{}
  try{const r=await fetch('/api/catalog/curated',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store'});
   if(r.status===401||r.status===403){setData(null);setMessage('สิทธิ์ไม่พร้อม กรุณาตรวจสอบบัญชีเดิม');return;}
   if(r.status===409||r.status===400){setMessage(r.status===409?'ข้อมูลเปลี่ยนแล้ว กรุณาโหลดรายการใหม่':'ตรวจสอบข้อมูลและ URL หลักฐาน');clearPending();return;}
   if(!r.ok)throw Error();const d=await r.json();if(d.status!=='ready'||!Array.isArray(d.items))throw Error();setData(d);setForm(null);setReview(null);setReject(null);clearPending();setMessage('บันทึกเรียบร้อย');
  }catch{setMessage('ยังยืนยันผลไม่ได้ กรุณาตรวจสอบรายการเดิมด้วยปุ่มลองอีกครั้ง');}
  finally{lock.current=false;setBusy(false);}
 }
 if(!data)return null;
 if(!open)return <Button className="w-full" onClick={()=>setOpen(true)}>คลังสินค้าคัดสรร</Button>;
 const fields=(i:Item):Fields=>({title:i.title,category:i.category,listingUrl:i.listingUrl,listingVariant:i.listingVariant,imageUrl:i.imageUrl,fitmentNote:i.fitmentNote,sourceReference:i.sourceReference,rightsNote:i.rightsNote});
 return <section aria-label="คลังสินค้าคัดสรร" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
 <h2 className="text-xl font-bold">คลังสินค้าคัดสรร</h2><p className="text-sm text-muted-foreground">บันทึกรายการที่เลือกเอง ยังไม่แนะนำสินค้าแก่ผู้ใช้จนกว่าหลักฐานและร้านค้าจะผ่านการตรวจสอบ</p>
 {message&&<p role="status" className="text-sm">{message}</p>}{!pending&&<Button onClick={()=>{setForm(null);setReview(null);setReject(null);setReload(x=>x+1);}} disabled={busy}>โหลดรายการใหม่</Button>}{pending&&<Button disabled={busy} onClick={()=>void submit(pending)}>ลองอีกครั้งด้วยรายการเดิม</Button>}
 {!form&&!review&&!reject&&!pending&&<Button disabled={busy} onClick={()=>setForm({item:null,fields:{...empty,category:data.categories[0]?.code??''}})}>เพิ่มสินค้า</Button>}
 {form&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(pending)return;const p=form.item?{action:'edit',requestId:crypto.randomUUID(),productId:form.item.id,expectedRevision:form.item.revision,...form.fields}:{action:'create',requestId:crypto.randomUUID(),...form.fields};void submit(p);}}>
 {(Object.keys(labels) as (keyof Fields)[]).map(k=><label key={k} className="block text-sm font-medium">{labels[k]}{k==='category'?<select className="mt-1 w-full rounded-xl border border-border p-2" value={form.fields[k]} disabled={busy||!!pending} onChange={e=>setForm({...form,fields:{...form.fields,[k]:e.target.value}})}>{data.categories.map(c=><option key={c.code} value={c.code}>{c.name}</option>)}</select>:<input className="mt-1 w-full rounded-xl border border-border p-2" required={k!=='imageUrl'} maxLength={k==='fitmentNote'?1000:k==='rightsNote'?500:k==='title'||k==='listingVariant'?200:2048} type={k==='listingUrl'||k==='imageUrl'||k==='sourceReference'?'url':'text'} disabled={busy||!!pending} value={form.fields[k]} onChange={e=>setForm({...form,fields:{...form.fields,[k]:e.target.value}})}/>}</label>)}
 <div className="flex gap-2"><Button type="submit" disabled={busy||!!pending}>บันทึกฉบับร่าง</Button><Button type="button" disabled={busy||!!pending} onClick={()=>setForm(null)}>ยกเลิก</Button></div></form>}
 {review&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(!review.confirmed||pending)return;const f=Object.fromEntries(Object.entries(review.fields).filter(([k])=>isFluid(review.item.category)||!fluidKeys.includes(k)));void submit({...f,yearFrom:Number(review.fields.yearFrom),yearTo:Number(review.fields.yearTo),action:'approve',requestId:crypto.randomUUID(),productId:review.item.id,expectedRevision:review.item.revision,confirmed:true});}}>
 <h3 className="font-semibold">ตรวจรับหลักฐาน: {review.item.title}</h3>
 <p className="text-sm">ตรวจตัวเลือกสินค้าจริงและแหล่งอ้างอิงก่อนยืนยัน หากยังไม่แน่ใจให้คงเป็นฉบับร่าง ไม่สร้างรุ่นรถหรือสเปกจากการคาดเดา</p>
 <p className="text-xs break-all">{review.item.listingUrl}</p><p className="text-xs break-all">{review.item.sourceReference}</p><p className="text-sm">{review.item.fitmentNote}</p>
 {(Object.keys(reviewLabels) as (keyof ReviewFields)[]).filter(k=>isFluid(review.item.category)||!fluidKeys.includes(k)).map(k=><label key={k} className="block text-sm font-medium">{reviewLabels[k]}<input className="mt-1 w-full rounded-xl border border-border p-2" required={!['viscosity','quantity'].includes(k)} type={k.endsWith('Reference')?'url':k==='yearFrom'||k==='yearTo'?'number':'text'} disabled={busy||!!pending} value={review.fields[k]} onChange={e=>setReview({...review,fields:{...review.fields,[k]:e.target.value},confirmed:false})}/></label>)}
 <label className="flex gap-2 text-sm"><input type="checkbox" checked={review.confirmed} required disabled={busy||!!pending} onChange={e=>setReview({...review,confirmed:e.target.checked})}/>ตรวจหลักฐานจริงและยืนยันสินค้าตัวเลือกนี้ตรงรุ่นที่ระบุ โดยไม่มีเงื่อนไขที่ยังไม่ทราบ</label>
 <Button type="submit" disabled={!review.confirmed||busy||!!pending}>รับรองความเข้ากันได้</Button><Button type="button" disabled={busy||!!pending} onClick={()=>setReview(null)}>ยกเลิก</Button></form>}
 {reject&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(pending)return;void submit({action:'reject',requestId:crypto.randomUUID(),productId:reject.item.id,expectedRevision:reject.item.revision,reviewReason:reject.reason});}}><label className="block text-sm">เหตุผลที่ไม่รับรอง<input required maxLength={1000} disabled={busy||!!pending} className="w-full rounded-xl border border-border p-2" value={reject.reason} onChange={e=>setReject({...reject,reason:e.target.value})}/></label><Button type="submit" disabled={busy||!!pending}>ไม่รับรอง</Button><Button type="button" disabled={busy||!!pending} onClick={()=>setReject(null)}>ยกเลิก</Button></form>}
 {!form&&!review&&!reject&&data.items.length===0&&<p className="text-sm text-muted-foreground">ยังไม่มีสินค้าคัดสรร</p>}
 {!form&&!review&&!reject&&data.items.map(i=><article key={i.id} className="space-y-2 rounded-xl border border-border p-3"><p className="font-semibold">{i.title}</p><p className="text-sm">{data.categories.find(c=>c.code===i.category)?.name??i.category} · {i.listingVariant}</p><p className="text-xs break-all text-muted-foreground">{i.listingUrl}</p><p className="text-sm">{i.status==='RETIRED'?'ปิดรายการ':i.status==='ACTIVE'?'ผ่านความเข้ากันได้ — ยังไม่รับรองร้านค้า':i.evidenceStatus==='REJECTED'?'ไม่รับรอง — แก้ไขและส่งตรวจใหม่':'ฉบับร่าง — รอตรวจหลักฐาน'}</p><div className="flex gap-2">{i.status==='DRAFT'&&<Button disabled={busy||!!pending} onClick={()=>setForm({item:i,fields:fields(i)})}>แก้ไข</Button>}{i.status==='DRAFT'&&i.evidenceStatus==='UNVERIFIED'&&<><Button disabled={busy||!!pending} onClick={()=>setReview({item:i,fields:{...reviewEmpty},confirmed:false})}>ตรวจหลักฐาน</Button><Button disabled={busy||!!pending} onClick={()=>setReject({item:i,reason:''})}>ไม่รับรอง</Button></>}{i.status!=='RETIRED'&&<Button disabled={busy||!!pending} onClick={()=>{if(window.confirm('ปิดรายการสินค้านี้?'))void submit({action:'disable',requestId:crypto.randomUUID(),productId:i.id,expectedRevision:i.revision});}}>ปิดรายการ</Button>}</div></article>)}
 {data.truncated&&<p className="text-sm">แสดง 100 รายการล่าสุด</p>}
 </section>;
}
