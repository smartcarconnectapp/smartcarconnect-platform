import {useRecentReorders} from './recent-reorders';
import {getSavedProductPending,retainSavedProductPending,clearSavedProductPending} from './saved-product-pending';
import {PurchaseHistory} from './purchase-history';
import {useContext,useEffect,useRef,useState} from 'react';
import type {MouseEvent} from 'react';
import {ClipboardPlus,Package,Car,House,Wrench,PawPrint,ShoppingBag,Shirt,Utensils,Monitor,Pencil,ArrowLeftRight,Bike,Smartphone,Headphones,Plug,Sprout,HeartPulse,Dumbbell,NotebookPen,Baby,Search,X} from 'lucide-react';
import {copiedProductUrl} from './clipboard-product';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {careSearch,matchesCare,type CareContext} from './care-context';
import {CuratedOffers} from './curated-offers';
import {NavigationContext,useNavigationGuard} from './navigation';
type Scope='VEHICLE'|'PERSONAL'|'UNCLASSIFIED';
const purchaseNoticeDate=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Bangkok'});
const categoryIcons={package:Package,car:Car,bike:Bike,monitor:Monitor,smartphone:Smartphone,headphones:Headphones,plug:Plug,house:House,sprout:Sprout,wrench:Wrench,shirt:Shirt,shopping:ShoppingBag,food:Utensils,heart:HeartPulse,pet:PawPrint,dumbbell:Dumbbell,notebook:NotebookPen,baby:Baby,generic:Package};
type IconKey=keyof typeof categoryIcons;
const iconLabels:Record<IconKey,string>={package:'อัตโนมัติ (ตามหมวดหมู่)',car:'รถยนต์',bike:'รถสองล้อ',monitor:'คอมพิวเตอร์',smartphone:'โทรศัพท์มือถือ',headphones:'เครื่องเสียง',plug:'เครื่องใช้ไฟฟ้า',house:'บ้าน',sprout:'การเกษตร',wrench:'เครื่องมือ',shirt:'เสื้อผ้า',shopping:'ช้อปปิ้ง',food:'อาหาร',heart:'สุขภาพ',pet:'สัตว์เลี้ยง',dumbbell:'กีฬา',notebook:'สำนักงาน',baby:'แม่และเด็ก',generic:'ทั่วไป (กล่อง)'};
type SavedCategory={id:string;name:string;iconKey:IconKey;revision:number};
type CategoryDraft={id?:string;name:string;iconKey:IconKey;revision?:number};
function readCategories(value:unknown):SavedCategory[]|null {if(!Array.isArray(value))return null;return value.every(c=>c&&typeof c.id==='string'&&typeof c.name==='string'&&Object.prototype.hasOwnProperty.call(categoryIcons,c.iconKey)&&Number.isInteger(c.revision)&&c.revision>0)?value:null;}
type OwnedVehicle={periodId:string;title:string};
type Comparable={title:string;brand:string;specification:string;offerId?:string};
type Comparison={group:string;basis:string;original:Comparable;alternatives:Comparable[]};
type PrivatePrice={id:string;amountThb:string;occurredAt:string};
type Item={linkIncomplete?:boolean;affiliateBound?:boolean;privatePurchaseHistory?:PrivatePrice[];compareAvailable?:boolean;vehiclePeriodId?:string|null;categoryId?:string|null;id:string;url:string;title:string|null;category:string|null;scope:Scope;revision:number;createdAt:string;clickCount:number;purchaseCount:number;lastPurchase:string|null;affiliateAvailable?:boolean};
type PublicSubmission={id:string;listingUrl:string;expiresAt:string};
function exactPublicListing(value:string):{sellerId:string;itemId:string;url:string}|null{
 try{const u=new URL(value.trim());if(u.protocol!=='https:'||!['shopee.co.th','www.shopee.co.th'].includes(u.hostname)||u.username||u.password||u.port)return null;
 const m=/^\/product\/([1-9][0-9]{0,29})\/([1-9][0-9]{0,29})\/?$/.exec(u.pathname);
 return m?{sellerId:m[1],itemId:m[2],url:'https://shopee.co.th/product/'+m[1]+'/'+m[2]}:null;}catch{return null;}
}
function readPublicSubmissions(value:unknown):PublicSubmission[]|null{
 return Array.isArray(value)&&value.every(x=>x&&typeof x.id==='string'&&typeof x.listingUrl==='string'&&exactPublicListing(x.listingUrl)?.url===x.listingUrl&&typeof x.expiresAt==='string'&&Number.isFinite(Date.parse(x.expiresAt)))?value:null;
}
type Payload=Record<string,unknown>;
const validCount=(n:number)=>Number.isSafeInteger(n)&&n>=0?n:0;
const timestamp=(value:string|null)=>{const n=value?Date.parse(value):NaN;return Number.isFinite(n)?n:0;};
const savedOrder=(a:Item,b:Item)=>{
 const aPurchased=validCount(a.purchaseCount)>0,bPurchased=validCount(b.purchaseCount)>0;
 return Number(bPurchased)-Number(aPurchased)||(aPurchased?timestamp(b.lastPurchase)-timestamp(a.lastPurchase):0)||timestamp(b.createdAt)-timestamp(a.createdAt)||a.id.localeCompare(b.id);
};
// Only transient memory; never persist URLs or private mutations in web storage.
export {clearSavedProductPending} from './saved-product-pending';
const control='w-full rounded-xl border border-border bg-surface px-3 py-3 text-base';
// Group existing free-text categories without changing stored user data.
const categoryKey=(category:string|null)=> (category??'').trim().normalize('NFC').toLocaleLowerCase('th-TH');
// Presets are suggestions only, not central taxonomy or seeded private categories.
const categoryPresets:[string,typeof Package][]=[
 ['รถยนต์และอะไหล่',Car],['รถจักรยานยนต์',Bike],
 ['คอมพิวเตอร์และอุปกรณ์ไอที',Monitor],['โทรศัพท์และอุปกรณ์มือถือ',Smartphone],
 ['เครื่องเสียงและอิเล็กทรอนิกส์',Headphones],['เครื่องใช้ไฟฟ้า',Plug],
 ['ของใช้ในบ้าน',House],['บ้านและสวน',House],['การเกษตร',Sprout],
 ['เครื่องมือและอุปกรณ์ช่าง',Wrench],['เสื้อผ้าและแฟชั่น',Shirt],
 ['ของใช้ส่วนตัวและความงาม',ShoppingBag],['อาหารและเครื่องดื่ม',Utensils],
 ['สุขภาพ',HeartPulse],['สัตว์เลี้ยง',PawPrint],['กีฬาและกิจกรรมกลางแจ้ง',Dumbbell],
 ['อุปกรณ์สำนักงาน',NotebookPen],['แม่และเด็ก',Baby],
];
const commonCategories=categoryPresets.map(([name])=>name);
const presetIcons=new Map(categoryPresets.map(([name,Icon])=>[categoryKey(name),Icon]));
// Preserve the legacy package key as automatic; all other keys are explicit
// stored choices, including generic for the box icon.
const defaultCategoryIcon=(name:string|null)=>presetIcons.get(categoryKey(name))??new Map([['เกษตร',Sprout],['อุปกรณ์อิเล็กทรอนิกส์',Monitor],['ของใช้ส่วนตัว',ShoppingBag]]).get(categoryKey(name))??Package;
const displayCategoryIcon=(name:string|null,key:IconKey)=>key==='package'?defaultCategoryIcon(name):categoryIcons[key];
// Choose an existing or recommended category first; free text is an explicit alternative.
function CategoryPicker({value,onChange,options,label,customLabel,required=false,disabled=false}:{value:string;onChange:(value:string)=>void;options:string[];label:string;customLabel:string;required?:boolean;disabled?:boolean}){
 const [custom,setCustom]=useState(false);
 const matched=options.find(name=>categoryKey(name)===categoryKey(value));
 const showCustom=custom||!!(value.trim()&&!matched);
 return <div className="space-y-2">
  <label className="block text-sm">{label}<select className={control} disabled={disabled} required={required} value={showCustom?'other':matched?'category:'+matched:''} onChange={e=>{const next=e.target.value;setCustom(next==='other');onChange(next.startsWith('category:')?next.slice(9):'');}}>
   <option value="">{required?'เลือกหมวดหมู่':'ยังไม่จัดหมวดหมู่'}</option>
   {options.map(name=><option key={categoryKey(name)} value={'category:'+name}>{name}</option>)}
   <option value="other">อื่น ๆ (ระบุเอง)</option>
  </select></label>
  {showCustom&&<label className="block text-sm">{customLabel}<input className={control} maxLength={60} required={required} disabled={disabled} value={value} onChange={e=>onChange(e.target.value)} placeholder="พิมพ์ชื่อหมวดหมู่"/></label>}
 </div>;
}
export function SavedProducts({access,initialUrl='',shareError=false,onShareConsumed,compact=false,careContext,onCloseCare}:{access:GarageAccess;initialUrl?:string;shareError?:boolean;onShareConsumed?:()=>void;compact?:boolean;careContext?:CareContext;onCloseCare?:()=>void}){
 const pendingAtRender=getSavedProductPending(access.accountId);
 const [items,setItems]=useState<Item[]>([]),[url,setUrl]=useState(initialUrl||(pendingAtRender?.action==='save'?String(pendingAtRender.url):'')),[query,setQuery]=useState(''),[edit,setEdit]=useState<Item|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(shareError?'ไม่พบลิงก์สินค้าที่รองรับ กรุณาวางลิงก์เอง':''),[pending,setPending]=useState<Payload|null>(()=>getSavedProductPending(access.accountId));
 const [publicSubmissions,setPublicSubmissions]=useState<PublicSubmission[]|null>(null);
 const [autoIntake,setAutoIntake]=useState<{enabled:boolean;history:boolean}|null>(null);
 const [reading,setReading]=useState(false),[manual,setManual]=useState(false);
 const [purchasePrice,setPurchasePrice]=useState('');
 const [careReady,setCareReady]=useState(false),[showVerified,setShowVerified]=useState(false);
 const recentReorders=useRecentReorders(access.accountId);
 const [selectedCategory,setSelectedCategory]=useState<string|null>(null),[naming,setNaming]=useState<Item|null>(null),[showTools,setShowTools]=useState(false),[affiliateDetailsOpen,setAffiliateDetailsOpen]=useState(false),[searchOpen,setSearchOpen]=useState(false),[reportConsentId,setReportConsentId]=useState<string|null>(null),[attemptedAffiliateIds,setAttemptedAffiliateIds]=useState<Set<string>>(()=>new Set());
 const [loaded,setLoaded]=useState(false),[historyRevision,setHistoryRevision]=useState(0);
 const [persistentCategories,setPersistentCategories]=useState<SavedCategory[]|null>(null),[manageCategories,setManageCategories]=useState(false),[categoryDraft,setCategoryDraft]=useState<CategoryDraft|null>(null);
 const [ownedVehicles,setOwnedVehicles]=useState<OwnedVehicle[]>([]),[comparison,setComparison]=useState<{itemId:string;data:Comparison}|null>(null);
 const {canLeave}=useContext(NavigationContext);
 const lock=useRef(false),clipboardLock=useRef(false),generation=useRef(0),controller=useRef<AbortController|null>(null),latest=useRef(access);
 latest.current=access;
 useNavigationGuard(busy||reading||!!pending||!!edit||!!categoryDraft||!!url.trim());
 function finishSave(rows:Item[],payload:Payload){const saved=rows.find(i=>i.url===payload.url);if(!saved)return false;setSelectedCategory(null);setQuery('');setUrl('');setManual(false);onShareConsumed?.();setMessage('บันทึกแล้ว');setNaming(saved.title?.trim()?null:saved);return true;}
 async function call(payload:Payload,onResolved?:(result:unknown)=>void){
  if(lock.current)return false;lock.current=true;setBusy(true);setMessage('');if(careContext&&payload.action==='list'){setCareReady(false);setShowVerified(false);}
  const mutation=!['list','export','compare','compareOpen'].includes(String(payload.action));
  if(mutation){retainSavedProductPending(access.accountId,payload);setPending(payload);}
  const clearPending=()=>{clearSavedProductPending(access.accountId);setPending(null);};
  const n=++generation.current,ctrl=new AbortController();controller.current=ctrl;
  const timer=setTimeout(()=>ctrl.abort(),15000);
  try{
   const r=await fetch('/api/saved-products',{method:'POST',headers:{Authorization:'Bearer '+latest.current.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal:ctrl.signal});
   const d=await r.json();
   if(r.status===409&&payload.action==='save'&&d.error==='saved_product_conflict'){
    const check=await fetch('/api/saved-products',{method:'POST',headers:{Authorization:'Bearer '+latest.current.token,'Content-Type':'application/json'},body:JSON.stringify({action:'list'}),cache:'no-store',signal:ctrl.signal});
    const found=await check.json();if(n!==generation.current)return false;
    if(check.ok&&found.status==='ready'&&Array.isArray(found.items)&&found.items.some((i:Item)=>i.url===payload.url)){setItems(found.items);setLoaded(true);setPublicSubmissions(readPublicSubmissions(found.publicSubmissions));setAutoIntake(found.legacyAutoIntakeConsent===true||found.autoIntakeEnabled===true?{enabled:true,history:found.autoIntakeHistoryEnabled===true}:null);setPersistentCategories(readCategories(found.categories));setOwnedVehicles(Array.isArray(found.ownedVehicles)?found.ownedVehicles:[]);clearPending();return finishSave(found.items,payload);}
   }
   if(n!==generation.current)return false;
   if(!r.ok){
    if(r.status===401||r.status===403){setCareReady(false);setShowVerified(false);setItems([]);setLoaded(false);setPublicSubmissions(null);setAutoIntake(null);setComparison(null);setOwnedVehicles([]);setPersistentCategories(null);setCategoryDraft(null);setManageCategories(false);clearPending();setMessage('ไม่สามารถเข้าถึงข้อมูล กรุณาตรวจสอบบัญชี');}
    else if(r.status===400||r.status===409){clearPending();setMessage(d.error==='saved_product_limit'?'รายการเต็ม (200 รายการ) กรุณาลบรายการที่ไม่ใช้':r.status===400?'ตรวจสอบลิงก์ Shopee หรือ Lazada และข้อมูลที่กรอก':'อาจมีรายการเดิมในอีกพื้นที่ หรือข้อมูลเปลี่ยนแปลง กรุณาตรวจรายการล่าสุด');}
    else throw Error('unavailable');
    return false;
   }
   if(d.status!=='ready'||!Array.isArray(d.items))throw Error('invalid response');
   if(payload.action==='export'){
    const blob=new Blob([JSON.stringify({exportedAt:d.exportedAt,items:d.items,...(Array.isArray(d.categories)?{categories:d.categories}:{}),...(Array.isArray(d.publicSubmissions)?{publicSubmissions:d.publicSubmissions}:{}),...(Array.isArray(d.autoPublicSubmissions)?{autoPublicSubmissions:d.autoPublicSubmissions,autoIntakeEnabled:d.autoIntakeEnabled,autoIntakeHistoryEnabled:d.autoIntakeHistoryEnabled}:{})},null,2)],{type:'application/json'});
    const href=URL.createObjectURL(blob),anchor=document.createElement('a');anchor.href=href;anchor.download='smartcarconnect-saved-products.json';anchor.click();setTimeout(()=>URL.revokeObjectURL(href),1000);setMessage('ส่งออกข้อมูลสินค้าส่วนตัวแล้ว');return true;
   }
   if(['list','confirmPurchase','remove','edit'].includes(String(payload.action)))setHistoryRevision(n=>n+1);
   const serverCategories=readCategories(d.categories);const serverSubmissions=readPublicSubmissions(d.publicSubmissions);setPublicSubmissions(serverSubmissions);setAutoIntake(d.legacyAutoIntakeConsent===true||d.autoIntakeEnabled===true?{enabled:true,history:d.autoIntakeHistoryEnabled===true}:null);setItems(d.items);setLoaded(true);setPersistentCategories(serverCategories);setOwnedVehicles(Array.isArray(d.ownedVehicles)?d.ownedVehicles:[]);
   if(payload.action==='save'&&!finishSave(d.items,payload))throw Error('saved item missing');
   if(payload.action==='list'&&pending){
    let confirmed=false;
    if(pending.action==='save')confirmed=finishSave(d.items,pending);
    if(pending.action==='edit'&&typeof pending.url==='string'){
     confirmed=d.items.some((i:Item)=>i.id===pending.id&&i.revision===Number(pending.expectedRevision)+1&&i.url===pending.url&&i.title===(String(pending.title??'').trim()||null)&&categoryKey(i.category)===categoryKey(String(pending.category??''))&&i.scope===pending.scope);
     if(confirmed){setEdit(null);setNaming(null);setComparison(null);setSelectedCategory(null);setMessage('แก้ไขแล้ว');}
    }
    if(pending.action==='submitPublicListing')confirmed=!!serverSubmissions?.some(x=>x.id===pending.requestId);
    if(pending.action==='confirmPurchase'&&pending.privatePurchasePriceThb!==undefined)confirmed=d.items.some((i:Item)=>i.id===pending.id&&i.privatePurchaseHistory?.some(h=>h.id===pending.requestId&&Number(h.amountThb)===Number(pending.privatePurchasePriceThb)));
    if(pending.action==='withdrawPublicListing')confirmed=serverSubmissions!==null&&!serverSubmissions.some(x=>x.id===pending.id);
    if(confirmed&&(pending.action==='submitPublicListing'||pending.action==='withdrawPublicListing'))setMessage('ตรวจสอบคำขอสาธารณะแล้ว');
    if(pending.action==='autoIntakeGrant')confirmed=Array.isArray(d.autoIntakeGrantIds)&&d.autoIntakeGrantIds.includes(pending.requestId);
    if(pending.action==='autoIntakeRevoke')confirmed=d.autoIntakeEnabled===false;
    if(pending.action==='categoryCreate')confirmed=!!serverCategories?.some(c=>c.id===pending.requestId&&c.name===pending.name&&c.iconKey===pending.iconKey);
    if(pending.action==='categoryEdit')confirmed=!!serverCategories?.some(c=>c.id===pending.id&&c.name===pending.name&&c.iconKey===pending.iconKey&&c.revision===Number(pending.expectedRevision)+1);
    if(pending.action==='categoryRemove')confirmed=serverCategories!==null&&!serverCategories.some(c=>c.id===pending.id);
    if(!confirmed){setMessage('ยังยืนยันคำขอก่อนหน้าไม่ได้ กรุณาลองคำขอเดิม');return false;}
    if(pending.action==='confirmPurchase'&&confirmed){recentReorders.clear(pending.id);setPurchasePrice('');setEdit(null);setMessage('บันทึกว่าซื้อแล้ว · รอตรวจสอบ');}
    if(String(pending.action).startsWith('category')){setCategoryDraft(null);setSelectedCategory(null);setMessage('จัดการหมวดหมู่แล้ว');}
   }
   clearPending();
   if(String(payload.action).startsWith('category')){setCategoryDraft(null);setSelectedCategory(null);setMessage('จัดการหมวดหมู่แล้ว');}
   if(payload.action==='edit'||payload.action==='vehicleAssociation'){setComparison(null);setSelectedCategory(null);setEdit(null);setNaming(null);setMessage('แก้ไขแล้ว');}
   if(payload.action==='remove'){recentReorders.clear(payload.id);setEdit(null);setNaming(null);}
   if(payload.action==='remove')setMessage('นำรายการออกแล้ว');
   if(payload.action==='autoIntakeGrant'||payload.action==='autoIntakeRevoke'){setMessage('บันทึกการตั้งค่าความเป็นส่วนตัวแล้ว');}
   if(payload.action==='withdrawPublicListing')setMessage('ถอนคำขอแล้ว');
   if(payload.action==='confirmPurchase'){recentReorders.clear(payload.id);setPurchasePrice('');setEdit(null);setMessage('บันทึกว่าซื้อแล้ว · รอตรวจสอบ');}
   if(payload.action==='reportLink'){setReportConsentId(null);setMessage(d.reportAlreadyOpen===true?'รายการนี้มีรายงานปัญหาที่กำลังตรวจสอบอยู่แล้ว':'ส่งรายงานปัญหาลิงก์แล้ว ทีมงานจะตรวจสอบ');}
   if(careContext){setCareReady(true);const admitted=careContext.accountId===access.accountId&&Array.isArray(d.ownedVehicles)&&d.ownedVehicles.some((v:OwnedVehicle)=>v?.periodId===careContext.periodId);if(!admitted)setShowVerified(false);if(payload.action==='click'&&(!admitted||!d.items.some((i:Item)=>i.id===payload.id&&matchesCare(careContext,i)))){setMessage('ไม่สามารถยืนยันสิทธิ์รถหรือสินค้ารายการนี้ กรุณาตรวจสอบรายการล่าสุด');return false;}}
   if(payload.action==='click')onResolved?.(d.reorder);
   if(payload.action==='compare'||payload.action==='compareOpen')onResolved?.(d.comparison);
   return true;
  }catch{if(n===generation.current){setMessage(payload.action==='list'?'โหลดรายการไม่ได้ กรุณาลองใหม่':'ยังยืนยันผลไม่ได้ กรุณาลองคำขอเดิมหรือโหลดรายการเพื่อกระทบยอด');if(mutation)setPending(payload);}return false;}
  finally{clearTimeout(timer);if(n===generation.current){lock.current=false;setBusy(false);}}
 }
 // Keep the same account-scoped component mounted when moving between Home and Saved.
 useEffect(()=>{setAttemptedAffiliateIds(new Set());setReportConsentId(null);if(getSavedProductPending(access.accountId))setMessage('มีคำขอก่อนหน้าที่ยังต้องตรวจผล');return()=>{generation.current++;controller.current?.abort();lock.current=false;clipboardLock.current=false;};},[access.accountId]);
 useEffect(()=>{if(!compact&&!getSavedProductPending(access.accountId))void call({action:'list'});},[access.accountId,compact]);
 async function readEditLink(){
  if(lock.current||clipboardLock.current||pending||!edit)return;
  clipboardLock.current=true;setReading(true);setMessage('');
  const n=generation.current,account=access.accountId,itemId=edit.id;
  try{
   if(!navigator.clipboard?.readText)throw Error('unsupported');
   const next=copiedProductUrl(await navigator.clipboard.readText());
   if(n!==generation.current||latest.current.accountId!==account)return;
   if(!next){setMessage('ไม่พบลิงก์ Shopee หรือ Lazada เพียงรายการเดียว กรุณาวางลิงก์เอง');return;}
   setEdit(current=>current?.id===itemId?{...current,url:next}:current);
  }catch{if(n===generation.current)setMessage('อ่านลิงก์ที่คัดลอกไม่ได้ กรุณาวางลิงก์เอง');}
  finally{clipboardLock.current=false;setReading(false);}
 }
 async function quickCapture(){
  if(lock.current||clipboardLock.current||pending||edit||naming||categoryDraft||url.trim()||(compact&&!canLeave()))return;
  clipboardLock.current=true;setReading(true);setMessage('');
  const n=generation.current;const currentAccount=access.accountId;
  try{
   // Invoke the browser API directly in the trusted click handler, before any await.
   if(!navigator.clipboard?.readText)throw Error('unsupported');
   const copied=await navigator.clipboard.readText();
   if(n!==generation.current||latest.current.accountId!==currentAccount)return;
   const productUrl=copiedProductUrl(copied);
   if(!productUrl){setManual(true);setMessage('ไม่พบลิงก์ Shopee หรือ Lazada เพียงรายการเดียว กรุณาวางลิงก์สินค้าที่ต้องการ');return;}
   // M16 legacy scope is a compatibility value, not a user-selected category.
   await saveLink(productUrl);
  }catch{if(n===generation.current){setManual(true);setMessage('อ่านลิงก์ที่คัดลอกไม่ได้ กรุณาวางลิงก์ด้วยตนเอง');}}
  finally{clipboardLock.current=false;setReading(false);}
 }

 // Resolve the current server policy on every ordinary reorder, including a blocked popup.
 function navigateResolved(payload:Payload,item:Item,purchasePromptClickedAt?:number){
  const popup=window.open('about:blank','_blank');
  if(popup)popup.opener=null;
  const account=access.accountId;
  void call(payload,result=>{
   if(latest.current.accountId!==account||popup?.closed)return;
   const r=result as {originalUrl?:unknown;effectiveUrl?:unknown;source?:unknown;disclosure?:unknown}|undefined;
   if(r?.originalUrl!==item.url){if(popup&&!popup.closed)popup.close();setMessage('ไม่สามารถยืนยันปลายทางซื้อซ้ำ กรุณาลองอีกครั้ง');return;}
   let destination:string|undefined;
   if(r.source==='ORIGINAL'&&r.effectiveUrl===item.url)destination=item.url;
   if(!payload.preferOriginal&&r.source==='AFFILIATE'&&typeof r.effectiveUrl==='string'
    &&/^https:\/\/(s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}$/.test(r.effectiveUrl)&&typeof r.disclosure==='string'&&r.disclosure.trim())destination=r.effectiveUrl;
   if(!destination){if(popup&&!popup.closed)popup.close();setMessage('ไม่สามารถยืนยันปลายทางซื้อซ้ำ กรุณาลองอีกครั้ง');return;}
   // Only reveal the report action after the current server resolver has actually sent this item through an eligible Affiliate route.
   if(r.source==='AFFILIATE')setAttemptedAffiliateIds(current=>new Set(current).add(item.id));
   const doc=popup?.document??document;
   const a=doc.createElement('a');a.href=destination;a.rel='noopener noreferrer';a.referrerPolicy='no-referrer';a.target='_self';doc.body.append(a);a.click();a.remove();
   if(purchasePromptClickedAt!==undefined)recentReorders.remember(item.id,purchasePromptClickedAt);
  }).then(ok=>{if(!ok&&popup&&!popup.closed)popup.close();});
 }
 function reorder(e:MouseEvent<HTMLAnchorElement>,item:Item,preferOriginal=false){
  if(busy||reading||pending||lock.current){e.preventDefault();return;}
  const clickedAt=Date.now();
  // Deliberate secondary original choice and browser-native modified navigation remain original.
  if(preferOriginal||e.button!==0||e.ctrlKey||e.metaKey||e.shiftKey||e.altKey){
   const account=access.accountId;
   void call({action:'click',id:item.id,requestId:crypto.randomUUID(),preferOriginal:true}).then(ok=>{if(ok&&!preferOriginal&&latest.current.accountId===account)recentReorders.remember(item.id,clickedAt);});return;
  }
  e.preventDefault();
  navigateResolved({action:'click',id:item.id,requestId:crypto.randomUUID(),preferOriginal:false},item,clickedAt);
 }
 function viewComparison(item:Item){
  setComparison(null);
  void call({action:'compare',id:item.id},result=>{
   const c=result as Comparison|null;
   if(c&&typeof c.group==='string'&&typeof c.basis==='string'&&c.original&&Array.isArray(c.alternatives)&&c.alternatives.length)setComparison({itemId:item.id,data:c});
   else setMessage('ยังไม่มีสินค้าทางเลือกที่ผ่านการตรวจสอบ');
  });
 }
 function openAlternative(itemId:string,offerId:string){
  const popup=window.open('about:blank','_blank');if(popup)popup.opener=null;
  const account=access.accountId;
  void call({action:'compareOpen',id:itemId,offerId},result=>{
   if(latest.current.accountId!==account||popup?.closed)return;
   const r=result as {destination?:unknown;disclosure?:unknown}|null;
   if(typeof r?.destination!=='string'||!/^https:\/\/(s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}$/.test(r.destination)||typeof r.disclosure!=='string'||!r.disclosure.trim()){
    if(popup&&!popup.closed)popup.close();setMessage('สินค้าทางเลือกนี้ยังไม่พร้อมใช้งาน');return;
   }
   const doc=popup?.document??document;const a=doc.createElement('a');a.href=r.destination;a.rel='noopener noreferrer';a.referrerPolicy='no-referrer';a.target='_self';doc.body.append(a);a.click();a.remove();
  }).then(ok=>{if(!ok&&popup&&!popup.closed)popup.close();});
 }
 function retryPending(payload:Payload){
  const item=payload.action==='click'?items.find(i=>i.id===payload.id):undefined;
  if(item&&(careContext||!payload.preferOriginal)){if(careContext&&(!careReady||!ownedVehicles.some(v=>v.periodId===careContext.periodId)||!matchesCare(careContext,item))){setMessage('กรุณาตรวจสอบรายการล่าสุดก่อนลองอีกครั้ง');return;}navigateResolved(payload,item);return;}
  void call(payload);
 }
 const groups=new Map<string,string>();
 for(const c of persistentCategories??[])groups.set(categoryKey(c.name),c.name);
 for(const i of items){const key=categoryKey(i.category);if(key&&!groups.has(key))groups.set(key,i.category!.trim());}
 const categories=[...groups.entries()].sort((a,b)=>a[1].localeCompare(b[1],'th'));
 const activeCategory=selectedCategory===null||selectedCategory===''||groups.has(selectedCategory)?selectedCategory:null;
 const term=categoryKey(query);
 // Only periods positively admitted by the existing owner-only response are selectable.
 const visible=items.filter(i=>(activeCategory===null||categoryKey(i.category)===activeCategory)&&[i.title,i.category].some(x=>categoryKey(x).includes(term))).sort(savedOrder);
 const suggestions=new Map(commonCategories.map(label=>[categoryKey(label),label]));for(const [key,label] of groups)suggestions.set(key,label);
 const blocked=busy||reading||!!pending;
 function saveLink(original:string){
  if(lock.current||pending||edit||naming||categoryDraft)return Promise.resolve(false);
  if(copiedProductUrl(original)!==original){setMessage('ตรวจสอบลิงก์ Shopee หรือ Lazada ที่ต้องการบันทึก');return Promise.resolve(false);}
  const existing=items.find(i=>i.url===original);
  return call({action:'save',requestId:crypto.randomUUID(),url:original,scope:existing?.scope??'UNCLASSIFIED'});
 }
 function cancelCapture(){if(blocked||lock.current)return;setUrl('');setManual(false);setMessage('');onShareConsumed?.();}
 function iconFor(item:Item){const c=persistentCategories?.find(c=>c.id===item.categoryId);if(c)return displayCategoryIcon(c.name,c.iconKey);const key=categoryKey(item.category);const preset=presetIcons.get(key);if(preset)return preset;if(/รถ|น้ำมันเครื่อง|อะไหล่/.test(key))return Car;if(/บ้าน|สวน/.test(key))return House;if(/ช่าง|เครื่องมือ/.test(key))return Wrench;if(/สัตว์|แมว|สุนัข/.test(key))return PawPrint;if(/เสื้อ|แฟชั่น/.test(key))return Shirt;if(/อาหาร|เครื่องดื่ม/.test(key))return Utensils;if(/อิเล็กทรอนิกส์|คอมพิวเตอร์/.test(key))return Monitor;if(key)return ShoppingBag;return Package;}
 if(careContext){
  const search=careSearch(careContext.taskCode);
  const admitted=careReady&&careContext.accountId===access.accountId&&ownedVehicles.some(v=>v?.periodId===careContext.periodId);
  const rows=admitted?items.filter(i=>matchesCare(careContext,i)):[];
  const open=(item:Item,preferOriginal:boolean)=>{if(!admitted||blocked||!matchesCare(careContext,item))return;navigateResolved({action:'click',id:item.id,requestId:crypto.randomUUID(),preferOriginal},item);};
  return <section aria-label="สินค้าที่บันทึกสำหรับงานดูแลรถ" className="space-y-3 rounded-2xl border border-border bg-surface p-4">
   <Button type="button" className="bg-surface text-action-ink ring-1 ring-border" disabled={blocked} onClick={onCloseCare}>กลับแผนดูแลรถ</Button>
   <h1 className="text-lg font-semibold">สินค้าที่บันทึกสำหรับงานนี้</h1><p className="text-sm">{careContext.vehicleName} · {careContext.taskName}</p>
   <p className="text-sm text-muted-foreground">ค้นหาจากชื่อหรือหมวดหมู่ในรายการส่วนตัวที่ผูกกับรถคันนี้เท่านั้น ไม่ใช่การแนะนำหรือยืนยันความเข้ากันได้ กรุณาตรวจสอบสเปกกับคู่มือหรือผู้เชี่ยวชาญก่อนซื้อ</p>
   {message&&<p role="status" className="text-sm">{message}</p>}
   {pending&&<div className="flex flex-wrap gap-2"><Button disabled={busy} onClick={()=>retryPending(pending)}>ลองคำขอเดิม</Button><Button disabled={busy} onClick={()=>void call({action:'list'})}>ตรวจรายการล่าสุด</Button></div>}
   {!pending&&<Button type="button" disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void call({action:'list'})}>อัปเดตรายการ</Button>}
   {!careReady?<p className="text-sm">{busy?'กำลังโหลดรายการ…':'ยังไม่ได้รับรายการจากระบบ'}</p>:!admitted?<p role="status">ไม่สามารถยืนยันสิทธิ์รถคันนี้ในปัจจุบัน</p>:!rows.length?<p role="status">ไม่พบสินค้าที่บันทึกและตรงกับคำค้นสำหรับงานนี้</p>:<>
    <p className="text-xs text-muted-foreground">ปุ่มซื้อซ้ำอาจเปิดผ่านลิงก์ Affiliate ที่แพลตฟอร์มได้รับค่าคอมมิชชัน</p>
    <div className="divide-y divide-border rounded-xl border border-border">{rows.map(i=><article key={i.id} className="min-w-0 space-y-1 p-2"><div className="flex min-w-0 items-center gap-2"><span className="min-w-0 flex-1 break-words text-sm font-medium">{i.title?.trim()||'สินค้าที่ยังไม่มีชื่อ'}</span><Button type="button" disabled={blocked} aria-label={'ซื้อซ้ำ '+(i.title||'สินค้าที่ยังไม่มีชื่อ')} onClick={()=>open(i,false)}>ซื้อซ้ำ</Button></div><p className="text-xs text-muted-foreground">ยังไม่ยืนยันความเข้ากันได้</p><button type="button" disabled={blocked} className="min-h-11 text-sm text-action-ink underline" aria-label={'เปิดลิงก์ต้นฉบับ '+(i.title||'สินค้าที่ยังไม่มีชื่อ')} onClick={()=>open(i,true)}>เปิดลิงก์ต้นฉบับ</button></article>)}</div>
   </>}
   {admitted&&search?.category&&<><Button type="button" disabled={blocked} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>setShowVerified(v=>!v)}>{showVerified?'ปิดการตรวจสินค้าตรงรุ่น':'ตรวจสินค้าที่มีหลักฐานตรงรุ่น'}</Button>{showVerified&&<CuratedOffers access={access} vehicleId={careContext.vehicleId} initialCategory={search.category}/>}</>}
  </section>;
 }
 const captureDisabled=blocked||!!edit||!!naming||!!categoryDraft||!!url.trim();
 const showSection=!compact||manual||!!url||!!message||!!pending||!!naming;
 return <>
  {showSection&&<section className={compact?'space-y-2 rounded-2xl border border-border bg-surface p-3':'min-w-0 space-y-3'} aria-label={compact?'บันทึกสินค้าด่วน':'สินค้าที่บันทึก'}>
  {!compact&&<>
   <h1 className="text-xl font-bold">สินค้าที่บันทึก</h1>
   <section aria-label="เพิ่มสินค้า" className="space-y-2 rounded-2xl border border-border bg-accent p-3">
    <div className="space-y-1"><h2 className="text-base font-semibold">บันทึกไว้ ซื้อซ้ำง่ายขึ้น</h2><p className="text-sm leading-snug">เก็บสินค้าที่สนใจ แล้วกลับมาซื้อเมื่อสะดวก</p></div>
    <button type="button" className="min-h-8 text-xs font-medium text-action-ink underline underline-offset-2" aria-expanded={affiliateDetailsOpen} aria-controls="saved-products-affiliate-details" onClick={()=>setAffiliateDetailsOpen(v=>!v)}>{affiliateDetailsOpen?'ซ่อนรายละเอียด':'อ่านเพิ่มเติม'}</button>
    {affiliateDetailsOpen&&<p id="saved-products-affiliate-details" className="text-xs leading-relaxed text-muted-foreground">เมื่อคุณซื้อผ่านลิงก์ Affiliate ที่ระบบแสดง SmartCarConnect อาจได้รับค่าคอมมิชชันจากร้านค้าหรือแพลตฟอร์ม ซึ่งช่วยสนับสนุนการพัฒนาแอป การบันทึกสินค้าไม่ใช่การสั่งซื้อ และคุณไม่จำเป็นต้องซื้อ</p>}
    <Button type="button" aria-label="เพิ่มสินค้า" className="min-h-11 w-full" disabled={captureDisabled} onClick={()=>void quickCapture()}><ClipboardPlus size={18}/>{reading?'กำลังอ่านลิงก์…':'＋ เพิ่มสินค้า'}</Button>
   </section>
  </>}
{!compact&&<PurchaseHistory key={access.accountId} token={access.token} revision={historyRevision}/>}
  {(manual||!!url)&&<form className="space-y-2 rounded-xl border border-border bg-surface p-3" onSubmit={e=>{e.preventDefault();void saveLink(url.trim());}}>
   <label className="block text-sm font-medium">วางลิงก์สินค้า<input className={control} required value={url} maxLength={2000} inputMode="url" placeholder="https://shopee.co.th/..." onChange={e=>setUrl(e.target.value)} disabled={blocked}/></label>
   <div className="flex gap-2"><Button disabled={blocked||!!edit||!!naming||!!categoryDraft||!url.trim()}>บันทึกสินค้า</Button><Button type="button" className="bg-surface text-action-ink ring-1 ring-border" disabled={blocked} onClick={cancelCapture}>ยกเลิก</Button></div>
  </form>}
  {message&&<p role="status" className="rounded-xl bg-accent p-3 text-sm">{message}</p>}
  {pending&&<div className="space-y-2"><Button disabled={busy} onClick={()=>retryPending(pending)}>ลองคำขอเดิม</Button><Button disabled={busy} onClick={()=>void call({action:'list'})}>ตรวจรายการล่าสุด</Button></div>}
  {naming&&<form aria-label="ตั้งชื่อหลังบันทึกสินค้า" className="space-y-2 rounded-xl border border-border bg-surface p-3" onSubmit={e=>{e.preventDefault();if(naming.title?.trim())void call({action:'edit',id:naming.id,expectedRevision:naming.revision,title:naming.title.trim(),category:naming.category??'',scope:naming.scope});}}>
   <p className="text-sm font-semibold">บันทึกลิงก์แล้ว กรุณาตั้งชื่อสินค้า</p>
   <label className="block text-sm">ชื่อสินค้า<input autoFocus required className={control} maxLength={160} value={naming.title??''} disabled={blocked} onChange={e=>setNaming({...naming,title:e.target.value})}/></label>
   <div className="flex gap-2"><Button disabled={blocked||!naming.title?.trim()}>บันทึกชื่อ</Button><Button type="button" className="bg-surface text-action-ink ring-1 ring-border" disabled={blocked} onClick={()=>setNaming(null)}>ไว้ภายหลัง</Button></div>
  </form>}
  {!compact&&comparison&&<section aria-label="เปรียบเทียบสินค้า" className="space-y-3 rounded-xl border border-border bg-surface p-3"><div className="flex items-center justify-between gap-2"><h2 className="font-semibold">เปรียบเทียบสินค้า — {comparison.data.group}</h2><button type="button" className="min-h-11 shrink-0 px-2 text-action-ink" disabled={blocked} onClick={()=>setComparison(null)}>ปิด</button></div><p className="text-sm">{comparison.data.basis}</p><div className="rounded-lg border border-border p-3"><p className="text-xs text-action-ink">สินค้าเดิม</p><p className="font-semibold">{comparison.data.original.title}</p><p className="text-sm">{comparison.data.original.brand} · {comparison.data.original.specification}</p></div>{comparison.data.alternatives.map(a=><article key={a.offerId} className="space-y-1 rounded-lg border border-border p-3"><p className="font-semibold">{a.title}</p><p className="text-sm">{a.brand} · {a.specification}</p><Button type="button" disabled={blocked||!a.offerId} onClick={()=>a.offerId&&openAlternative(comparison.itemId,a.offerId)}>เลือกสินค้านี้</Button></article>)}<p className="text-xs">ตรวจสอบราคาและรายละเอียดล่าสุดที่ร้านค้า แพลตฟอร์มอาจได้รับค่าคอมมิชชันจากลิงก์</p></section>}
  {!compact&&<>
    <div className="space-y-1" aria-label="ค้นหาและกรองสินค้าที่บันทึก">
     <div className="flex min-w-0 items-center gap-2">
      {searchOpen?<div className="relative min-w-0 flex-1">
       <Search size={16} className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-muted-foreground" aria-hidden="true"/>
       <input autoFocus style={{height:40,minHeight:0}} className="h-10 min-h-0 w-full min-w-0 rounded-xl border border-border bg-surface py-2 pl-9 pr-9 text-sm" aria-label="ค้นหาสินค้าที่บันทึก" disabled={blocked||!!edit} placeholder="ค้นหาสินค้า" value={query} onChange={e=>setQuery(e.target.value)}/>
       {query&&<button type="button" aria-label="ล้างคำค้น" disabled={blocked||!!edit} className="absolute right-0 top-0 inline-flex h-10 w-9 items-center justify-center rounded-xl text-action-ink" onClick={()=>setQuery('')}><X size={16} aria-hidden="true"/></button>}
      </div>:<button type="button" aria-label="ค้นหาสินค้า" aria-expanded={false} disabled={blocked||!!edit} className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-border bg-surface text-action-ink" onClick={()=>setSearchOpen(true)}><Search size={19} aria-hidden="true"/></button>}
      {searchOpen&&<button type="button" aria-label="ปิดช่องค้นหา" disabled={blocked||!!edit} className="inline-flex h-10 w-9 shrink-0 items-center justify-center rounded-xl text-action-ink" onClick={()=>{setQuery('');setSearchOpen(false);}}><X size={17} aria-hidden="true"/></button>}
      <select style={{height:40,minHeight:0}} className="h-10 min-h-0 w-32 max-w-[48%] min-w-0 shrink-0 rounded-xl border border-border bg-surface px-2 text-xs text-action-ink" aria-label="หมวดหมู่สินค้า" value={activeCategory===null?'all':'category:'+activeCategory} disabled={blocked||!!edit} onChange={e=>setSelectedCategory(e.target.value==='all'?null:e.target.value.slice(9))}><option value="all">ทุกหมวด</option><option value="category:">ยังไม่จัดหมวด</option>{categories.map(([key,label])=><option key={key} value={'category:'+key}>{label}</option>)}</select>
     </div>
     {loaded&&<p className="text-xs text-muted-foreground" aria-live="polite">{visible.length} / {items.length} รายการ</p>}
    </div>
   {persistentCategories!==null&&<><button type="button" aria-expanded={manageCategories} disabled={blocked||!!edit||!!naming||!!categoryDraft} className="min-h-11 text-sm text-action-ink underline" onClick={()=>setManageCategories(!manageCategories)}>จัดการหมวดหมู่</button>
    {manageCategories&&<section aria-label="จัดการหมวดหมู่ส่วนตัว" className="space-y-2 rounded-xl border border-border bg-surface p-3">
     {!categoryDraft&&<Button type="button" disabled={blocked||!!edit||!!naming} onClick={()=>setCategoryDraft({name:'',iconKey:'package'})}>สร้างหมวดหมู่</Button>}
     {persistentCategories.map(c=>{const Icon=displayCategoryIcon(c.name,c.iconKey);return <div key={c.id} className="flex min-w-0 items-center gap-2"><Icon size={20} className="shrink-0 text-action-ink" aria-hidden="true"/><span className="min-w-0 flex-1 truncate text-sm">{c.name}</span><button type="button" className="min-h-11 px-2 text-sm text-action-ink" disabled={blocked||!!categoryDraft||!!edit||!!naming} aria-label={'แก้ไขหมวดหมู่ '+c.name} onClick={()=>setCategoryDraft({...c})}>แก้ไข</button></div>})}
     {categoryDraft&&<form aria-label="ข้อมูลหมวดหมู่" className="space-y-2" onSubmit={e=>{e.preventDefault();const name=categoryDraft.name.trim();if(!name)return;void call(categoryDraft.id?{action:'categoryEdit',id:categoryDraft.id,expectedRevision:categoryDraft.revision,name,iconKey:categoryDraft.iconKey}:{action:'categoryCreate',requestId:crypto.randomUUID(),name,iconKey:categoryDraft.iconKey});}}>
      <CategoryPicker label="เลือกชื่อหมวดหมู่" customLabel="ชื่อหมวดหมู่" required disabled={blocked} value={categoryDraft.name} options={[...suggestions.values()].filter(name=>!persistentCategories.some(c=>c.id!==categoryDraft.id&&categoryKey(c.name)===categoryKey(name)))} onChange={name=>setCategoryDraft({...categoryDraft,name})}/>
      <fieldset disabled={blocked}><legend className="text-sm">เลือกไอคอน</legend><div className="grid grid-cols-5 gap-1">{(Object.keys(categoryIcons) as IconKey[]).map(key=>{const Icon=displayCategoryIcon(categoryDraft.name,key);return <button key={key} type="button" aria-label={iconLabels[key]} aria-pressed={categoryDraft.iconKey===key} className={'flex min-h-11 flex-col items-center justify-center rounded-lg border '+(categoryDraft.iconKey===key?'border-primary bg-accent text-action-ink':'border-border text-action-ink')} onClick={()=>setCategoryDraft({...categoryDraft,iconKey:key})}><Icon size={20} aria-hidden="true"/>{key==='package'&&<span className="text-[10px] leading-tight">อัตโนมัติ</span>}</button>})}</div></fieldset>
      <div className="flex flex-wrap gap-2"><Button disabled={blocked||!categoryDraft.name.trim()}>บันทึกหมวดหมู่</Button><Button type="button" disabled={blocked} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>setCategoryDraft(null)}>ยกเลิก</Button>{categoryDraft.id&&<Button type="button" disabled={blocked} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(window.confirm('ลบหมวดหมู่นี้? สินค้าจะยังอยู่ในรายการทั้งหมด'))void call({action:'categoryRemove',id:categoryDraft.id,expectedRevision:categoryDraft.revision});}}>ลบหมวดหมู่</Button>}</div>
     </form>}
    </section>}
   </>}
   {!visible.length&&<p className="rounded-xl bg-accent p-3 text-sm">{busy?'กำลังโหลด…':!loaded?'ยังไม่ได้รับรายการจากระบบ':items.length?'ไม่พบสินค้าที่ตรงกับตัวกรอง':'ยังไม่มีรายการ'}</p>}
   <div className="divide-y divide-border rounded-xl border border-border bg-surface">{visible.map(i=>{const Icon=iconFor(i),affiliateReady=i.affiliateAvailable===true&&!i.linkIncomplete,affiliateBound=i.affiliateBound===true&&!i.linkIncomplete;return <article key={i.id} data-affiliate-ready={affiliateReady?'true':undefined} data-affiliate-bound={affiliateBound?'true':undefined} className={`min-w-0 border-l-4 ${affiliateReady||affiliateBound?'border-l-primary bg-accent':'border-l-transparent bg-slate-50'}`}>
    <div className="flex min-w-0 items-center gap-1 px-2">
     {i.linkIncomplete?<span className="min-w-0 flex-1 truncate py-3 text-sm font-medium">{i.title?.trim()||'กรุณาตั้งชื่อสินค้า'}</span>:<a href={i.url} target="_blank" rel="noopener noreferrer" aria-disabled={blocked} aria-label={(affiliateReady?'ซื้อซ้ำผ่าน Affiliate':'ซื้อซ้ำ')+' '+(i.title||'สินค้าที่ยังไม่มีชื่อ')} onClick={e=>reorder(e,i)} className="flex min-h-12 min-w-0 flex-1 items-center gap-2 rounded-lg py-2 text-sm focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-deep"><Icon size={20} strokeWidth={1.75} className="shrink-0 text-action-ink" aria-hidden="true"/><span className="min-w-0 flex-1 truncate font-medium" title={i.title??undefined}>{i.title?.trim()||'กรุณาตั้งชื่อสินค้า'}{affiliateBound&&!affiliateReady&&<span className="block text-[11px] font-medium text-action-ink">ผูก Affiliate แล้ว</span>}</span><span className="max-w-24 shrink-0 text-right font-semibold leading-tight text-action-ink" title={affiliateReady?'คำสั่งซื้อที่เข้าเงื่อนไขอาจสร้างค่าคอมมิชชันให้แพลตฟอร์ม':undefined}>{affiliateReady?'ซื้อซ้ำผ่าน Affiliate':'ซื้อซ้ำ'}</span></a>}
     {!i.linkIncomplete&&recentReorders.has(i.id)&&<button type="button" className="min-h-11 max-w-24 shrink-0 px-1 text-right text-xs leading-tight font-semibold text-action-ink underline underline-offset-2 disabled:opacity-50" disabled={blocked||reading||!!edit||!!naming||!!categoryDraft} onClick={()=>{if(window.confirm('ยืนยันว่าคุณสั่งซื้อสินค้านี้แล้ว? รายการจะรอตรวจสอบและยังไม่มียอดเงินคืน'))void call({action:'confirmPurchase',id:i.id,requestId:crypto.randomUUID()});}}>บันทึกว่าซื้อแล้ว</button>}
     {i.compareAvailable===true&&<button type="button" aria-label={'เปรียบเทียบ '+(i.title||'สินค้าที่ยังไม่มีชื่อ')} disabled={blocked||!!edit||!!naming||!!categoryDraft} className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-lg text-action-ink focus-visible:outline-2 focus-visible:outline-deep disabled:opacity-50" onClick={()=>viewComparison(i)}><ArrowLeftRight size={18} aria-hidden="true"/></button>}
     <button type="button" aria-label={'แก้ไข '+(i.title||'สินค้าที่ยังไม่มีชื่อ')} disabled={blocked||!!naming||!!edit||!!categoryDraft} className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-lg text-action-ink focus-visible:outline-2 focus-visible:outline-deep disabled:opacity-50" onClick={()=>{setPurchasePrice('');setEdit(i);}}><Pencil size={18} aria-hidden="true"/></button>
    </div>
    {!i.linkIncomplete&&i.lastPurchase&&timestamp(i.lastPurchase)>0&&<div className="border-t border-border px-3 py-1 text-xs text-muted-foreground"><p className="font-semibold text-action-ink">แจ้งว่าซื้อแล้ว · รอตรวจสอบ</p><p>แจ้งล่าสุด <time dateTime={i.lastPurchase}>{purchaseNoticeDate.format(new Date(i.lastPurchase))}</time></p></div>}
    {i.linkIncomplete&&<div className="flex flex-wrap items-center gap-2 border-t border-border px-3 py-2 text-sm"><p className="flex-1"><strong>ลิงก์ไม่สมบูรณ์</strong><br/>กรุณาคัดลอกลิงก์หน้าสินค้าแล้วบันทึกใหม่</p><Button type="button" disabled={blocked||!!naming||!!edit||!!categoryDraft} onClick={()=>{setPurchasePrice('');setEdit(i);}}>แก้ลิงก์</Button></div>}
    {i.affiliateAvailable===true&&attemptedAffiliateIds.has(i.id)&&<details className="border-t border-border px-3 py-1 text-xs">
     <summary className="min-h-9 cursor-pointer py-2 text-action-ink">รายงานปัญหาลิงก์</summary>
     <div className="space-y-2 pb-2">
      <p>กรุณาลองเปิด “ซื้อซ้ำ” ก่อน หากปลายทางไม่ถูกต้องหรือเปิดไม่ได้จึงแจ้งทีมงานตรวจสอบ</p>
      <label className="flex items-start gap-2"><input type="checkbox" className="mt-1" checked={reportConsentId===i.id} disabled={blocked} onChange={e=>setReportConsentId(e.target.checked?i.id:null)}/><span>ยินยอมส่งรายงานปัญหาลิงก์นี้ให้ทีมงาน โดยระบบจะส่งเฉพาะรหัสลิงก์ส่วนกลางที่เกี่ยวข้อง ไม่ส่งลิงก์ต้นฉบับหรือข้อมูลรถและประวัติส่วนตัว</span></label>
      <Button type="button" className="min-h-9 px-3 py-1" disabled={blocked||reportConsentId!==i.id} onClick={()=>void call({action:'reportLink',id:i.id,requestId:crypto.randomUUID(),consent:true})}>ส่งรายงานปัญหา</Button>
     </div>
    </details>}
    {edit?.id===i.id&&<form className="space-y-2 border-t border-border p-3" onSubmit={e=>{e.preventDefault();if(blocked||clipboardLock.current)return;const next=edit.url.trim();if(i.linkIncomplete&&next===i.url){setMessage('กรุณาวางลิงก์หน้าสินค้าใหม่ก่อนบันทึก');return;}if(next!==i.url&&(!next||copiedProductUrl(next)!==next)){setMessage('กรุณาระบุลิงก์ Shopee หรือ Lazada ที่ถูกต้อง');return;}void call({action:'edit',id:i.id,expectedRevision:edit.revision,title:edit.title??'',category:edit.category??'',scope:edit.scope,...(next!==i.url?{url:next}:{})});}}>
     <label className="block text-sm">ชื่อสินค้า<input disabled={blocked} className={control} maxLength={160} value={edit.title??''} onChange={e=>setEdit({...edit,title:e.target.value})}/></label>
     <CategoryPicker label="เลือกหมวดหมู่ที่แนะนำ" customLabel="หมวดหมู่ (ไม่บังคับ)" disabled={blocked} value={edit.category??''} options={[...suggestions.values()]} onChange={category=>setEdit({...edit,category})}/>
     <label className="block text-sm">ลิงก์สินค้า<input type="text" inputMode="url" autoComplete="off" spellCheck={false} required maxLength={2000} disabled={blocked} className={control} value={edit.url} onChange={e=>setEdit({...edit,url:e.target.value})}/></label>
     <Button type="button" disabled={blocked} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void readEditLink()}>ใช้ลิงก์ที่คัดลอก</Button>
     {edit.url.trim()!==i.url&&<p className="text-xs text-muted-foreground">เปลี่ยนเฉพาะลิงก์ของสินค้าเดิม ประวัติและหมวดหมู่ยังอยู่ ลิงก์ Affiliate เดิมจะไม่ถูกใช้กับลิงก์ใหม่จนกว่าจะตรวจสอบได้</p>}
     <div className="flex flex-wrap gap-2"><Button disabled={blocked}>บันทึกการแก้ไข</Button><Button type="button" disabled={blocked} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>setEdit(null)}>ยกเลิก</Button><Button type="button" disabled={blocked} className="bg-surface text-red-700 ring-1 ring-red-300" onClick={()=>{if(window.confirm('ลบลิงก์ที่บันทึกและประวัติซื้อซ้ำส่วนตัวของรายการนี้หรือไม่?'))void call({action:'remove',id:i.id,expectedRevision:i.revision});}}>ลบลิงก์ที่บันทึก</Button></div>
     {ownedVehicles.length>0&&<label className="block text-sm">ผูกกับรถ (ไม่บังคับ)<select className={control} value={i.vehiclePeriodId??''} disabled={blocked||edit.title!==i.title||edit.category!==i.category} onChange={e=>{void call({action:'vehicleAssociation',id:i.id,expectedRevision:i.revision,periodId:e.target.value||null});}}><option value="">ไม่ผูกกับรถ</option>{ownedVehicles.map(v=><option key={v.periodId} value={v.periodId}>{v.title}</option>)}</select></label>}
     <details className="text-sm"><summary className="min-h-11 cursor-pointer py-3">ตัวเลือกเพิ่มเติม</summary><div className="flex flex-wrap items-center gap-2">
      {!i.linkIncomplete&&<a href={i.url} target="_blank" rel="noopener noreferrer" aria-disabled={blocked} onClick={e=>reorder(e,i,true)} className="min-h-11 py-3 text-action-ink underline">เปิดลิงก์ต้นฉบับ</a>}
      <div className="w-full space-y-2"><label className="block text-sm">ราคาที่ซื้อจริง (บาท ไม่บังคับ)<input inputMode="decimal" className={control} maxLength={13} disabled={blocked} value={purchasePrice} onChange={e=>setPurchasePrice(e.target.value)} placeholder="เช่น 250.00"/></label>
      <Button type="button" disabled={blocked||!!purchasePrice&&!/^(0|[1-9][0-9]{0,9})([.][0-9]{1,2})?$/.test(purchasePrice)} onClick={()=>{if(window.confirm('ยืนยันว่าซื้อสินค้านี้แล้วจริงหรือไม่?'))void call({action:'confirmPurchase',id:i.id,requestId:crypto.randomUUID(),...(purchasePrice?{privatePurchasePriceThb:purchasePrice}:{})});}}>ซื้อแล้ว</Button>
      <p className="text-xs text-muted-foreground">ประวัติส่วนตัวเท่านั้น ไม่ใช่ราคาปัจจุบันหรือรายการค่าใช้จ่ายรถ</p>
      {!!i.privatePurchaseHistory?.length&&<ul aria-label="ประวัติราคาที่ซื้อส่วนตัว" className="space-y-1">{i.privatePurchaseHistory.slice(0,20).map(h=><li key={h.id}>{new Date(h.occurredAt).toLocaleDateString('th-TH')} · {Number(h.amountThb).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2})} บาท</li>)}</ul>}</div>
     </div></details>
    </form>}
   </article>})}</div>
   <button type="button" disabled={blocked||!!edit} className="min-h-11 text-sm text-action-ink underline" onClick={()=>setShowTools(!showTools)}>จัดการข้อมูล</button>
   {showTools&&<div className="space-y-2">
    <div className="flex flex-wrap gap-2"><Button disabled={blocked} onClick={()=>void call({action:'list'})}>โหลดใหม่</Button><Button disabled={blocked} onClick={()=>void call({action:'export'})}>ส่งออกข้อมูลสินค้าของฉัน</Button></div>
    {autoIntake?.enabled&&<details className="rounded-xl border border-border bg-surface p-3">
     <summary className="cursor-pointer font-medium">สิทธิ์เกี่ยวกับลิงก์สินค้าที่เคยให้ไว้</summary>
     <div className="space-y-2 pt-2 text-sm">
      <p>ระบบไม่ส่งรายการไปคิวสาธารณะอีกแล้ว คุณยังถอนสิทธิ์เดิมได้ โดยไม่กระทบลิงก์ที่บันทึกหรือการซื้อซ้ำ</p>
      <Button type="button" disabled={blocked} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void call({action:'autoIntakeRevoke',policyVersion:'PA02_AUTO_INTAKE_V1'})}>ถอนการอนุญาต</Button>
     </div>
    </details>}
    {publicSubmissions!==null&&publicSubmissions.length>0&&<details><summary className="cursor-pointer text-sm">คำขอสาธารณะเดิม ({publicSubmissions.length})</summary>{publicSubmissions.map(x=><div key={x.id} className="space-y-1 border-t border-border py-2 text-sm"><p className="break-all">{x.listingUrl}</p><p className="text-xs">หมดอายุ {new Date(x.expiresAt).toLocaleDateString('th-TH')}</p><Button type="button" disabled={blocked} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(window.confirm('ถอนคำขอสาธารณะเดิมนี้หรือไม่? ลิงก์ที่บันทึกส่วนตัวยังอยู่'))void call({action:'withdrawPublicListing',id:x.id});}}>ถอนคำขอเดิม</Button></div>)}</details>}
   </div>}
  </>}
 </section>}
 </>;
}
