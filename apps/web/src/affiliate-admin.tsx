import {useContext,useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {useNavigationGuard,NavigationContext} from './navigation';
type Account={id:string;externalAccountRef:string;status:string;channelAuthorizationStatus:string};
type Offer={id:string;title:string;seller:string;variant:string;url:string;availability:string};
type Link={id:string;accountId:string;offerId:string;shortUrl:string;status:string;title:string;seller:string;variant:string;originalUrl:string};
type Observation={id:string;accountId:string;orderKey:string;lineKey:string;eventKey:string;status:string;amount:string;currency:string;occurredAt:string};
type Task={taskKey:string;accountId:string;channelRef:string;sellerId:string;itemId:string;variantId:string;listingUrl:string;status:'MISSING'|'UNDER_REVIEW'|'BLOCKED'};
type CentralCategory={id:string;name:string;parentId:string|null};
type Group={centralCategoryId?:string|null;id:string;name:string;basis:string;variantId:string|null;active:boolean};
type Member={id:string;groupId:string;offerId:string;evidenceId?:string;brand:string;specification:string;active:boolean;digest:string;expiresAt:string};
type Opportunity={taskKey:string;sellerId:string;itemId:string;variantId:string;savedBand:string;reorderBand:string|null;linkStatus:string;comparisonStatus?:string};
type ReviewEvidence={offerId:string;evidenceId:string;reference:string};
type PublicTask={accountId:string;offerId:string;title:string;sellerName:string;sellerId:string;itemId:string;variantId:string;listingUrl:string;status:'MISSING'|'UNDER_REVIEW'|'BLOCKED';queuedAt:string};
const emptyPublic={accountId:'',sellerId:'',itemId:'',variantId:'',publicTitle:'',sellerName:'',providerUrl:'',confirmed:false};
type SubmittedTask={sellerId:string;itemId:string;listingUrl:string;status:'MISSING'|'UNDER_REVIEW'};
type LinkReport={linkId:string;title:string;sellerName:string;sellerId:string;itemId:string;variantId:string;listingUrl:string;affiliateUrl:string;reportedAt:string};
type UnlinkedRow={status:'NEEDS_REVIEW';originalUrl:string;draftAffiliateUrl?:string|null}|{status:'MISSING';sellerId:string;itemId:string;listingUrl:string;originalUrl:string;draftAffiliateUrl?:string|null};
type Data={c01UnlinkedCount?:number;c01UnlinkedRows?:UnlinkedRow[];c01Offset?:number;centralCategories?:CentralCategory[];c01MissingTasks?:SubmittedTask[];c01MissingCount?:number;publicTasks?:PublicTask[];publicMissingCount?:number;publicQueueAvailable?:boolean;comparisonVariants?:{id:string;title:string}[];comparisonGroups?:Group[];comparisonMembers?:Member[];demandOpportunities?:Opportunity[];comparisonEvidence?:ReviewEvidence[];queueEnabled?:boolean;missingCount?:number;tasks?:Task[];linkReports?:LinkReport[];status:'ready';accounts:Account[];offers:Offer[];links:Link[];observations:Observation[];activationEnabled:false;payoutEnabled:false};
type Payload=Record<string,unknown>;
// Local revenue collection is retained as dormant source; Shopee is the reporting authority for this release.
const LOCAL_REVENUE_ENABLED:boolean=false;
const blank={reportRef:'',orderKey:'',lineKey:'',eventKey:'',orderStatus:'',commissionStatus:'PENDING',amount:'',occurredAt:''};
const labels={ESTIMATED:'ประมาณการ',PENDING:'รอตรวจสอบ',APPROVED:'อนุมัติโดยผู้ให้บริการ',REVERSED:'กลับรายการ',PAID:'จ่ายแล้ว'};
function safeSavedUrl(value:string):string|null{try{const url=new URL(value),host=url.hostname.toLowerCase(),trusted=['shopee.co.th','shp.ee','lazada.co.th'].some(domain=>host===domain||host.endsWith('.'+domain));return url.protocol==='https:'&&!url.username&&!url.password&&(!url.port||url.port==='443')&&trusted?value:null;}catch{return null;}}
function c01ListingIdentity(value:string){return /^https:\/\/(?:www\.)?shopee\.co\.th\/product\/([1-9][0-9]{0,29})\/([1-9][0-9]{0,29})\/?$/.exec(value);}
function c01SameListing(value:string,seller:string,item:string){const match=c01ListingIdentity(value);return !!match&&match[1]===seller&&match[2]===item;}
function isC01AssociationUrl(value:string){return /^https:\/\/(?:s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}$/.test(value);}
function isShopeeAffiliateDraftUrl(value:string):boolean{try{const url=new URL(value.trim());return url.protocol==='https:'&&!url.username&&!url.password&&(!url.port||url.port==='443')&&!url.hash&&['s.shopee.co.th','th.shp.ee'].includes(url.hostname.toLowerCase())&&/^\/[A-Za-z0-9_-]{1,200}$/.test(url.pathname)&&url.search.length<=701&&/^[?A-Za-z0-9%=&._~-]*$/.test(url.search);}catch{return false;}}
export function AffiliateAdmin({access,initialOfferId=''}:{access:GarageAccess;initialOfferId?:string}){
 const [data,setData]=useState<Data|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[pending,setPending]=useState<Payload|null>(null);
 const [tab,setTab]=useState<'links'|'revenue'>('links'),[accountRef,setAccountRef]=useState(''),[accountId,setAccountId]=useState(''),[offerId,setOfferId]=useState(initialOfferId),[providerUrl,setProviderUrl]=useState(''),[confirmed,setConfirmed]=useState(false),[record,setRecord]=useState(blank),[sourceConfirmed,setSourceConfirmed]=useState(false),[offerQuery,setOfferQuery]=useState(''),[linkQuery,setLinkQuery]=useState('');
 const [publicForm,setPublicForm]=useState<typeof emptyPublic|null>(null);
 const [taskKey,setTaskKey]=useState(''),[taskUrl,setTaskUrl]=useState(''),[taskTitle,setTaskTitle]=useState(''),[taskSeller,setTaskSeller]=useState(''),[taskConfirmed,setTaskConfirmed]=useState(false);const [copiedTaskUrl,setCopiedTaskUrl]=useState('');
 const [c01DraftValues,setC01DraftValues]=useState<Record<string,string>>({}),[c01TestedValues,setC01TestedValues]=useState<Record<string,string>>({}),[c01CopiedUrl,setC01CopiedUrl]=useState('');
 const [c01Confirmations,setC01Confirmations]=useState<Record<string,string>>({});
 const [c01Aliases,setC01Aliases]=useState<Record<string,string>>({});
 function setC01DraftValue(sourceUrl:string,value:string){setC01DraftValues(old=>({...old,[sourceUrl]:value}));setC01TestedValues(old=>({...old,[sourceUrl]:''}));setC01Confirmations(old=>{const next={...old};delete next[sourceUrl];return next;});}
 async function copyC01SourceUrl(sourceUrl:string){try{await navigator.clipboard.writeText(sourceUrl);setC01CopiedUrl(sourceUrl);setMessage('คัดลอกลิงก์ต้นฉบับแล้ว');}catch{setC01CopiedUrl('');setMessage('คัดลอกไม่ได้ กรุณาเลือก URL แล้วคัดลอกเอง');}}
 async function pasteC01AffiliateUrl(sourceUrl:string){try{if(!navigator.clipboard?.readText)throw Error();const value=await navigator.clipboard.readText();if(!value.trim()){setMessage('คลิปบอร์ดไม่มีลิงก์ให้วาง');return;}setC01DraftValue(sourceUrl,value.trim());setMessage('วาง Affiliate Link แล้ว');}catch{setMessage('เบราว์เซอร์ไม่อนุญาตให้อ่านคลิปบอร์ด กรุณาวางในช่องด้วยตนเอง');}}
 function testC01AffiliateUrl(sourceUrl:string,value:string){if(!isShopeeAffiliateDraftUrl(value)){setC01TestedValues(old=>({...old,[sourceUrl]:''}));setMessage('รูปแบบลิงก์ไม่ถูกต้อง กรุณาใช้ HTTPS Shopee Affiliate Link');return;}setC01TestedValues(old=>({...old,[sourceUrl]:value}));setMessage('รูปแบบ Affiliate Link ผ่าน — ยังไม่ได้เปิดหรือทดสอบปลายทาง');}
 function clearTask(key=''){setTaskKey(key);setTaskUrl('');setTaskTitle('');setTaskSeller('');setTaskConfirmed(false);setCopiedTaskUrl('');}
 async function copyTaskUrl(url:string){try{await navigator.clipboard.writeText(url);setCopiedTaskUrl(url);setMessage('คัดลอกลิงก์ต้นฉบับแล้ว');}catch{setCopiedTaskUrl('');setMessage('คัดลอกไม่ได้ กรุณาเลือก URL แล้วคัดลอกเอง');}}
 const [groupName,setGroupName]=useState(''),[basis,setBasis]=useState(''),[groupId,setGroupId]=useState(''),[memberOffer,setMemberOffer]=useState(''),[evidenceId,setEvidenceId]=useState(''),[brand,setBrand]=useState(''),[spec,setSpec]=useState(''),[variantId,setVariantId]=useState(''),[editMember,setEditMember]=useState<Member|null>(null);
 const [centralName,setCentralName]=useState(''),[centralParent,setCentralParent]=useState('');
 const [section,setSection]=useState<'links'|'tasks'|'compare'>('links');const {canLeave}=useContext(NavigationContext);
 const lock=useRef(false),sequence=useRef(0),ctrl=useRef<AbortController|null>(null);
 const dirty=!!(centralName||publicForm||editMember||groupName||basis||brand||spec||taskUrl||taskTitle||taskSeller||taskConfirmed||Object.keys(c01DraftValues).length>0||Object.keys(c01Confirmations).length>0||accountRef||providerUrl||confirmed||Object.entries(record).some(([k,v])=>v!==blank[k as keyof typeof blank])||sourceConfirmed);
 useNavigationGuard(busy||!!pending||dirty);
 async function call(p:Payload){
  if(lock.current)return;lock.current=true;setBusy(true);setMessage('');if(p.action!=='list')setPending(p);
  const n=++sequence.current,c=new AbortController();ctrl.current=c;const timer=setTimeout(()=>c.abort(),15000);
  try{
   const r=await fetch('/api/admin/affiliate',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(p),cache:'no-store',signal:c.signal});
   if(n!==sequence.current)return;
   if(!r.ok){
    if([400,401,403,409].includes(r.status)){setPending(null);if(r.status===401||r.status===403){setData(null);setPublicForm(null);setC01DraftValues({});setC01TestedValues({});setC01Confirmations({});clearTask();setEditMember(null);setGroupId('');setGroupName('');setBasis('');setVariantId('');setMemberOffer('');setEvidenceId('');setBrand('');setSpec('');setAccountId('');setOfferId('');setAccountRef('');setProviderUrl('');setConfirmed(false);setRecord(blank);setSourceConfirmed(false);}setMessage(r.status===409?'ข้อมูลขัดแย้งหรือหลักฐานร้านค้าไม่พร้อม กรุณาตรวจรายการใหม่':r.status===400?'ข้อมูลไม่ถูกต้องหรือยังไม่มีหลักฐานที่จำเป็น':'ไม่ได้รับสิทธิ์');return;}throw Error();
   }
   const d=await r.json();if(n!==sequence.current)return;
   if(d.status!=='ready'||!Array.isArray(d.accounts)||!Array.isArray(d.offers)||!Array.isArray(d.links)||!Array.isArray(d.observations)||d.activationEnabled!==false||d.payoutEnabled!==false)throw Error();
   setData(d);setPending(null);
   setOfferId(old=>d.offers.some((o:Offer)=>o.id===old)?old:'');
   if(p.action==='taskDraft'||!d.queueEnabled||(taskKey&&!d.tasks?.some((t:Task)=>t.taskKey===taskKey&&t.status==='MISSING')))clearTask();
   setAccountId(old=>d.accounts.some((a:Account)=>a.id===old&&a.status==='DRAFT')?old:d.accounts.find((a:Account)=>a.status==='DRAFT')?.id??'');
   if(p.action==='publicListing'){if(!publicForm&&p.providerUrl){const clearMatching=(old:Record<string,string>)=>Object.fromEntries(Object.entries(old).filter(([source])=>!c01SameListing(source,String(p.sellerId),String(p.itemId))));setC01DraftValues(clearMatching);setC01TestedValues(clearMatching);setC01Confirmations(clearMatching);}setPublicForm(null);}
   if(p.action==='c01SavedUrlDraft'&&typeof p.sourceUrl==='string'){setC01DraftValues(old=>{const next={...old};delete next[p.sourceUrl as string];return next;});setC01TestedValues(old=>{const next={...old};delete next[p.sourceUrl as string];return next;});}
   if(p.action==='draftAccount')setAccountRef('');
   if(p.action==='draftLink'){setProviderUrl('');setConfirmed(false);}
   if(p.action==='recordObservation'){setRecord(blank);setSourceConfirmed(false);}
   if(p.action==='centralCategoryCreate'){setCentralName('');setCentralParent('');}
   if(p.action==='comparisonGroupCreate'){setGroupName('');setBasis('');setVariantId('');setGroupId(String(p.requestId));}
   if(p.action==='comparisonMemberDraft'||p.action==='comparisonMemberEdit'){setEditMember(null);setBrand('');setSpec('');setEvidenceId('');setMemberOffer('');}
   if(p.action==='c01SavedUrlDraft')setMessage('บันทึก Affiliate Link เป็นฉบับร่างแล้ว — ยังไม่เปิดใช้ซื้อซ้ำ');
   else if(p.action==='c01ConfirmSavedAlias')setMessage('เชื่อมโยง Short Link กับสินค้าส่วนกลางแล้ว — ใช้ลิงก์เดียวกันเมื่อเปิดใช้งาน');
   else if(p.action==='publicListing')setMessage(p.providerUrl?'บันทึกลิงก์ส่วนกลางเป็นฉบับร่างแล้ว — ยังไม่เปิดใช้ซื้อซ้ำ':'บันทึกรายการกลางแล้ว — ลิงก์ยังไม่เปิดใช้งาน');
   else if(p.action==='taskDraft')setMessage('บันทึกลิงก์ฉบับร่างแล้ว — รอตรวจสอบก่อนใช้จริง');
   else if(p.action==='retireLink')setMessage(p.decision==='RETIRE'?'ระงับลิงก์ใน SmartCarConnect แล้ว — ไม่ได้ยกเลิกลิงก์ใน Shopee Portal':'ปิดรายงานหลังตรวจสอบแล้ว — ไม่ได้เปลี่ยนสถานะลิงก์');
   else if(p.action!=='list')setMessage('บันทึกข้อมูลแล้ว — ไม่ได้เปิด Affiliate หรือรับเงินจริง');
  }catch{if(n===sequence.current)setMessage(p.action==='list'?'โหลดข้อมูลไม่ได้ กรุณาลองใหม่':'ยังยืนยันผลไม่ได้ กรุณาลองคำขอเดิม');}
  finally{clearTimeout(timer);if(n===sequence.current){lock.current=false;setBusy(false);}}
 }
 useEffect(()=>{void call({action:'list'});return()=>{sequence.current++;ctrl.current?.abort();lock.current=false;};},[access.token,access.accountId]);
 const blocked=busy||!!pending||!data;
 const selectedTask=data?.queueEnabled===true?data.tasks?.find(t=>t.taskKey===taskKey&&t.status==='MISSING'):undefined;
 const chosen=data?.offers.find(o=>o.id===offerId);
 const existingDraft=data?.links.find(l=>l.accountId===accountId&&l.offerId===offerId&&l.status==='DRAFT');
 const normalize=(v:string)=>v.trim().normalize('NFC').toLocaleLowerCase('th');
 const matches=(query:string,...values:string[])=>values.some(v=>normalize(v).includes(normalize(query)));
 const visibleOffers=(data?.offers??[]).filter(o=>o.id===offerId||matches(offerQuery,o.title,o.seller,o.variant,o.url));
 const visibleLinks=(data?.links??[]).filter(l=>matches(linkQuery,l.title,l.seller,l.variant,l.originalUrl,l.shortUrl,l.status));
 const input=(key:keyof typeof blank,label:string,placeholder='')=><label className="block text-sm">{label}<input required className="admin-input mt-1" value={record[key]} placeholder={placeholder} disabled={blocked} onChange={e=>setRecord({...record,[key]:e.target.value})}/></label>;
 const draftAccounts=(data?.accounts??[]).filter(account=>account.status==='DRAFT'&&account.channelAuthorizationStatus==='UNVERIFIED');
 // The saved URL queue uses the only eligible configured Shopee draft account; do not guess among multiple accounts.
 const c01Account=draftAccounts.length===1&&data?.publicQueueAvailable===true?draftAccounts[0]:null;
 const publicDraftForm=publicForm&&<form aria-label="จัดทำรายการสาธารณะ" className="space-y-2 rounded-lg bg-surface p-3" onSubmit={e=>{e.preventDefault();if(blocked||!publicForm.confirmed)return;void call({action:'publicListing',requestId:crypto.randomUUID(),...publicForm});}}>
 <label className="block text-sm">บัญชีสำหรับรายการสาธารณะ<select required className="admin-input" disabled={blocked} value={publicForm.accountId} onChange={e=>setPublicForm({...publicForm,accountId:e.target.value,confirmed:false})}>{draftAccounts.map(x=><option key={x.id} value={x.id}>{x.externalAccountRef}</option>)}</select></label>
 {([['sellerId','รหัสร้านค้า'],['itemId','รหัสสินค้า'],['variantId','รหัสตัวเลือก (SINGLE_VERIFIED หากยืนยันว่ามีตัวเลือกเดียว)'],['publicTitle','ชื่อสินค้าสาธารณะ'],['sellerName','ชื่อร้านค้าสาธารณะ'],['providerUrl','Affiliate Link ที่สร้างแล้ว (ไม่บังคับ)']] as const).map(([key,label])=><label key={key} className="block text-sm">{label}<input required={key!=='providerUrl'} className="admin-input" maxLength={key==='providerUrl'?250:key==='publicTitle'||key==='sellerName'?160:30} disabled={blocked} value={publicForm[key]} onChange={e=>setPublicForm({...publicForm,[key]:e.target.value.trimStart(),confirmed:false})}/></label>)}
 <a href="https://affiliate.shopee.co.th/" target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิด Shopee Affiliate เพื่อสร้างลิงก์</a>
 <label className="flex gap-2 text-sm"><input type="checkbox" checked={publicForm.confirmed} disabled={blocked} onChange={e=>setPublicForm({...publicForm,confirmed:e.target.checked})}/>ตรวจสอบหน้าร้านสาธารณะ ร้าน สินค้า ตัวเลือก และบัญชีแล้ว ไม่ใช่ข้อมูลส่วนตัวของสมาชิก</label>
 <div className="flex flex-wrap gap-2"><Button disabled={blocked||!publicForm.confirmed}>บันทึกรายการ / ลิงก์ฉบับร่าง</Button><Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>setPublicForm(null)}>ยกเลิก</Button></div>
 </form>;
 return <section aria-label="จัดการ Affiliate" className="admin-panel space-y-4">
 <h2 className="text-xl font-bold">จัดการ Affiliate Link</h2>
 <div className="rounded-xl border border-border p-3 space-y-1"><p className="font-semibold">รายงานคำสั่งซื้อและค่าคอมมิชชัน</p><p className="text-sm text-muted-foreground">Shopee เป็นผู้จัดทำรายงานและจ่ายค่าคอมมิชชัน ไม่ต้องบันทึกซ้ำใน SmartCarConnect</p><a href="https://affiliate.shopee.co.th/" target="_blank" rel="noopener noreferrer" className="underline text-action-ink">ดูรายงานใน Shopee Affiliate Portal</a></div>
 <p className="rounded-xl bg-accent p-3 text-sm">{data?.queueEnabled?'แสดงเฉพาะรายการสินค้าส่วนกลางที่ผ่านสิทธิ์ ไม่แสดงข้อมูลส่วนตัวลูกค้า — การบันทึกยังเป็นฉบับร่าง':'DEV — ยังไม่เปิดลิงก์สร้างรายได้ ไม่ใช้ข้อมูลรายการส่วนตัวของลูกค้า และยังไม่รับรองสิทธิ์ช่องทาง Shopee'}</p>
 <Button className="admin-secondary" disabled={busy||!!pending} onClick={()=>void call({action:'list'})}>โหลดข้อมูล Affiliate ใหม่</Button>
 {message&&<p role="status">{message}</p>}{pending&&<Button disabled={busy} onClick={()=>void call(pending)}>ลองคำขอเดิม</Button>}
 {data&&<>
 <section aria-label="งาน Affiliate เร่งด่วน" className="space-y-3 rounded-xl border border-border bg-accent p-3">
 <h3 className="text-lg font-bold">รอสร้าง Affiliate Link</h3>
 <p aria-live="polite" className="font-semibold">{data.publicQueueAvailable===true&&Number.isSafeInteger(data.publicMissingCount)?'รายการสาธารณะรอจัดทำ '+data.publicMissingCount+' รายการ':data.publicQueueAvailable===false?'ยังไม่มีบัญชีฉบับร่างสำหรับจัดการ':'ยังไม่พร้อมแสดงคิวสาธารณะ'}</p>
 <p aria-live="polite" className="font-semibold">สินค้าที่บันทึกและยังไม่ผูก Affiliate Link: {Number.isSafeInteger(data.c01UnlinkedCount)?data.c01UnlinkedCount:'ยังไม่พร้อม'}</p>
 <p className="text-xs">ผู้ดูแลแพลตฟอร์มเปิด URL ที่บันทึกไว้เพื่อตรวจสอบสินค้าได้ โดยไม่แสดงตัวผู้บันทึก รถ หรือประวัติการซื้อ</p>
 {(data.c01UnlinkedRows??[]).map((t,i)=>{
 const value=c01DraftValues[t.originalUrl]??t.draftAffiliateUrl??'';
 const exact=t.status==='MISSING'&&c01SameListing(t.originalUrl,t.sellerId,t.itemId);
 const canAssociate=exact&&!!c01Account&&isC01AssociationUrl(value.trim());
 const confirmationKey=JSON.stringify([c01Account?.id,value.trim()]);
 const checked=canAssociate&&c01Confirmations[t.originalUrl]===confirmationKey;
 const saveCard=()=>{
  if(blocked||publicForm||!isShopeeAffiliateDraftUrl(value))return;
  if(checked&&t.status==='MISSING'&&c01Account){
   const matches=data.offers.filter(o=>o.variant==='SINGLE_VERIFIED'&&c01SameListing(o.url,t.sellerId,t.itemId));
   const known=matches.length===1?matches[0]:undefined;
   void call({action:'publicListing',requestId:crypto.randomUUID(),accountId:c01Account.id,sellerId:t.sellerId,itemId:t.itemId,variantId:'SINGLE_VERIFIED',publicTitle:known?.title||'สินค้า Shopee #'+t.itemId+' (ยังไม่ระบุชื่อ)',sellerName:known?.seller||'ร้าน Shopee #'+t.sellerId+' (ยังไม่ระบุชื่อ)',providerUrl:value.trim(),confirmed:true});
  }else if(value.trim()!==t.draftAffiliateUrl)void call({action:'c01SavedUrlDraft',requestId:crypto.randomUUID(),sourceUrl:t.originalUrl,affiliateUrl:value.trim()});
 };
 return <article key={t.originalUrl} className="space-y-1 rounded-lg border border-border bg-surface p-3 text-sm">
 <p className="font-semibold">รายการที่ {(data.c01Offset??0)+i+1}</p>
 <div className="flex flex-wrap items-end gap-2"><p className="min-w-0 flex-1 break-all">URL ต้นฉบับ: <code>{t.originalUrl}</code></p><Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>void copyC01SourceUrl(t.originalUrl)}>{c01CopiedUrl===t.originalUrl?'คัดลอกแล้ว ✓':'คัดลอกลิงก์ต้นฉบับ'}</Button></div>
 {safeSavedUrl(t.originalUrl)?<a href={safeSavedUrl(t.originalUrl)!} target="_blank" rel="noopener noreferrer nofollow" className="underline text-action-ink">เปิดลิงก์เดิมเพื่อตรวจสินค้า</a>:<p className="text-xs">URL นี้เปิดจากคิวไม่ได้ เพราะไม่ใช่ HTTPS ของร้านค้าที่รองรับ</p>}
 {t.status==='NEEDS_REVIEW'?<p className="text-xs">ยังรอตรวจสอบตัวสินค้า/ตัวเลือกก่อนนำฉบับร่างไปผูกใช้งาน</p>:<p className="text-xs">สินค้า {t.itemId} · ร้าน {t.sellerId} — ฉบับร่างยังไม่ถูกใช้สั่งซื้อ</p>}
 {t.status==='NEEDS_REVIEW'&&isC01AssociationUrl(t.originalUrl)&&<div className="space-y-1 rounded border border-border p-2">
 <label className="block">เชื่อมโยงกับสินค้าส่วนกลางที่มีอยู่<select aria-label="สินค้าส่วนกลางสำหรับ Short Link" className="admin-input" disabled={blocked} value={c01Aliases[t.originalUrl]??''} onChange={e=>setC01Aliases(old=>({...old,[t.originalUrl]:e.target.value}))}><option value="">เลือกสินค้าจากหน้าปลายทางที่ตรวจสอบแล้ว</option>{data.links.filter(l=>l.variant==='SINGLE_VERIFIED'&&['DRAFT','ACTIVE'].includes(l.status)).map(l=><option key={l.id} value={l.originalUrl}>{l.title} · {l.originalUrl}</option>)}</select></label>
 <Button type="button" disabled={blocked||!c01Aliases[t.originalUrl]} onClick={()=>void call({action:'c01ConfirmSavedAlias',requestId:crypto.randomUUID(),sourceUrl:t.originalUrl,listingUrl:c01Aliases[t.originalUrl],confirmed:true})}>ยืนยันว่าเป็นสินค้าและตัวเลือกเดียวกัน</Button>
 <p className="text-xs">เปิดลิงก์เดิม ตรวจสอบร้านค้า สินค้า และตัวเลือกก่อนยืนยัน ระบบจะใช้ Affiliate Link ส่วนกลางเดิมเมื่อเข้าเงื่อนไข</p>
 </div>}
 <label className="block text-sm">Affiliate Link ใหม่<div className="mt-1 flex flex-wrap items-end gap-2"><textarea rows={2} inputMode="url" autoComplete="off" autoCapitalize="off" spellCheck={false} className="admin-input min-w-0 flex-1 resize-y" value={c01DraftValues[t.originalUrl]??t.draftAffiliateUrl??''} disabled={blocked} onChange={e=>setC01DraftValue(t.originalUrl,e.target.value)} placeholder="วางลิงก์จาก Shopee Affiliate Portal"/><Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>void pasteC01AffiliateUrl(t.originalUrl)}>วาง</Button></div></label>
 {canAssociate&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={checked} disabled={blocked} onChange={e=>setC01Confirmations(old=>{const next={...old};if(e.target.checked)next[t.originalUrl]=confirmationKey;else delete next[t.originalUrl];return next;})}/>ตรวจแล้วว่าลิงก์มาจากบัญชี {c01Account!.externalAccountRef} ตรงกับร้านและสินค้าเดิม และสินค้ามีตัวเลือกเดียว</label>}
 {exact&&!c01Account&&<p className="text-xs">ยังไม่มีบัญชี Affiliate ส่วนกลางที่ระบุได้เพียงบัญชีเดียว — บันทึกฉบับร่างได้ แต่ยังไม่ผูกลิงก์</p>}
 <div className="flex flex-wrap gap-2"><Button type="button" disabled={blocked||!!publicForm||!isShopeeAffiliateDraftUrl(value)||(!checked&&value.trim()===t.draftAffiliateUrl)} onClick={saveCard}>บันทึก</Button><Button type="button" className="admin-secondary" disabled={blocked||!value.trim()} onClick={()=>testC01AffiliateUrl(t.originalUrl,value)}>ทดสอบลิงก์ใหม่</Button></div>
 <p className="text-xs">{checked?'บันทึกและผูกลิงก์ส่วนกลางเป็นฉบับร่างในครั้งเดียว — ยังไม่เปิดใช้ซื้อซ้ำ':t.draftAffiliateUrl?'บันทึกเป็นฉบับร่างแล้ว — ยังไม่ผูกกับสินค้า/ตัวเลือกเพื่อซื้อซ้ำ':'หากยังไม่ยืนยันสินค้า ระบบจะบันทึกเป็นฉบับร่างเท่านั้น'}</p>
 {c01TestedValues[t.originalUrl]===(c01DraftValues[t.originalUrl]??t.draftAffiliateUrl??'')&&<p role="status" className="text-xs">รูปแบบลิงก์ผ่าน — ไม่ได้เปิด URL หรือสร้างคลิก Affiliate</p>}
 </article>})}
 {((data.c01Offset??0)>0||(data.c01UnlinkedCount??0)>50)&&<div className="flex gap-2">
 <Button type="button" className="admin-secondary" disabled={blocked||!!publicForm||(data.c01Offset??0)===0} onClick={()=>void call({action:'list',c01Offset:Math.max(0,(data.c01Offset??0)-50)})}>หน้าก่อนหน้า</Button>
 <Button type="button" className="admin-secondary" disabled={blocked||!!publicForm||(data.c01Offset??0)+50>=(data.c01UnlinkedCount??0)} onClick={()=>void call({action:'list',c01Offset:(data.c01Offset??0)+50})}>หน้าถัดไป</Button>
 </div>}
 <p className="text-xs">URL เดิมใช้ได้เฉพาะผู้ดูแลแพลตฟอร์มที่ได้รับสิทธิ์ และยังต้องตรวจสอบสินค้า/ตัวเลือกก่อนบันทึกลิงก์ฉบับร่าง</p>
 {data.publicQueueAvailable===true&&<Button type="button" disabled={blocked||!!publicForm} onClick={()=>setPublicForm({...emptyPublic,accountId:draftAccounts[0]?.id??''})}>เพิ่มรายการสาธารณะ</Button>}
 {(data.publicTasks??[]).map(t=><article key={t.accountId+':'+t.offerId} className="space-y-1 rounded-lg border border-border bg-surface p-3 text-sm">
 <p className="font-semibold break-words">{t.title} · {t.sellerName}</p><p>ตัวเลือก {t.variantId} · {t.status==='MISSING'?'รอสร้างลิงก์':t.status==='UNDER_REVIEW'?'รอตรวจสอบ':'ต้องตรวจหลักฐาน'}</p>
 <a href={t.listingUrl} target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิดหน้าร้านสาธารณะ</a>
 {t.status==='MISSING'&&<Button type="button" className="admin-secondary" disabled={blocked||!!publicForm} onClick={()=>setPublicForm({accountId:t.accountId,sellerId:t.sellerId,itemId:t.itemId,variantId:t.variantId,publicTitle:t.title,sellerName:t.sellerName,providerUrl:'',confirmed:false})}>จัดทำลิงก์รายการนี้</Button>}
 </article>)}
 {publicDraftForm}
 </section>
 <nav aria-label="งาน Commerce" className="flex flex-wrap gap-2">{([['links','ลิงก์ฉบับร่าง'],['tasks','ความต้องการสินค้า'],['compare','สินค้าเปรียบเทียบ']] as const).map(([key,label])=><Button key={key} type="button" className={section===key?'admin-nav-active':'admin-secondary'} aria-pressed={section===key} disabled={busy||!!pending} onClick={()=>{if(section!==key&&canLeave())setSection(key);}}>{label}</Button>)}</nav>
 {section==='tasks'&&Array.isArray(data.linkReports)&&<section aria-label="รายงาน Affiliate Link" className="space-y-2 rounded-xl border border-border p-3">
  <h3 className="font-semibold">รายงานปัญหา Affiliate Link</h3>
  {!data.linkReports.length&&<p className="text-sm text-muted-foreground">ยังไม่มีรายงานที่รอตรวจสอบ</p>}
  {data.linkReports.map(report=><article key={report.linkId} className="space-y-1 rounded-lg border border-border p-3 text-sm">
   <p className="font-semibold">{report.title} · {report.sellerName}</p>
   <p>สินค้า {report.itemId} · ตัวเลือก {report.variantId||'ไม่ระบุตัวเลือก'} · ร้าน {report.sellerId}</p>
   <p>รับรายงานเมื่อ {new Date(report.reportedAt).toLocaleString('th-TH')}</p>
   <div className="flex flex-wrap gap-3"><a href={report.affiliateUrl} target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิด Affiliate Link</a><a href={report.listingUrl} target="_blank" rel="noopener noreferrer" className="underline text-action-ink">เปิดสินค้าต้นฉบับ</a></div>
   <p className="text-xs text-muted-foreground">รายงานเป็นสัญญาณให้ตรวจสอบ ไม่ใช่หลักฐานว่าสินค้าหรือลิงก์ใช้งานได้หรือไม่ได้ การปิดรายงานไม่ยืนยันสุขภาพของลิงก์</p>
   <div className="flex flex-wrap gap-2">
    <Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>{if(window.confirm('ยืนยันว่าตรวจสอบรายงานแล้ว และปิดเฉพาะรายงานโดยไม่เปลี่ยนสถานะลิงก์?'))void call({action:'retireLink',requestId:crypto.randomUUID(),linkId:report.linkId,expectedReportedAt:report.reportedAt,decision:'ACKNOWLEDGE',confirmed:true});}}>ปิดรายงาน (คงสถานะลิงก์)</Button>
    <Button type="button" variant="destructive" disabled={blocked} onClick={()=>{if(window.confirm('ระงับ Affiliate Link นี้เฉพาะใน SmartCarConnect หรือไม่? ลิงก์ใน Shopee Portal จะไม่ถูกยกเลิก'))void call({action:'retireLink',requestId:crypto.randomUUID(),linkId:report.linkId,expectedReportedAt:report.reportedAt,decision:'RETIRE',confirmed:true});}}>ระงับลิงก์ในแอป</Button>
   </div>
  </article>)}
 </section>}
 {section==='tasks'&&data.queueEnabled===true&&data.demandOpportunities&&<section aria-label="โอกาสจากความต้องการสินค้า" className="space-y-2 rounded-xl border border-border p-3">
 <h3 className="font-semibold">สินค้าที่สมาชิกต้องการ</h3><p className="text-sm">จัดลำดับตามช่วงจำนวนสมาชิกที่บันทึก เมื่อมีสมาชิกอย่างน้อย 5 คน ไม่ใช่ยอดสั่งซื้อหรือรายได้ สถานะทางเลือกกลางไม่ใช่การยืนยันความเหมาะสมกับรถของสมาชิกแต่ละคน</p>
 {!data.demandOpportunities.length&&<p className="text-sm">ยังไม่มีข้อมูลรวมที่เข้าเงื่อนไขและได้รับอนุญาต</p>}
 {data.demandOpportunities.map(o=><article key={o.taskKey} className="rounded-lg border border-border p-2 text-sm"><p className="font-semibold">สินค้า {o.itemId} · ร้าน {o.sellerId} · {o.variantId}</p><p>ผู้บันทึก {o.savedBand} · ผู้กดซื้อซ้ำ {o.reorderBand??'ไม่แสดงเพื่อความเป็นส่วนตัว'}</p><p>Affiliate: {o.linkStatus} · เปรียบเทียบ: {o.comparisonStatus==='CENTRAL_AVAILABLE'?'มีกลุ่มทางเลือกกลาง':o.comparisonStatus==='MISSING'?'ยังขาดทางเลือกที่เข้าเงื่อนไข':'ยังไม่ได้ประเมิน'}</p>{o.linkStatus==='MISSING'&&data.tasks?.some(t=>t.taskKey===o.taskKey&&t.status==='MISSING')&&<Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>clearTask(o.taskKey)}>จัดการลิงก์สินค้า {o.itemId}</Button>}</article>)}
 </section>}
 {section==='compare'&&data.comparisonGroups&&<section aria-label="จัดกลุ่มสินค้าเปรียบเทียบ" className="space-y-3 rounded-xl border border-border p-3">
 <h3 className="font-semibold">จัดกลุ่มสินค้าเปรียบเทียบ</h3><p className="text-sm">กลุ่มสินค้าจากหลักฐานรายการจำหน่ายจริง หากเป็นอะไหล่หรือของเหลวสำหรับรถให้เลือกรุ่นที่ตรวจสอบแล้ว การรับรองกลุ่มไม่ใช่การเปิด Affiliate Link</p>
 {data.centralCategories&&<details className="rounded-lg border border-border p-2"><summary className="cursor-pointer font-semibold">หมวดหมู่สินค้ากลาง (แยกจากหมวดส่วนตัว)</summary>
 <form className="space-y-2" onSubmit={e=>{e.preventDefault();void call({action:'centralCategoryCreate',requestId:crypto.randomUUID(),name:centralName.trim(),parentId:centralParent||null});}}>
 <label className="block text-sm">ชื่อหมวดกลาง<input required className="admin-input" maxLength={80} value={centralName} disabled={blocked} onChange={e=>setCentralName(e.target.value)}/></label>
 <label className="block text-sm">หมวดหลัก<select className="admin-input" value={centralParent} disabled={blocked} onChange={e=>setCentralParent(e.target.value)}><option value="">สร้างหมวดหลัก</option>{data.centralCategories.filter(c=>!c.parentId).map(c=><option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
 <Button disabled={blocked||!centralName.trim()}>สร้างหมวดกลาง</Button></form></details>}
 <form className="space-y-2" onSubmit={e=>{e.preventDefault();void call({action:'comparisonGroupCreate',requestId:crypto.randomUUID(),name:groupName.trim(),basis:basis.trim(),variantId:variantId||null});}}>
 <label className="block text-sm">ชื่อกลุ่ม<input required maxLength={120} className="admin-input" value={groupName} disabled={blocked} onChange={e=>setGroupName(e.target.value)}/></label>
 <label className="block text-sm">เกณฑ์เปรียบเทียบ<input required maxLength={500} className="admin-input" value={basis} disabled={blocked} onChange={e=>setBasis(e.target.value)}/></label>
 <label className="block text-sm">รุ่นรถสำหรับกลุ่ม<select className="admin-input" value={variantId} disabled={blocked} onChange={e=>setVariantId(e.target.value)}><option value="">สินค้าทั่วไป (ไม่อ้างความเข้ากันได้กับรถ)</option>{data.comparisonVariants?.map(v=><option key={v.id} value={v.id}>{v.title}</option>)}</select></label>
 <Button disabled={blocked||!groupName.trim()||!basis.trim()}>สร้างกลุ่มเปรียบเทียบ</Button></form>
 <label className="block text-sm">กลุ่มที่จัดการ<select className="admin-input" value={groupId} disabled={blocked} onChange={e=>{setGroupId(e.target.value);setEditMember(null);setMemberOffer('');setEvidenceId('');setBrand('');setSpec('');}}><option value="">เลือกกลุ่ม</option>{data.comparisonGroups.map(g=><option key={g.id} value={g.id}>{g.name}{g.active?'':' (ปิด)'}</option>)}</select></label>
 {data.centralCategories&&data.comparisonGroups.some(g=>g.id===groupId&&g.active)&&<label className="block text-sm">หมวดกลางของกลุ่ม<select className="admin-input" disabled={blocked} value={data.comparisonGroups.find(g=>g.id===groupId)?.centralCategoryId??''} onChange={e=>void call({action:'centralGroupCategory',requestId:crypto.randomUUID(),groupId,categoryId:e.target.value||null,expectedCategoryId:data.comparisonGroups?.find(g=>g.id===groupId)?.centralCategoryId??null})}><option value="">ยังไม่จัดหมวดกลาง</option>{data.centralCategories.map(c=><option key={c.id} value={c.id}>{c.parentId?data.centralCategories?.find(x=>x.id===c.parentId)?.name+' / ':''}{c.name}</option>)}</select></label>}
 {data.comparisonGroups.some(g=>g.id===groupId&&g.active)&&<form className="space-y-2" onSubmit={e=>{e.preventDefault();void call({action:editMember?'comparisonMemberEdit':'comparisonMemberDraft',requestId:crypto.randomUUID(),groupId,offerId:memberOffer,evidenceId,brand:brand.trim(),specification:spec.trim(),...(editMember?{memberId:editMember.id,expectedDigest:editMember.digest}:{})});}}>
 <label className="block text-sm">สินค้าในกลุ่ม<select required className="admin-input" value={memberOffer} disabled={blocked||!!editMember} onChange={e=>{setMemberOffer(e.target.value);setEvidenceId('');}}><option value="">เลือกรายการที่มีหลักฐาน</option>{data.offers.filter(o=>data.comparisonEvidence?.some(x=>x.offerId===o.id)).map(o=><option key={o.id} value={o.id}>{o.title} · {o.seller} · {o.variant}</option>)}</select></label>
 <label className="block text-sm">หลักฐานที่ตรวจสอบแล้ว<select required className="admin-input" value={evidenceId} disabled={blocked} onChange={e=>setEvidenceId(e.target.value)}><option value="">เลือกหลักฐาน</option>{data.comparisonEvidence?.filter(x=>x.offerId===memberOffer).map(x=><option key={x.evidenceId} value={x.evidenceId}>{x.reference}</option>)}</select></label>
 <label className="block text-sm">ยี่ห้อ<input required maxLength={120} className="admin-input" value={brand} disabled={blocked} onChange={e=>setBrand(e.target.value)}/></label>
 <label className="block text-sm">คุณสมบัติที่ตรวจสอบได้<input required maxLength={500} className="admin-input" value={spec} disabled={blocked} onChange={e=>setSpec(e.target.value)}/></label>
 <Button disabled={blocked||!memberOffer||!evidenceId||!brand.trim()||!spec.trim()}>{editMember?'บันทึกการแก้ไขเป็นฉบับร่าง':'บันทึกสินค้าเปรียบเทียบฉบับร่าง'}</Button>{editMember&&<Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>{setEditMember(null);setMemberOffer('');setEvidenceId('');setBrand('');setSpec('');}}>ยกเลิกการแก้ไข</Button>}
 </form>}
 {data.comparisonMembers?.filter(m=>m.groupId===groupId).map(m=><article key={m.id} className="rounded-lg border border-border p-2 space-y-1 text-sm"><p className="font-semibold">{data.offers.find(o=>o.id===m.offerId)?.title??m.offerId} · {m.brand}</p><p>{m.specification}</p><p>{m.active&&Date.parse(m.expiresAt)>Date.now()?'รับรองกลุ่มแล้ว':m.active?'หมดอายุการรับรอง':'ยังไม่เปิดแสดง'} · หมดอายุ {new Date(m.expiresAt).toLocaleDateString('th-TH')}</p><Button type="button" className="admin-secondary" disabled={blocked||!data.comparisonGroups?.some(g=>g.id===m.groupId&&g.active)} onClick={()=>{setEditMember(m);setMemberOffer(m.offerId);setEvidenceId(m.evidenceId??'');setBrand(m.brand);setSpec(m.specification);}}>แก้ไขหลักฐานและคุณสมบัติ</Button>{m.active&&Date.parse(m.expiresAt)>Date.now()?<Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>void call({action:'comparisonMemberDisable',requestId:crypto.randomUUID(),memberId:m.id})}>ปิดสินค้านี้</Button>:<Button type="button" disabled={blocked} onClick={()=>{if(window.confirm('ยืนยันว่าตรวจหลักฐาน ยี่ห้อ คุณสมบัติและเกณฑ์เปรียบเทียบของรายการนี้แล้ว?'))void call({action:'comparisonMemberReview',requestId:crypto.randomUUID(),memberId:m.id,expectedDigest:m.digest,confirmed:true});}}>{m.active?'ต่ออายุการรับรอง':'รับรองสินค้าในกลุ่ม'}</Button>}</article>)}
 {data.comparisonGroups.some(g=>g.id===groupId&&g.active)&&<Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>{if(window.confirm('ปิดกลุ่มเปรียบเทียบนี้?'))void call({action:'comparisonGroupDisable',requestId:crypto.randomUUID(),groupId});}}>ปิดกลุ่มเปรียบเทียบ</Button>}
 </section>}
 {section==='tasks'&&<section className="space-y-3 rounded-xl border border-border p-3" aria-label="รายการรอสร้าง Affiliate Link">
 <h3 className="font-semibold">รอสร้าง Affiliate Link {data.queueEnabled===true?<span className="ml-2 rounded-full bg-accent px-3 py-1">{data.missingCount??0}</span>:null}</h3>
 {data.queueEnabled!==true?<p className="text-sm text-muted-foreground">ยังไม่เปิดรายการจากลูกค้า — รอสิทธิ์ช่องทางและการใช้ข้อมูลที่ได้รับอนุญาต</p>:<>
 <p className="text-sm text-muted-foreground">หนึ่งรายการต่อร้าน สินค้า และตัวเลือกที่ตรวจสอบแล้ว</p>
 {!data.tasks?.length&&<p className="text-sm">ไม่มีรายการค้าง</p>}
 <div className="space-y-2">{(data.tasks??[]).map(t=><article key={t.taskKey} className="rounded-xl border border-border p-3 text-sm space-y-1">
 <p className="font-semibold">สินค้า {t.itemId} · ร้าน {t.sellerId}</p>
 <p>ตัวเลือก {t.variantId==='SINGLE_VERIFIED'?'ตัวเลือกเดียวที่ยืนยันแล้ว':t.variantId} · {t.status==='MISSING'?'รอสร้างลิงก์':t.status==='UNDER_REVIEW'?'รอตรวจสอบลิงก์':'ต้องตรวจสอบหลักฐาน'}</p>
 {t.status==='MISSING'&&<Button type="button" className="admin-secondary" disabled={blocked} aria-pressed={taskKey===t.taskKey} onClick={()=>{if(taskKey!==t.taskKey)clearTask(t.taskKey);}}>จัดการสินค้า {t.itemId}</Button>}
 </article>)}</div>
 {(data.missingCount??0)>200&&<p className="text-sm">แสดงงานไม่เกิน 200 รายการต่อครั้ง เมื่อจัดการแล้วโหลดรายการถัดไป</p>}
 {selectedTask&&<form aria-label="สร้างลิงก์สำหรับรายการที่เลือก" className="space-y-3 rounded-xl bg-accent p-3" onSubmit={e=>{e.preventDefault();if(!taskConfirmed||!selectedTask||blocked)return;void call({action:'taskDraft',requestId:crypto.randomUUID(),taskKey:selectedTask.taskKey,providerUrl:taskUrl.trim(),publicTitle:taskTitle.trim(),sellerName:taskSeller.trim(),reason:'ตรวจสอบร้าน สินค้า ตัวเลือก และลิงก์จาก Shopee Affiliate Portal แล้ว',confirmed:true});}}>
 <p className="font-semibold">ร้าน {selectedTask.sellerId} · สินค้า {selectedTask.itemId} · ตัวเลือก {selectedTask.variantId}</p>
 <p className="text-sm">ช่องทาง: {selectedTask.channelRef} · บัญชี {data.accounts.find(a=>a.id===selectedTask.accountId)?.externalAccountRef??'ที่ตรวจสอบแล้ว'}</p>
 <div className="space-y-2 rounded-lg border border-border bg-surface p-3"><p className="text-xs font-semibold text-muted-foreground">ลิงก์สินค้าต้นฉบับ</p><p className="break-all text-sm"><code>{selectedTask.listingUrl}</code></p><div className="flex flex-wrap items-center gap-3"><Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>void copyTaskUrl(selectedTask.listingUrl)}>{copiedTaskUrl===selectedTask.listingUrl?'คัดลอกแล้ว ✓':'คัดลอกลิงก์ต้นฉบับ'}</Button><a href={selectedTask.listingUrl} target="_blank" rel="noopener noreferrer" className="underline text-action-ink">ตรวจสินค้าต้นทาง</a><a href="https://affiliate.shopee.co.th/" target="_blank" rel="noopener noreferrer" className="underline text-action-ink">สร้างลิงก์ใน Shopee Portal</a></div></div>
 <label className="block text-sm">ชื่อสินค้าจากหน้าร้าน<input required maxLength={160} className="admin-input mt-1" value={taskTitle} disabled={blocked} onChange={e=>{setTaskTitle(e.target.value);setTaskConfirmed(false);}}/></label>
 <label className="block text-sm">ชื่อร้านค้าจากหน้าร้าน<input required maxLength={160} className="admin-input mt-1" value={taskSeller} disabled={blocked} onChange={e=>{setTaskSeller(e.target.value);setTaskConfirmed(false);}}/></label>
 <label className="block text-sm">วาง Affiliate Link ที่สร้างแล้ว<textarea required rows={3} inputMode="url" autoComplete="off" autoCapitalize="off" spellCheck={false} className="admin-input mt-1 min-h-24 resize-y" value={taskUrl} disabled={blocked} onChange={e=>{setTaskUrl(e.target.value);setTaskConfirmed(false);}} placeholder="วางลิงก์ที่สร้างจาก Shopee Affiliate Portal"/></label><p className="text-xs text-muted-foreground">ตรวจปลายทางให้เป็นสินค้าร้านและตัวเลือกเดียวกับลิงก์ต้นฉบับก่อนบันทึก</p>
 <label className="flex gap-2 text-sm"><input type="checkbox" checked={taskConfirmed} disabled={blocked} onChange={e=>setTaskConfirmed(e.target.checked)}/>ตรวจร้าน สินค้า ตัวเลือก และบัญชีตรงกับรายการนี้แล้ว</label>
 <div className="flex flex-wrap gap-2"><Button disabled={blocked||!taskConfirmed||!taskTitle.trim()||!taskSeller.trim()||!taskUrl.trim()}>บันทึก Affiliate Link สำหรับรายการนี้</Button><Button type="button" className="admin-secondary" disabled={blocked} onClick={()=>clearTask()}>ปิดรายการ</Button></div>
 <p className="text-xs text-muted-foreground">เก็บเป็นฉบับร่างจนกว่าจะมีหลักฐานและสิทธิ์เปิดใช้งานครบถ้วน</p>
 </form>}
 </>}
 </section>}
 {section==='links'&&<>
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
 {initialOfferId&&!data.offers.some(o=>o.id===initialOfferId)&&<p role="status" className="text-sm">รายการที่ส่งต่อมายังไม่พร้อมสร้างลิงก์ ตรวจสอบหลักฐานร้านค้าก่อน</p>}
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
 </>}
 <p className="text-xs text-muted-foreground">แสดงล่าสุดไม่เกิน 200 รายการต่อชุด — รายงานและการจ่ายเงินจริงอยู่ที่ Shopee</p>
 </>}
 </section>;
}
