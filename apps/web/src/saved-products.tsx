import {useContext,useEffect,useRef,useState} from 'react';
import type {MouseEvent} from 'react';
import {ClipboardPlus} from 'lucide-react';
import {copiedProductUrl} from './clipboard-product';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {NavigationContext,useNavigationGuard} from './navigation';
type Scope='VEHICLE'|'PERSONAL';
type Item={id:string;url:string;title:string|null;category:string|null;scope:Scope;revision:number;createdAt:string;clickCount:number;purchaseCount:number;lastPurchase:string|null;affiliateAvailable?:boolean};
type Payload=Record<string,unknown>;
// Only transient memory; never persist URLs or private mutations in web storage.
let retained:{accountId:string;payload:Payload}|null=null;
export function clearSavedProductPending(){retained=null;}
const control='w-full rounded-xl border border-border bg-surface px-3 py-3 text-base';
const commonCategories=['ของใช้ในบ้าน','ของใช้ส่วนตัว','อาหารและเครื่องดื่ม','อุปกรณ์อิเล็กทรอนิกส์','เสื้อผ้าและแฟชั่น','อุปกรณ์สำนักงาน','เครื่องมือและอุปกรณ์ช่าง','สัตว์เลี้ยง','บ้านและสวน','สุขภาพ'];
// Group existing free-text categories without changing stored user data.
const categoryKey=(category:string|null)=> (category??'').trim().normalize('NFC').toLocaleLowerCase('th-TH');
export function SavedProducts({access,initialUrl='',shareError=false,onShareConsumed,compact=false}:{access:GarageAccess;initialUrl?:string;shareError?:boolean;onShareConsumed?:()=>void;compact?:boolean}){
 const [items,setItems]=useState<Item[]>([]),[scope,setScope]=useState<Scope>('VEHICLE'),[url,setUrl]=useState(initialUrl||(retained?.accountId===access.accountId&&retained.payload.action==='save'?String(retained.payload.url):'')),[query,setQuery]=useState(''),[edit,setEdit]=useState<Item|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(shareError?'ไม่พบลิงก์สินค้าที่รองรับ กรุณาวางลิงก์เอง':''),[pending,setPending]=useState<Payload|null>(()=>retained?.accountId===access.accountId?retained.payload:null);
 const [reading,setReading]=useState(false),[manual,setManual]=useState(false),[choosing,setChoosing]=useState(false);
 const [selectedCategory,setSelectedCategory]=useState<string|null>(null);
 const {canLeave}=useContext(NavigationContext);
 const lock=useRef(false),clipboardLock=useRef(false),generation=useRef(0),controller=useRef<AbortController|null>(null),latest=useRef(access);
 latest.current=access;
 useNavigationGuard(busy||reading||!!pending||!!edit||!!url.trim());
 async function call(payload:Payload,onResolved?:(result:unknown)=>void){
  if(lock.current)return false;lock.current=true;setBusy(true);setMessage('');
  const mutation=!['list','export'].includes(String(payload.action));
  if(mutation){retained={accountId:access.accountId,payload};setPending(payload);}
  const clearPending=()=>{if(retained?.accountId===access.accountId)retained=null;setPending(null);};
  const n=++generation.current,ctrl=new AbortController();controller.current=ctrl;
  const timer=setTimeout(()=>ctrl.abort(),15000);
  try{
   const r=await fetch('/api/saved-products',{method:'POST',headers:{Authorization:'Bearer '+latest.current.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   const d=await r.json();
   if(n!==generation.current)return false;
   if(!r.ok){
    if(r.status===401||r.status===403){setItems([]);clearPending();setMessage('ไม่สามารถเข้าถึงข้อมูล กรุณาตรวจสอบบัญชี');}
    else if(r.status===400||r.status===409){clearPending();setMessage(d.error==='saved_product_limit'?'รายการเต็ม (200 รายการ) กรุณาลบรายการที่ไม่ใช้':r.status===400?'ตรวจสอบลิงก์ Shopee หรือ Lazada และข้อมูลที่กรอก':'อาจมีรายการเดิมในอีกพื้นที่ หรือข้อมูลเปลี่ยนแปลง กรุณาตรวจรายการล่าสุด');}
    else throw Error('unavailable');
    return false;
   }
   if(d.status!=='ready'||!Array.isArray(d.items))throw Error('invalid response');
   if(payload.action==='export'){
    const blob=new Blob([JSON.stringify({exportedAt:d.exportedAt,items:d.items},null,2)],{type:'application/json'});
    const href=URL.createObjectURL(blob),anchor=document.createElement('a');anchor.href=href;anchor.download='smartcarconnect-saved-products.json';anchor.click();setTimeout(()=>URL.revokeObjectURL(href),1000);setMessage('ส่งออกข้อมูลสินค้าส่วนตัวแล้ว');return true;
   }
   setItems(d.items);clearPending();
   if(payload.action==='save'){setScope(payload.scope as Scope);setSelectedCategory(null);setUrl('');setManual(false);setChoosing(false);onShareConsumed?.();setMessage('บันทึกแล้ว');}
   if(payload.action==='edit'){const moved=payload.scope!==scope;setScope(payload.scope as Scope);setSelectedCategory(null);if(moved)setQuery('');setEdit(null);setMessage(moved?'ย้ายสินค้าไปยัง'+(payload.scope==='PERSONAL'?'สินค้าส่วนตัว':'เกี่ยวกับรถ')+'แล้ว':'แก้ไขแล้ว');}
   if(payload.action==='remove')setMessage('นำรายการออกแล้ว');
   if(payload.action==='confirmPurchase')setMessage('บันทึกการยืนยันซื้อแล้ว');
   if(payload.action==='click')onResolved?.(d.reorder);
   return true;
  }catch{if(n===generation.current){setMessage(payload.action==='list'?'โหลดรายการไม่ได้ กรุณาลองใหม่':'ยังยืนยันผลไม่ได้ กรุณาลองคำขอเดิมหรือโหลดรายการเพื่อกระทบยอด');if(mutation)setPending(payload);}return false;}
  finally{clearTimeout(timer);if(n===generation.current){lock.current=false;setBusy(false);}}
 }
 // Keep the same account-scoped component mounted when moving between Home and Saved.
 useEffect(()=>{if(retained?.accountId===access.accountId)setMessage('มีคำขอก่อนหน้าที่ยังต้องตรวจผล');return()=>{generation.current++;controller.current?.abort();lock.current=false;clipboardLock.current=false;};},[access.accountId]);
 useEffect(()=>{if(!compact&&retained?.accountId!==access.accountId)void call({action:'list'});},[access.accountId,compact]);
 async function quickCapture(){
  if(lock.current||clipboardLock.current||pending||edit||choosing||url.trim()||(compact&&!canLeave()))return;
  clipboardLock.current=true;setReading(true);setMessage('');
  const n=generation.current;const currentAccount=access.accountId;
  try{
   // Invoke the browser API directly in the trusted click handler, before any await.
   if(!navigator.clipboard?.readText)throw Error('unsupported');
   const copied=await navigator.clipboard.readText();
   if(n!==generation.current||latest.current.accountId!==currentAccount)return;
   const productUrl=copiedProductUrl(copied);
   if(!productUrl){setManual(true);setMessage('ไม่พบลิงก์ Shopee หรือ Lazada เพียงรายการเดียว กรุณาวางลิงก์สินค้าที่ต้องการ');return;}
   // Keep the validated URL in transient memory until the user chooses its destination.
   setUrl(productUrl);setManual(true);setChoosing(true);
  }catch{if(n===generation.current){setManual(true);setMessage('อ่านลิงก์ที่คัดลอกไม่ได้ กรุณาวางลิงก์ด้วยตนเอง');}}
  finally{clipboardLock.current=false;setReading(false);}
 }

 // Keep the href original for copy/context menus; normal clicks resolve latest server state.
 function reorder(e:MouseEvent<HTMLAnchorElement>,item:Item,preferOriginal=false){
  if(busy||reading||pending||choosing||lock.current){e.preventDefault();return;}
  const payload={action:'click',id:item.id,requestId:crypto.randomUUID(),preferOriginal};
  if(preferOriginal||e.button!==0||e.ctrlKey||e.metaKey||e.shiftKey||e.altKey){void call({...payload,preferOriginal:true});return;}
  const popup=window.open('about:blank','_blank');
  if(!popup){void call({...payload,preferOriginal:true});return;}
  e.preventDefault();
  popup.opener=null;
  const currentAccount=access.accountId;
  void call(payload,result=>{
   if(popup.closed||latest.current.accountId!==currentAccount)return;
   const r=result as {originalUrl?:unknown;effectiveUrl?:unknown;source?:unknown;disclosure?:unknown}|undefined;
   let destination=item.url;
   if(r?.originalUrl===item.url&&r.source==='AFFILIATE'&&typeof r.effectiveUrl==='string'
    &&/^https:\/\/(s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}$/.test(r.effectiveUrl)&&typeof r.disclosure==='string'&&r.disclosure.trim())destination=r.effectiveUrl;
   const a=popup.document.createElement('a');a.href=destination;a.rel='noopener noreferrer';a.target='_self';popup.document.body.append(a);a.click();
  }).then(ok=>{if(!ok&&!popup.closed)popup.close();});
 }

 const scoped=items.filter(i=>i.scope===scope);
 const groups=new Map<string,{label:string;count:number}>();
 for(const i of scoped){
  const key=categoryKey(i.category),group=groups.get(key);
  if(group)group.count++;else groups.set(key,{label:i.category?.trim()||'ยังไม่จัดหมวดหมู่',count:1});
 }
 const categories=[...groups.entries()].sort(([a,x],[b,y])=>a===''?1:b===''?-1:x.label.localeCompare(y.label,'th'));
 const activeCategory=scope==='PERSONAL'&&selectedCategory!==null&&groups.has(selectedCategory)?selectedCategory:null;
 const term=query.trim().toLocaleLowerCase('th-TH');
 const visible=scoped.filter(i=>(activeCategory===null||categoryKey(i.category)===activeCategory)&&[i.title,i.category,i.url].some(x=>(x??'').toLocaleLowerCase('th-TH').includes(term)));
 const suggestions=new Map(commonCategories.map(label=>[categoryKey(label),label]));
 for(const i of items)if(i.scope==='PERSONAL'&&categoryKey(i.category))suggestions.set(categoryKey(i.category),i.category!.trim());
 const unavailable=busy||reading||!!pending;
 const blocked=unavailable||choosing;
 function chooseDestination(){
  if(blocked||edit||lock.current)return;
  const original=url.trim();
  if(copiedProductUrl(original)!==original){setMessage('ตรวจสอบลิงก์ Shopee หรือ Lazada ที่ต้องการบันทึก');return;}
  setMessage('');setChoosing(true);
 }
 function saveTo(destination:Scope){
  if(unavailable||lock.current||!choosing)return;
  const original=url.trim();
  if(copiedProductUrl(original)!==original){setChoosing(false);setMessage('ตรวจสอบลิงก์ Shopee หรือ Lazada ที่ต้องการบันทึก');return;}
  setChoosing(false);setManual(true);
  void call({action:'save',requestId:crypto.randomUUID(),url:original,scope:destination});
 }
 function cancelCapture(){
  if(unavailable||lock.current)return;
  setChoosing(false);setUrl('');setManual(false);setMessage('');onShareConsumed?.();
 }
 return <section className={compact?'space-y-2 rounded-2xl border border-border bg-surface p-3':'space-y-4'} aria-label={compact?'บันทึกสินค้าด่วน':'สินค้าที่บันทึก'}>
  <Button type="button" className="w-full" disabled={blocked||!!edit||!!url.trim()} onClick={()=>void quickCapture()}><ClipboardPlus size={20}/>{reading?'กำลังอ่านลิงก์…':'บันทึกสินค้าจากลิงก์ที่คัดลอก'}</Button>
  {compact&&<p className="text-xs text-muted-foreground">คัดลอกลิงก์จาก Shopee หรือ Lazada แล้วเลือกว่าจะเก็บไว้ที่ไหน</p>}
  {!compact&&<>
  <div><h1 className="text-xl font-bold">สินค้าที่บันทึก</h1><p className="text-sm text-muted-foreground">เก็บลิงก์ของคุณไว้ซื้อซ้ำ ไม่ใช่การรับรองสินค้าโดย SmartCarConnect</p></div>
  <div role="group" aria-label="พื้นที่จัดเก็บสินค้า" className="grid grid-cols-2 gap-2">{(['VEHICLE','PERSONAL'] as const).map(value=><Button key={value} type="button" disabled={blocked||!!edit} aria-pressed={scope===value} onClick={()=>{setScope(value);setSelectedCategory(null);}} className={scope===value?'bg-primary text-primary-foreground hover:bg-primary':'bg-surface text-action-ink ring-1 ring-border hover:bg-surface'}>{value==='VEHICLE'?'เกี่ยวกับรถ':'สินค้าส่วนตัว'}</Button>)}</div>
  </>}
  {choosing&&<section role="group" aria-label="เลือกประเภทก่อนบันทึก" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
   <h2 className="font-semibold">คุณต้องการเก็บสินค้าไว้ที่ไหน?</h2>
   <p className="break-all text-xs text-muted-foreground">{url}</p>
   <Button type="button" className="w-full" disabled={unavailable} onClick={()=>saveTo('VEHICLE')}>เกี่ยวกับรถ</Button>
   <Button type="button" className="w-full" disabled={unavailable} onClick={()=>saveTo('PERSONAL')}>สินค้าส่วนตัว</Button>
   <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={unavailable} onClick={cancelCapture}>ยกเลิก</Button>
  </section>}
  {!choosing&&(!compact||manual||!!url)&&<form className="space-y-2 rounded-2xl border border-border bg-surface p-4" onSubmit={e=>{e.preventDefault();chooseDestination();}}>
   <label className="block text-sm font-medium">วางลิงก์สินค้า<input className={control} required value={url} maxLength={2000} inputMode="url" placeholder="https://shopee.co.th/..." onChange={e=>setUrl(e.target.value)} disabled={blocked}/></label>
   <Button className="w-full" disabled={blocked||!!edit||!url.trim()}>บันทึกสินค้า</Button>{url&&<Button type="button" disabled={blocked} onClick={()=>{setUrl('');onShareConsumed?.();}}>ล้างลิงก์</Button>}
   <p className="text-xs text-muted-foreground">ไม่ต้องกรอกชื่อหรือหมวดหมู่ก่อนบันทึก</p>
  </form>}
  {compact&&manual&&!blocked&&!url.trim()&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>setManual(false)}>ปิดช่องวางลิงก์</Button>}
  {shareError&&<p className="rounded-xl bg-accent p-3 text-sm">ไม่พบลิงก์สินค้าที่รองรับ กรุณาวางลิงก์เอง</p>}
  {message&&<p role="status" className="rounded-xl bg-accent p-3 text-sm">{message}</p>}
  {pending&&<div className="space-y-2"><Button disabled={busy} onClick={()=>void call(pending)}>ลองคำขอเดิม</Button><Button disabled={busy} onClick={()=>{void call({action:'list'});}}>ตรวจรายการล่าสุด</Button></div>}
  {!compact&&<>
  <div className="flex gap-2"><input className={control} aria-label="ค้นหาสินค้าที่บันทึก" disabled={!!edit||blocked} placeholder="ค้นหาชื่อ หมวด หรือ URL" value={query} onChange={e=>setQuery(e.target.value)}/><Button disabled={blocked} onClick={()=>void call({action:'list'})}>โหลดใหม่</Button></div>
  {scope==='PERSONAL'&&<div className="min-w-0 max-w-full space-y-1">
   <div role="group" aria-label="กรองหมวดหมู่สินค้าส่วนตัว" className="flex min-w-0 max-w-full gap-2 overflow-x-auto pb-2">
    {[{key:null as string|null,label:'ทั้งหมด',count:scoped.length},...categories.map(([key,g])=>({key,...g}))].map(g=><Button key={g.key===null?'all':'category:'+g.key} type="button" disabled={blocked||!!edit} aria-pressed={activeCategory===g.key} onClick={()=>setSelectedCategory(g.key)} className={'shrink-0 max-w-full '+(activeCategory===g.key?'bg-primary text-primary-foreground hover:bg-primary':'bg-surface text-action-ink ring-1 ring-inset ring-border hover:bg-surface')}><span className="truncate">{g.label}</span><span>{g.count}</span></Button>)}
   </div>
   <p className="text-xs text-muted-foreground" aria-live="polite">แสดง {visible.length} จาก {scoped.length} รายการ</p>
  </div>}
  {visible.length>0&&<p className="text-xs text-muted-foreground">ปุ่มซื้อซ้ำอาจเปิดผ่านลิงก์ Affiliate ที่แพลตฟอร์มได้รับค่าคอมมิชชัน คุณเลือกเปิดลิงก์ต้นฉบับได้เสมอ</p>}
  {!visible.length&&<p className="rounded-xl bg-accent p-4 text-sm">{busy?'กำลังโหลด…':'ยังไม่มีรายการในหมวดนี้'}</p>}
  {visible.map(i=><article className="space-y-3 rounded-2xl border border-border bg-surface p-4" key={i.id}>
   <h2 className="break-words font-semibold">{i.title||'สินค้าจากลิงก์'}</h2><p className="break-all text-xs text-muted-foreground">{i.url}</p>
   <p className="text-xs text-muted-foreground">{i.category||'ยังไม่จัดหมวด'} · เปิดซื้อซ้ำ {i.clickCount} ครั้ง · ยืนยันซื้อ {i.purchaseCount} ครั้ง</p>
   {i.lastPurchase&&<p className="text-xs">ยืนยันซื้อล่าสุด {new Date(i.lastPurchase).toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'})}</p>}
   {edit?.id===i.id?<form className="space-y-2" onSubmit={e=>{e.preventDefault();void call({action:'edit',id:i.id,expectedRevision:edit.revision,title:edit.title??'',category:edit.category??'',scope:edit.scope});}}>
    <div role="group" aria-label="เปลี่ยนประเภทสินค้า" className="space-y-2">
     <p className="text-sm font-semibold">ประเภทสินค้า</p>
     <div className="grid grid-cols-2 gap-2">{(['VEHICLE','PERSONAL'] as const).map(value=><Button key={value} type="button" disabled={blocked} aria-pressed={edit.scope===value} onClick={()=>setEdit({...edit,scope:value})} className={edit.scope===value?'bg-primary text-primary-foreground hover:bg-primary':'bg-surface text-action-ink ring-1 ring-border hover:bg-surface'}>{value==='VEHICLE'?'เกี่ยวกับรถ':'สินค้าส่วนตัว'}</Button>)}</div>
     <p className="text-xs text-muted-foreground">{edit.scope!==i.scope?'สินค้าจะย้ายเมื่อกดบันทึก โดยเก็บลิงก์และประวัติเดิมไว้':'เลือกประเภทใหม่ได้หากบันทึกผิด'}</p>
    </div>
    <label className="block text-sm">ชื่อสินค้า (ไม่บังคับ)<input disabled={blocked} className={control} maxLength={160} value={edit.title??''} onChange={e=>setEdit({...edit,title:e.target.value})}/></label>
    <label className="block text-sm">หมวดหมู่ (ไม่บังคับ)<input disabled={blocked} className={control} maxLength={60} value={edit.category??''} onChange={e=>setEdit({...edit,category:e.target.value})} placeholder="เลือกหรือพิมพ์หมวดหมู่เอง"/></label>
    {edit.scope==='PERSONAL'&&<label className="block text-sm">เลือกหมวดหมู่ที่แนะนำ<select disabled={blocked} className={control} aria-label="เลือกหมวดหมู่ที่แนะนำ" value="" onChange={e=>{if(e.target.value)setEdit({...edit,category:e.target.value});}}><option value="">เลือกหมวดหมู่ หรือพิมพ์เองด้านบน</option>{[...suggestions.values()].map(label=><option key={categoryKey(label)} value={label}>{label}</option>)}</select></label>}
    <Button disabled={blocked}>บันทึกการแก้ไข</Button> <Button type="button" disabled={blocked} onClick={()=>setEdit(null)}>ยกเลิก</Button>
   </form>:<div className="flex flex-wrap gap-2">
    <a href={i.url} target="_blank" rel="noopener noreferrer" aria-disabled={blocked} onClick={e=>reorder(e,i)} className="inline-flex items-center rounded-xl bg-primary px-4 py-3 text-sm font-semibold text-primary-foreground">ซื้อซ้ำ</a>
    <a href={i.url} target="_blank" rel="noopener noreferrer" aria-disabled={blocked} onClick={e=>reorder(e,i,true)} className="inline-flex items-center rounded-xl px-3 py-3 text-xs text-action-ink underline">เปิดลิงก์ต้นฉบับ</a>
    <Button disabled={blocked||!!edit} onClick={()=>{if(window.confirm('ยืนยันว่าซื้อสินค้านี้แล้วจริงหรือไม่?'))void call({action:'confirmPurchase',id:i.id,requestId:crypto.randomUUID()});}}>ซื้อแล้ว</Button>
    <Button disabled={blocked||!!edit} onClick={()=>setEdit(i)}>แก้ไข / ย้ายหมวด</Button>
    <Button disabled={blocked||!!edit} onClick={()=>{if(window.confirm('ลบรายการนี้และประวัติซื้อซ้ำส่วนตัวหรือไม่?'))void call({action:'remove',id:i.id,expectedRevision:i.revision});}}>ลบ</Button>
   </div>}
  </article>)}
  <Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={blocked||!!edit} onClick={()=>void call({action:'export'})}>ส่งออกข้อมูลสินค้าของฉัน</Button>
  </>}
 </section>;
}
