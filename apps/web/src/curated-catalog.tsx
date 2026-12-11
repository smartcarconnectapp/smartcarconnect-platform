import {useEffect,useState,useRef} from 'react';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
type Fields={title:string;category:string;listingUrl:string;listingVariant:string;imageUrl:string;fitmentNote:string;sourceReference:string;rightsNote:string};
type Item=Fields&{id:string;revision:number;status:'DRAFT'|'ACTIVE'|'RETIRED';evidenceStatus:string};
type Result={status:'ready';items:Item[];categories:{code:string;name:string}[];truncated:boolean};
const empty:Fields={title:'',category:'',listingUrl:'',listingVariant:'',imageUrl:'',fitmentNote:'',sourceReference:'',rightsNote:''};
const labels:Record<keyof Fields,string>={title:'ชื่อสินค้า',category:'หมวดสินค้า',listingUrl:'URL รายการจำหน่ายจริง',listingVariant:'ตัวเลือกสินค้า (หรือไม่มีตัวเลือก)',imageUrl:'URL รูปภาพที่ได้รับอนุญาต (ไม่บังคับ)',fitmentNote:'รถ/รุ่นปี/สเปกที่ต้องตรวจสอบ',sourceReference:'URL หลักฐานอ้างอิง',rightsNote:'ที่มาและสิทธิ์การใช้ข้อมูล/รูปภาพ'};
export function CuratedCatalog({access}:{access:GarageAccess}){
 const [data,setData]=useState<Result|null>(null),[open,setOpen]=useState(false),[form,setForm]=useState<{item:Item|null;fields:Fields}|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[pending,setPending]=useState<Record<string,unknown>|null>(null);
 const lock=useRef(false);
 useNavigationGuard(busy||!!form||!!pending);
 useEffect(()=>{let current=true;const ctrl=new AbortController();setData(null);setOpen(false);setForm(null);setPending(null);setMessage('');
  void fetch('/api/catalog/curated',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action:'list'}),cache:'no-store',signal:ctrl.signal}).then(async r=>{if(!r.ok)return;const d=await r.json();if(current&&d.status==='ready'&&Array.isArray(d.items)&&Array.isArray(d.categories))setData(d);}).catch(()=>{});
  return()=>{current=false;ctrl.abort();};
 },[access.token]);
 async function submit(payload:Record<string,unknown>){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');setPending(payload);
  try{const r=await fetch('/api/catalog/curated',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store'});
   if(r.status===401||r.status===403){setData(null);setPending(null);setForm(null);return;}
   if(r.status===409||r.status===400){setMessage(r.status===409?'ข้อมูลเปลี่ยนแล้ว กรุณาโหลดรายการใหม่':'ตรวจสอบข้อมูลและ URL หลักฐาน');setPending(null);return;}
   if(!r.ok)throw Error();const d=await r.json();if(d.status!=='ready'||!Array.isArray(d.items))throw Error();setData(d);setForm(null);setPending(null);setMessage('บันทึกเรียบร้อย');
  }catch{setMessage('ยังยืนยันผลไม่ได้ กรุณาตรวจสอบรายการเดิมด้วยปุ่มลองอีกครั้ง');}
  finally{lock.current=false;setBusy(false);}
 }
 if(!data)return null;
 if(!open)return <Button className="w-full" onClick={()=>setOpen(true)}>คลังสินค้าคัดสรร</Button>;
 const fields=(i:Item):Fields=>({title:i.title,category:i.category,listingUrl:i.listingUrl,listingVariant:i.listingVariant,imageUrl:i.imageUrl,fitmentNote:i.fitmentNote,sourceReference:i.sourceReference,rightsNote:i.rightsNote});
 return <section aria-label="คลังสินค้าคัดสรร" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
 <h2 className="text-xl font-bold">คลังสินค้าคัดสรร</h2><p className="text-sm text-muted-foreground">บันทึกรายการที่เลือกเอง ยังไม่แนะนำสินค้าแก่ผู้ใช้จนกว่าหลักฐานและร้านค้าจะผ่านการตรวจสอบ</p>
 {message&&<p role="status" className="text-sm">{message}</p>}{pending&&<Button disabled={busy} onClick={()=>void submit(pending)}>ลองอีกครั้งด้วยรายการเดิม</Button>}
 {!form&&!pending&&<Button disabled={busy} onClick={()=>setForm({item:null,fields:{...empty,category:data.categories[0]?.code??''}})}>เพิ่มสินค้า</Button>}
 {form&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(pending)return;const p=form.item?{action:'edit',requestId:crypto.randomUUID(),productId:form.item.id,expectedRevision:form.item.revision,...form.fields}:{action:'create',requestId:crypto.randomUUID(),...form.fields};void submit(p);}}>
 {(Object.keys(labels) as (keyof Fields)[]).map(k=><label key={k} className="block text-sm font-medium">{labels[k]}{k==='category'?<select className="mt-1 w-full rounded-xl border border-border p-2" value={form.fields[k]} disabled={busy||!!pending} onChange={e=>setForm({...form,fields:{...form.fields,[k]:e.target.value}})}>{data.categories.map(c=><option key={c.code} value={c.code}>{c.name}</option>)}</select>:<input className="mt-1 w-full rounded-xl border border-border p-2" required={k!=='imageUrl'} maxLength={k==='fitmentNote'?1000:k==='rightsNote'?500:k==='title'||k==='listingVariant'?200:2048} type={k==='listingUrl'||k==='imageUrl'||k==='sourceReference'?'url':'text'} disabled={busy||!!pending} value={form.fields[k]} onChange={e=>setForm({...form,fields:{...form.fields,[k]:e.target.value}})}/>}</label>)}
 <div className="flex gap-2"><Button type="submit" disabled={busy||!!pending}>บันทึกฉบับร่าง</Button><Button type="button" disabled={busy||!!pending} onClick={()=>setForm(null)}>ยกเลิก</Button></div></form>}
 {!form&&data.items.length===0&&<p className="text-sm text-muted-foreground">ยังไม่มีสินค้าคัดสรร</p>}
 {!form&&data.items.map(i=><article key={i.id} className="space-y-2 rounded-xl border border-border p-3"><p className="font-semibold">{i.title}</p><p className="text-sm">{data.categories.find(c=>c.code===i.category)?.name??i.category} · {i.listingVariant}</p><p className="text-xs break-all text-muted-foreground">{i.listingUrl}</p><p className="text-sm">{i.status==='RETIRED'?'ปิดรายการ':i.status==='ACTIVE'?'เปิดใช้งาน':'ฉบับร่าง — รอตรวจหลักฐาน'}</p><div className="flex gap-2">{i.status==='DRAFT'&&<Button disabled={busy||!!pending} onClick={()=>setForm({item:i,fields:fields(i)})}>แก้ไข</Button>}{i.status!=='RETIRED'&&<Button disabled={busy||!!pending} onClick={()=>{if(window.confirm('ปิดรายการสินค้านี้?'))void submit({action:'disable',requestId:crypto.randomUUID(),productId:i.id,expectedRevision:i.revision});}}>ปิดรายการ</Button>}</div></article>)}
 {data.truncated&&<p className="text-sm">แสดง 100 รายการล่าสุด</p>}
 </section>;
}
