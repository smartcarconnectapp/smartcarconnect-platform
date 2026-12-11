import {useEffect,useRef,useState} from 'react';
import {Bell,Check,Settings} from 'lucide-react';
import {Button} from './components/ui/button';
import {useNavigationGuard} from './navigation';
import type {GarageAccess} from './identity';
type Channel='IN_APP'|'WEB_PUSH';
type Pref={category:string;channel:Channel;enabled:boolean;daysBefore:number[];quietStart:string|null;quietEnd:string|null;revision:number};
type Reminder={id:string;category:string;label:string;dueDate:string|null;dueKm:number|null;actualKm:number|null;milestone:string;state:'PENDING'|'SENT';outcome?:string|null};
type Snapshot={status:'ready';vehicleId:string;periodId:string;asOf:string;preferences:Pref[];reminders:Reminder[];pushReminders?:Reminder[];pushDevice?:{enabled:boolean;currentSession:boolean;revision:number};pushPublicKey?:string|null;channel:'IN_APP'};
const labels:Record<string,string>={MAINTENANCE:'บำรุงรักษารถ',ROAD_TAX:'ภาษีรถ',COMPULSORY_INSURANCE:'พ.ร.บ.',VOLUNTARY_INSURANCE:'ประกันภัย',INSPECTION:'ตรวจสภาพรถ',OTHER:'เอกสารอื่น',WARRANTY:'การรับประกัน'};
const control='w-full rounded-xl border border-border bg-surface p-2 text-sm';
const date=(d:string)=>new Date(d+'T00:00:00+07:00').toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'});
export function NotificationPanel({access,vehicleId,vehicleName}:{access:GarageAccess;vehicleId:string;vehicleName:string}){
 const [data,setData]=useState<Snapshot|null>(null),[draft,setDraft]=useState<Pref|null>(null),[offsetText,setOffsetText]=useState(''),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const [channel,setChannel]=useState<Channel>('IN_APP'),[pushBusy,setPushBusy]=useState(false);const pushScope=useRef(0),pushLock=useRef(false);
 const seq=useRef(0),ctrl=useRef<AbortController|null>(null),lock=useRef(false),pending=useRef<Record<string,unknown>|null>(null);
 useNavigationGuard(busy||pushBusy||!!draft);
 async function call(details:Record<string,unknown>){
  if(lock.current)return false;lock.current=true;const n=++seq.current;ctrl.current?.abort();const c=new AbortController();ctrl.current=c;setBusy(true);setError('');
  try{
   const r=await fetch('/api/notifications/'+(details.action==='list'?'list':'record'),{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details}),signal:c.signal,cache:'no-store'});
   if(n!==seq.current)return false;
   if(!r.ok){if(r.status===401||r.status===403){setData(null);setDraft(null);pending.current=null;}if(r.status===400){pending.current=null;throw Error('ข้อมูลเปลี่ยนแปลงหรือไม่ถูกต้อง กรุณาตรวจสอบและเปิดหน้าใหม่');}throw Error('ยังตรวจสอบการแจ้งเตือนไม่ได้');}
   const j=await r.json() as Snapshot;if(n!==seq.current)return false;if(j.status!=='ready'||j.vehicleId!==vehicleId||j.channel!=='IN_APP'||!Array.isArray(j.preferences)||!Array.isArray(j.reminders))throw Error('ข้อมูลแจ้งเตือนไม่พร้อม');
   setData(j);return true;
  }catch(e){if(n===seq.current){if(details.action==='list')setData(null);setError(e instanceof Error?e.message:'ไม่สามารถเชื่อมต่อได้');}return false;}
  finally{if(n===seq.current){lock.current=false;setBusy(false);}}
 }
 useEffect(()=>{
  seq.current++;pushScope.current++;pushLock.current=false;setPushBusy(false);setChannel('IN_APP');lock.current=false;setData(null);setDraft(null);setBusy(false);pending.current=null;void call({action:'list'});
  const offline=()=>{seq.current++;pushScope.current++;pushLock.current=false;setPushBusy(false);ctrl.current?.abort();lock.current=false;setBusy(false);setData(null);setDraft(null);pending.current=null;setError('ออฟไลน์ — กรุณาเชื่อมต่อเพื่อดูการแจ้งเตือน');};
  const online=()=>void call({action:'list'});window.addEventListener('offline',offline);window.addEventListener('online',online);
  return()=>{seq.current++;pushScope.current++;pushLock.current=false;ctrl.current?.abort();lock.current=false;window.removeEventListener('offline',offline);window.removeEventListener('online',online);};
 },[access.token,vehicleId]);
 function edit(p:Pref){setDraft({...p});setOffsetText(p.daysBefore.join(', '));setNotice('');}
 async function save(){
  if(!draft||lock.current)return;
  if(!pending.current){
   const parts=offsetText.split(',').map(s=>s.trim());if(parts.some(s=>!/^\d{1,3}$/.test(s))||parts.length>10||new Set(parts.map(Number)).size!==parts.length||parts.some(s=>Number(s)>365)){setError('กรอกจำนวนวัน 0–365 คั่นด้วยจุลภาค ไม่เกิน 10 ค่า');return;}
   pending.current={action:'setPreference',category:draft.category,channel:draft.channel,enabled:draft.enabled,daysBefore:parts.map(Number),quietStart:draft.quietStart||null,quietEnd:draft.quietEnd||null,expectedRevision:draft.revision};
  }
  if(await call(pending.current)){pending.current=null;setDraft(null);setNotice('บันทึกการตั้งค่าแล้ว');}
 }
 async function togglePush(enable:boolean){
  if(pushLock.current||lock.current||draft||!data?.pushDevice)return;
  pushLock.current=true;setPushBusy(true);setNotice('');setError('');
  const scope=pushScope.current,device=data.pushDevice,key=data.pushPublicKey;
  try{
   if(enable){
    if(!key||!('Notification' in window)||!('serviceWorker' in navigator)||!('PushManager' in window))throw Error('อุปกรณ์หรือระบบส่งแจ้งเตือนยังไม่พร้อม สำหรับ iPhone ให้เพิ่มแอปไว้ที่หน้าจอโฮม');
    const permission=await Notification.requestPermission();if(scope!==pushScope.current)return;if(permission!=='granted')throw Error('ยังไม่ได้อนุญาตการแจ้งเตือนจากอุปกรณ์');
    const reg=await navigator.serviceWorker.getRegistration();if(scope!==pushScope.current)return;if(!reg?.active)throw Error('กรุณาเปิดหรืออัปเดตแอปก่อนเปิดแจ้งเตือนมือถือ');
    const bytes=Uint8Array.from(atob(key.replace(/-/g,'+').replace(/_/g,'/')+'='.repeat((4-key.length%4)%4)),c=>c.charCodeAt(0));
    if(bytes.length!==65||bytes[0]!==4)throw Error('การตั้งค่าระบบส่งยังไม่พร้อม');
    let sub=await reg.pushManager.getSubscription();if(scope!==pushScope.current)return;
    if(sub){const old=sub.options.applicationServerKey;const equal=old&&new Uint8Array(old).length===bytes.length&&new Uint8Array(old).every((v,i)=>v===bytes[i]);if(!equal){await sub.unsubscribe();sub=null;}}
    if(scope!==pushScope.current)return;
    sub??=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:bytes});
    if(scope!==pushScope.current)return;
    if(await call({action:'setPush',endpoint:sub.endpoint,expectedRevision:device.revision}))setNotice('ลงทะเบียนอุปกรณ์แล้ว กรุณาเลือกประเภทแจ้งเตือนมือถือ');
   }else{
    if(await call({action:'disablePush',expectedRevision:device.revision})){
     if(device.currentSession&&'serviceWorker' in navigator){try{const reg=await navigator.serviceWorker.getRegistration();if(scope===pushScope.current)await (await reg?.pushManager.getSubscription())?.unsubscribe();}catch{/* Server consent is already disabled. */}}
     if(scope===pushScope.current)setNotice('ปิดการแจ้งเตือนมือถือแล้ว');
    }
   }
  }catch(e){if(scope===pushScope.current)setError(e instanceof Error?e.message:'ไม่สามารถตั้งค่าอุปกรณ์ได้');}
  finally{if(scope===pushScope.current){pushLock.current=false;setPushBusy(false);}}
 }
 async function ack(id:string){if(await call({action:'ack',reminderId:id}))setNotice('รับทราบแล้ว');}
 return <section aria-label="แจ้งเตือน" className="space-y-3"><h2 className="text-lg font-bold flex items-center gap-2"><Bell size={20}/> แจ้งเตือน</h2><p className="text-sm text-muted-foreground">รถที่เลือก · {vehicleName}</p>
 <p className="rounded-xl bg-accent p-3 text-sm">แจ้งเตือนในแอป และแจ้งเตือนมือถือเมื่อเปิดรับแยกต่างหาก ระบบมือถือใช้ข้อความทั่วไป ไม่แสดงข้อมูลรถบนหน้าจอล็อก</p>
 {error&&<p role="alert" className="rounded-xl border border-border p-3 text-sm">{error}</p>}{notice&&<p role="status" className="text-sm text-action-ink">{notice}</p>}
 {!data&&!busy&&<Button className="w-full" onClick={()=>void call({action:'list'})}>ลองใหม่</Button>}
 {busy&&!data&&<p role="status">กำลังตรวจสอบข้อมูล…</p>}
 {data&&<><Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||pushBusy||!!draft} onClick={()=>void call({action:'list'})}>ตรวจสอบการแจ้งเตือนล่าสุด</Button>
 <h3 className="font-semibold">รายการแจ้งเตือน</h3>
 {!data.reminders.length&&<p className="rounded-xl border border-border bg-surface p-4 text-sm">ยังไม่มีรายการที่ต้องแจ้งเตือนในขณะนี้</p>}
 {data.reminders.map(r=><article key={r.id} className="space-y-2 rounded-xl border border-border bg-surface p-3"><h4 className="font-medium">{r.category==='MAINTENANCE'?r.label:labels[r.category]??r.label}</h4><p className="text-sm">{r.dueDate?'กำหนดวันที่ '+date(r.dueDate):''}{r.dueKm!=null?' · '+r.dueKm.toLocaleString('th-TH')+' กม.':''}</p><p className="text-xs text-muted-foreground">{r.actualKm!=null?'เลขไมล์จริง '+r.actualKm.toLocaleString('th-TH')+' กม.':''}</p>{r.state==='SENT'?<p className="text-sm text-action-ink">รับทราบแล้ว</p>:<Button disabled={busy||pushBusy||!!draft} className="w-full" onClick={()=>void ack(r.id)}><Check size={16}/> รับทราบ</Button>}</article>)}
 {data.pushDevice&&<article className="space-y-2 rounded-xl border border-border bg-surface p-3"><h3 className="font-semibold">แจ้งเตือนขณะปิดแอป</h3><p className="text-xs text-muted-foreground">รองรับอุปกรณ์เดียวต่อบัญชีใน DEV ต้องอนุญาตจากอุปกรณ์และเลือกประเภทแจ้งเตือนมือถือ การลงทะเบียนไม่ใช่หลักฐานว่าข้อความถึงอุปกรณ์แล้ว</p>
 {data.pushDevice.enabled?<p className="text-sm">{data.pushDevice.currentSession?'อุปกรณ์นี้ลงทะเบียนแล้ว':'มีอุปกรณ์อื่นลงทะเบียนอยู่'}</p>:<p className="text-sm">ยังไม่ได้เปิดรับ</p>}
 {!data.pushPublicKey&&<p className="text-sm text-muted-foreground">ระบบส่งขณะปิดแอปยังไม่เปิดใช้งาน</p>}
 {data.pushPublicKey&&<Button className="w-full" disabled={busy||pushBusy||!!draft} onClick={()=>void togglePush(true)}>{data.pushDevice.enabled&&!data.pushDevice.currentSession?'แทนที่อุปกรณ์เดิม':data.pushDevice.enabled?'ตรวจสอบ / ลงทะเบียนอุปกรณ์ใหม่':'เปิดแจ้งเตือนมือถือ'}</Button>}
 {data.pushDevice.enabled&&<Button className="w-full bg-surface text-action-ink ring-1 ring-border" disabled={busy||pushBusy||!!draft} onClick={()=>void togglePush(false)}>ปิดแจ้งเตือนมือถือ</Button>}
 </article>}
 {Boolean(data.pushReminders?.length)&&<><h3 className="font-semibold">รายการที่ตั้งเตือนมือถือ</h3>{data.pushReminders?.map(r=><article key={r.id} className="rounded-xl border border-border bg-surface p-3"><p className="font-medium">{r.category==='MAINTENANCE'?r.label:labels[r.category]??r.label}</p><p className="text-sm">{r.dueDate?'กำหนดวันที่ '+date(r.dueDate):''}{r.dueKm!=null?' · '+r.dueKm.toLocaleString('th-TH')+' กม.':''}</p><p className="text-xs text-muted-foreground">{r.outcome==='PROVIDER_ACCEPTED'?'ผู้ให้บริการรับคำขอส่งแล้ว (ยังไม่ยืนยันการแสดงผล)':r.outcome==='UNKNOWN'?'ไม่ทราบผลส่ง — ไม่ส่งซ้ำโดยอัตโนมัติ':r.outcome==='REJECTED'||r.outcome==='ENDPOINT_GONE'?'ส่งไม่สำเร็จ':'ยังไม่มีหลักฐานส่งสำเร็จ'}</p></article>)}</>}
 <h3 className="flex items-center gap-2 font-semibold"><Settings size={18}/> ตั้งค่าการแจ้งเตือน</h3><div className="grid grid-cols-2 gap-2"><Button type="button" disabled={busy||pushBusy||!!draft} aria-pressed={channel==='IN_APP'} className={channel==='IN_APP'?'':'bg-surface text-action-ink ring-1 ring-border'} onClick={()=>setChannel('IN_APP')}>ในแอป</Button><Button type="button" disabled={busy||pushBusy||!!draft} aria-pressed={channel==='WEB_PUSH'} className={channel==='WEB_PUSH'?'':'bg-surface text-action-ink ring-1 ring-border'} onClick={()=>setChannel('WEB_PUSH')}>มือถือ</Button></div><p className="text-xs text-muted-foreground">การตั้งค่านี้ใช้กับรถทุกคันของคุณ เลือกเปิดเฉพาะเรื่องที่ต้องการ</p>
 {data.preferences.filter(p=>p.channel===channel).map(p=><article key={p.channel+':'+p.category} className="rounded-xl border border-border bg-surface p-3 space-y-2"><div className="flex items-center justify-between gap-2"><span className="font-medium text-sm">{labels[p.category]??p.category}</span><span className="text-xs">{p.enabled?'เปิดแล้ว':'ปิดอยู่'}</span></div>
 {draft?.category===p.category?<form className="space-y-2" onSubmit={e=>{e.preventDefault();void save();}}><fieldset disabled={busy||!!pending.current} className="space-y-2"><label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.enabled} onChange={e=>setDraft({...draft,enabled:e.target.checked})}/> เปิดแจ้งเตือน</label><label className="block text-sm">แจ้งล่วงหน้า (วัน)<input className={control} value={offsetText} onChange={e=>setOffsetText(e.target.value)}/></label><p className="text-xs text-muted-foreground">แจ้งเพียงครั้งเดียวต่อรายการและรอบกำหนด ไม่แจ้งซ้ำเมื่อผ่านช่วงวันอื่น ตัวอย่าง 30, 15, 7, 1, 0 (0 = วันครบกำหนด) ระยะทางใช้ข้อมูลจริงและช่วงใกล้ถึงกำหนด 500 กม.</p><label className="block text-sm">งดแจ้งเตือนตั้งแต่<input type="time" className={control} value={draft.quietStart??''} onChange={e=>setDraft({...draft,quietStart:e.target.value||null})}/></label><label className="block text-sm">ถึง<input type="time" className={control} value={draft.quietEnd??''} onChange={e=>setDraft({...draft,quietEnd:e.target.value||null})}/></label></fieldset><Button type="submit" className="w-full" disabled={busy}>{pending.current?'ตรวจสอบ / บันทึกเดิม':'บันทึกการตั้งค่า'}</Button><Button type="button" disabled={busy||!!pending.current} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>setDraft(null)}>ยกเลิก</Button></form>:<Button disabled={busy||pushBusy||!!draft} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>edit(p)}>ตั้งค่า {labels[p.category]??p.category}</Button>}</article>)}
 </>}
 </section>;
}
