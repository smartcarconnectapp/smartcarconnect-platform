import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {useNavigationGuard} from './navigation';
type Account={id:string;externalAccountRef:string;status:string;channelAuthorizationStatus:string};
type Offer={id:string;title:string;seller:string;variant:string;url:string;availability:string};
type Link={id:string;accountId:string;offerId:string;shortUrl:string;status:string;title:string;seller:string;variant:string;originalUrl:string};
type Observation={id:string;accountId:string;orderKey:string;lineKey:string;eventKey:string;status:string;amount:string;currency:string;occurredAt:string};
type Data={status:'ready';accounts:Account[];offers:Offer[];links:Link[];observations:Observation[];activationEnabled:false;payoutEnabled:false};
type Payload=Record<string,unknown>;
// Local revenue collection is retained as dormant source; Shopee is the reporting authority for this release.
const LOCAL_REVENUE_ENABLED:boolean=false;
const blank={reportRef:'',orderKey:'',lineKey:'',eventKey:'',orderStatus:'',commissionStatus:'PENDING',amount:'',occurredAt:''};
const labels={ESTIMATED:'ประมาณการ',PENDING:'รอตรวจสอบ',APPROVED:'อนุมัติโดยผู้ให้บริการ',REVERSED:'กลับรายการ',PAID:'จ่ายแล้ว'};
export function AffiliateAdmin({access}:{access:GarageAccess}){
 const [data,setData]=useState<Data|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[pending,setPending]=useState<Payload|null>(null);
 const [tab,setTab]=useState<'links'|'revenue'>('links'),[accountRef,setAccountRef]=useState(''),[accountId,setAccountId]=useState(''),[offerId,setOfferId]=useState(''),[providerUrl,setProviderUrl]=useState(''),[confirmed,setConfirmed]=useState(false),[record,setRecord]=useState(blank),[sourceConfirmed,setSourceConfirmed]=useState(false),[offerQuery,setOfferQuery]=useState(''),[linkQuery,setLinkQuery]=useState('');
 const lock=useRef(false),sequence=useRef(0),ctrl=useRef<AbortController|null>(null);
 const dirty=!!(accountRef||providerUrl||confirmed||Object.entries(record).some(([k,v])=>v!==blank[k as keyof typeof blank])||sourceConfirmed);
 useNavigationGuard(busy||!!pending||dirty);
 async function call(p:Payload){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');if(p.action!=='list')setPending(p);
  const n=++sequence.current,c=new AbortController();ctrl.current=c;const timer=setTimeout(()=>c.abort(),15000);
  try{
   const r=await fetch('/api/admin/affiliate',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(p),cache:'no-store',signal:c.signal});
   if(n!==sequence.current)return;
   if(!r.ok){
    if([400,401,403,409].includes(r.status)){setPending(null);if(r.status===401||r.status===403){setData(null);setAccountId('');setOfferId('');setAccountRef('');setProviderUrl('');setConfirmed(false);setRecord(blank);setSourceConfirmed(false);}setMessage(r.status===409?'ข้อมูลขัดแย้งหรือหลักฐานร้านค้าไม่พร้อม กรุณาตรวจรายการใหม่':r.status===400?'ข้อมูลไม่ถูกต้องหรือยังไม่มีหลักฐานที่จำเป็น':'ไม่ได้รับสิทธิ์');return;}throw Error();
   }
   const d=await r.json();if(n!==sequence.current)return;
   if(d.status!=='ready'||!Array.isArray(d.accounts)||!Array.isArray(d.offers)||!Array.isArray(d.links)||!Array.isArray(d.observations)||d.activationEnabled!==false||d.payoutEnabled!==false)throw Error();
   setData(d);setPending(null);
   setAccountId(old=>d.accounts.some((a:Account)=>a.id===old&&a.status==='DRAFT')?old:d.accounts.find((a:Account)=>a.status==='DRAFT')?.id??'');
   if(p.action==='draftAccount')setAccountRef('');
   if(p.action==='draftLink'){setProviderUrl('');setConfirmed(false);}
   if(p.action==='recordObservation'){setRecord(blank);setSourceConfirmed(false);}
   if(p.action!=='list')setMessage('บันทึกข้อมูลแล้ว — ไม่ได้เปิด Affiliate หรือรับเงินจริง');
  }catch{if(n===sequence.current)setMessage(p.action==='list'?'โหลดข้อมูลไม่ได้ กรุณาลองใหม่':'ยังยืนยันผลไม่ได้ กรุณาลองคำขอเดิม');}
  finally{clearTimeout(timer);if(n===sequence.current){lock.current=false;setBusy(false);}}
 }
 useEffect(()=>{void call({action:'list'});return()=>{sequence.current++;ctrl.current?.abort();lock.current=false;};},[access.token,access.accountId]);
 const blocked=busy||!!pending||!data;
 const chosen=data?.offers.find(o=>o.id===offerId);
 const existingDraft=data?.links.find(l=>l.accountId===accountId&&l.offerId===offerId&&l.status==='DRAFT');
 const normalize=(v:string)=>v.trim().normalize('NFC').toLocaleLowerCase('th');
 const matches=(query:string,...values:string[])=>values.some(v=>normalize(v).includes(normalize(query)));
 const visibleOffers=(data?.offers??[]).filter(o=>o.id===offerId||matches(offerQuery,o.title,o.seller,o.variant,o.url));
 const visibleLinks=(data?.links??[]).filter(l=>matches(linkQuery,l.title,l.seller,l.variant,l.originalUrl,l.shortUrl,l.status));
 const input=(key:keyof typeof blank,label:string,placeholder='')=><label className="block text-sm">{label}<input required className="admin-input mt-1" value={record[key]} placeholder={placeholder} disabled={blocked} onChange={e=>setRecord({...record,[key]:e.target.value})}/></label>;
 return <section aria-label="จัดการ Affiliate" className="admin-panel space-y-4">
 <h2 className="text-xl font-bold">จัดการ Affiliate Link</h2>
 <div className="rounded-xl border border-border p-3 space-y-1"><p className="font-semibold">รายงานคำสั่งซื้อและค่าคอมมิชชัน</p><p className="text-sm text-muted-foreground">Shopee เป็นผู้จัดทำรายงานและจ่ายค่าคอมมิชชัน ไม่ต้องบันทึกซ้ำใน SmartCarConnect</p><a href="https://affiliate.shopee.co.th/" target="_blank" rel="noopener noreferrer" className="underline text-action-ink">ดูรายงานใน Shopee Affiliate Portal</a></div>
 <p className="rounded-xl bg-accent p-3 text-sm">DEV — ยังไม่เปิดลิงก์สร้างรายได้ ไม่ใช้ข้อมูลรายการส่วนตัวของลูกค้า และยังไม่รับรองสิทธิ์ช่องทาง Shopee</p>
 <Button className="admin-secondary" disabled={busy||!!pending} onClick={()=>void call({action:'list'})}>โหลดข้อมูล Affiliate ใหม่</Button>
 {message&&<p role="status">{message}</p>}{pending&&<Button disabled={busy} onClick={()=>void call(pending)}>ลองคำขอเดิม</Button>}
 {data&&<>
 <form className="space-y-2 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();void call({action:'draftAccount',requestId:crypto.randomUUID(),externalAccountRef:accountRef.trim()});}}>
 <h3 className="font-semibold">บัญชี Shopee Affiliate</h3><label className="block text-sm">ชื่ออ้างอิงบัญชี (ไม่ใช่รหัสผ่านหรือ API Key)<input required maxLength={80} className="admin-input mt-1" value={accountRef} disabled={blocked} onChange={e=>setAccountRef(e.target.value)}/></label>
 <Button disabled={blocked||!accountRef.trim()}>บันทึกบัญชีฉบับร่าง</Button>
 </form>
 {data.accounts.length===0?<p className="text-sm">ยังไม่มีบัญชีที่บันทึกไว้</p>:<label className="block text-sm">เลือกบัญชี<select className="admin-input mt-1" value={accountId} disabled={blocked} onChange={e=>{setAccountId(e.target.value);setConfirmed(false);setSourceConfirmed(false);}}><option value="">เลือกบัญชี</option>{data.accounts.map(a=><option key={a.id} value={a.id} disabled={a.status!=='DRAFT'}>{a.externalAccountRef} · {a.status} / {a.channelAuthorizationStatus}</option>)}</select></label>}
 {LOCAL_REVENUE_ENABLED&&<div className="grid grid-cols-2 gap-2"><Button aria-pressed={tab==='links'} className={tab==='links'?'admin-nav-active':'admin-secondary'} disabled={busy||!!pending} onClick={()=>setTab('links')}>จัดการลิงก์</Button><Button aria-pressed={tab==='revenue'} className={tab==='revenue'?'admin-nav-active':'admin-secondary'} disabled={busy||!!pending} onClick={()=>setTab('revenue')}>รายงานรายได้</Button></div>}
 {!LOCAL_REVENUE_ENABLED||tab==='links'?<>
 <form className="space-y-3 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();if(!confirmed||!accountId||!chosen||existingDraft)return;void call({action:'draftLink',requestId:crypto.randomUUID(),accountId,offerId,providerUrl:providerUrl.trim(),confirmed:true});}}>
 <h3 className="font-semibold">บันทึกลิงก์จาก Shopee Portal</h3>
 <label className="block text-sm">ค้นหารายการจำหน่าย<input className="admin-input mt-1" value={offerQuery} disabled={blocked} onChange={e=>setOfferQuery(e.target.value)} placeholder="ชื่อสินค้า ร้านค้า ตัวเลือก หรือ URL"/></label>
 <label className="block text-sm">รายการจำหน่ายสำหรับตรวจสอบ<select required className="admin-input mt-1" value={offerId} disabled={blocked} onChange={e=>{setOfferId(e.target.value);setProviderUrl('');setConfirmed(false);}}><option value="">เลือกรายการ</option>{visibleOffers.map(o=><option key={o.id} value={o.id}>{o.title} · {o.seller} · {o.variant}{data.links.some(l=>l.accountId===accountId&&l.offerId===o.id&&l.status==='DRAFT')?' · มีฉบับร่างแล้ว':''}</option>)}</select></label>
 {data.offers.length>0&&visibleOffers.length===0&&<p className="text-sm">ไม่พบรายการจำหน่ายตามคำค้น</p>}
 {existingDraft&&<p role="status" className="text-sm">รายการนี้มี Affiliate Link ฉบับร่างสำหรับบัญชีที่เลือกแล้ว ไม่ต้องสร้างซ้ำ</p>}
 {!data.offers.length&&<p className="text-sm">ยังไม่มีรายการจำหน่าย ให้ตรวจร้านและตัวเลือกในเมนูร้านค้าและรายการจำหน่ายก่อน</p>}
 {chosen&&<div className="space-y-1 text-sm"><p>{chosen.title} · {chosen.seller} · {chosen.variant}</p><p className="break-all">{chosen.url}</p><Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>void navigator.clipboard.writeText(chosen.url).then(()=>setMessage('คัดลอกลิงก์ต้นฉบับแล้ว')).catch(()=>setMessage('กรุณาคัดลอก URL ด้วยตนเอง'))}>คัดลอกลิงก์ต้นฉบับ</Button></div>}
 <a href="https://affiliate.shopee.co.th/" target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิด Shopee Affiliate Portal</a>
 <label className="block text-sm">ลิงก์ที่สร้างจาก Portal<input required className="admin-input mt-1" value={providerUrl} disabled={blocked} onChange={e=>{setProviderUrl(e.target.value);setConfirmed(false);}} placeholder="https://s.shopee.co.th/..."/></label>
 <label className="flex gap-2 text-sm"><input type="checkbox" checked={confirmed} disabled={blocked} onChange={e=>setConfirmed(e.target.checked)}/>ตรวจว่าลิงก์มาจากบัญชีที่เลือกและปลายทางเป็นร้าน สินค้า และตัวเลือกเดียวกันแล้ว (เก็บเป็นฉบับร่างเท่านั้น)</label>
 <Button disabled={blocked||!accountId||!chosen||!!existingDraft||!providerUrl.trim()||!confirmed}>บันทึกลิงก์ฉบับร่าง</Button>
 </form>
 <h3 className="font-semibold">ลิงก์ส่วนกลาง (ยังไม่เผยแพร่)</h3>
 <label className="block text-sm">ค้นหาลิงก์ส่วนกลาง<input className="admin-input mt-1" value={linkQuery} onChange={e=>setLinkQuery(e.target.value)} placeholder="สินค้า ร้านค้า ตัวเลือก สถานะ หรือ URL"/></label>
 <p className="text-sm">แสดง {visibleLinks.length} จาก {data.links.length} รายการที่โหลด</p>
 {data.links.length===0&&<p className="text-sm">ยังไม่มีลิงก์</p>}
 {data.links.length>0&&visibleLinks.length===0&&<p className="text-sm">ไม่พบลิงก์ตามคำค้น</p>}
 {visibleLinks.map(l=><article key={l.id} className="space-y-1 rounded-xl border border-border p-3 text-sm"><p className="font-semibold">{l.title} · {l.seller} · {l.variant}</p><p>{l.status}</p><p className="break-all">ต้นฉบับ: {l.originalUrl}</p><p className="break-all">ฉบับร่าง: {l.shortUrl}</p>{l.status==='DRAFT'&&<Button className="admin-secondary" disabled={blocked} onClick={()=>{if(window.confirm('ยกเลิกลิงก์ฉบับร่างนี้?'))void call({action:'retireLink',requestId:crypto.randomUUID(),linkId:l.id});}}>ยกเลิกลิงก์</Button>}</article>)}
 </>:<>
 <h3 className="font-semibold">ข้อมูลค่าคอมมิชชันจากรายงาน</h3>
 <p className="text-sm text-muted-foreground">เฉพาะข้อมูลที่ผู้ให้บริการแสดงจริงและมีรหัสรายการ/เหตุการณ์ที่ยืนยันได้ ไม่ใช่รูปแบบ CSV ที่รับรองแล้ว ห้ามใส่ข้อมูลผู้ซื้อหรือประมาณเอง ยังไม่รวมยอดรายได้หรือบันทึกการจ่ายเงินจริง</p>
 <form className="space-y-3 rounded-xl border border-border p-3" onSubmit={e=>{e.preventDefault();if(!sourceConfirmed||!accountId)return;void call({action:'recordObservation',requestId:crypto.randomUUID(),accountId,...record,confirmed:true});}}>
 {input('reportRef','รหัสอ้างอิงรายงานที่ตรวจได้')}{input('orderKey','รหัสคำสั่งซื้อจากผู้ให้บริการ')}{input('lineKey','รหัสรายการสินค้าในคำสั่งซื้อ')}{input('eventKey','รหัสเหตุการณ์จากผู้ให้บริการ')}{input('orderStatus','รหัสสถานะคำสั่งซื้อจากรายงาน')}
 <label className="block text-sm">ประเภทค่าคอมมิชชัน<select className="admin-input mt-1" value={record.commissionStatus} disabled={blocked} onChange={e=>setRecord({...record,commissionStatus:e.target.value})}>{Object.entries(labels).filter(([k])=>k!=='PAID').map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>
 {input('amount','จำนวนเงิน THB (ทศนิยม 2 ตำแหน่ง)','0.00')}{input('occurredAt','เวลาจากรายงานพร้อมเขตเวลา','2026-12-12T09:00:00+07:00')}
 <label className="flex gap-2 text-sm"><input type="checkbox" checked={sourceConfirmed} disabled={blocked} onChange={e=>setSourceConfirmed(e.target.checked)}/>ยืนยันว่าตรวจข้อมูลตรงกับรายงานจริงทุกช่องและไม่ใช่ยอดจ่ายเงินจริง</label><Button disabled={blocked||!accountId||!sourceConfirmed}>บันทึกข้อมูลจากรายงาน</Button>
 </form>
 <h3 className="font-semibold">ประวัติข้อมูลที่บันทึก (ไม่ใช่ยอดรวมรายได้)</h3>
 {data.observations.length===0&&<p className="text-sm">ยังไม่มีข้อมูลรายงานที่บันทึก</p>}
 {data.observations.map(o=><article key={o.id} className="rounded-xl border border-border p-3 text-sm"><p className="font-semibold">{labels[o.status as keyof typeof labels]??o.status} · {o.amount} {o.currency}</p><p className="break-all">คำสั่งซื้อ {o.orderKey} / {o.lineKey}</p><p className="break-all">เหตุการณ์ {o.eventKey} · {o.occurredAt}</p></article>)}
 </>}
 <p className="text-xs text-muted-foreground">แสดงล่าสุดไม่เกิน 200 รายการต่อชุด — รายงานและการจ่ายเงินจริงอยู่ที่ Shopee</p>
 </>}
 </section>;
}
