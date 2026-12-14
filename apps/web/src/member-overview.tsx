import {useEffect,useState} from 'react';
import {Button} from './components/ui/button';
import {CommerceOwnerPush} from './commerce-owner-push';
import type {GarageAccess} from './identity';
const core=[['registered','บัญชีที่ลงทะเบียน'],['enabled','บัญชีสถานะใช้งาน'],['newToday','สมาชิกใหม่วันนี้'],['new7d','สมาชิกใหม่ 7 วัน'],['new30d','สมาชิกใหม่ 30 วัน'],['activeVehicles','รถสถานะใช้งาน']] as const;
const adoption=[['withPersonalVehicle','สมาชิกที่มีรถในโรงรถส่วนตัว'],['withCareRecord','สมาชิกที่มีบันทึกการดูแลรถ'],['withSavedProduct','สมาชิกที่บันทึกสินค้า']] as const;
type Snapshot={counts:Record<string,number|null>;asOf:string};
function parse(value:unknown):Snapshot{
 const d=value as {status?:unknown;counts?:Record<string,unknown>;asOf?:unknown;minimumCohort?:unknown}|null;
 if(!d||d.status!=='ready'||!d.counts||typeof d.asOf!=='string'||!Number.isFinite(Date.parse(d.asOf))||d.minimumCohort!==5)throw Error('invalid snapshot');
 const counts:Record<string,number|null>={};
 for(const [key] of [...core,...adoption]){const v=d.counts[key];if(v===null&&key.startsWith('with'))counts[key]=null;else if(typeof v==='number'&&Number.isSafeInteger(v)&&v>=0)counts[key]=v;else throw Error('invalid count');}
 return {counts,asOf:d.asOf};
}
export function MemberOverview({access,mode='overview',onGrowth,onCommerce}:{access:GarageAccess;mode?:'overview'|'growth';onGrowth?:()=>void;onCommerce?:()=>void}){
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null),[phase,setPhase]=useState<'loading'|'ready'|'denied'|'error'>('loading'),[refresh,setRefresh]=useState(0);
 useEffect(()=>{let alive=true;const ctrl=new AbortController();setSnapshot(null);setPhase('loading');
  void fetch('/api/admin/member-overview',{headers:{Authorization:'Bearer '+access.token},cache:'no-store',signal:ctrl.signal}).then(async r=>{if(!alive)return;if(r.status===401||r.status===403){setPhase('denied');return;}if(!r.ok)throw Error('unavailable');const d=parse(await r.json());if(alive){setSnapshot(d);setPhase('ready');}}).catch(()=>{if(alive)setPhase('error');});
  return()=>{alive=false;ctrl.abort();};
 },[access.token,refresh]);
 const [queue,setQueue]=useState<{publicCount:number|null;privateCount:number|null;submittedCount:number|null}|null>(null);
 useEffect(()=>{if(mode!=='overview')return;let alive=true;let working=false;let ctrl:AbortController|undefined;setQueue(null);
  async function load(){if(!alive||working||document.visibilityState!=='visible')return;working=true;ctrl=new AbortController();const timer=setTimeout(()=>ctrl?.abort(),15000);
   try{const r=await fetch('/api/admin/affiliate',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action:'list'}),cache:'no-store',signal:ctrl.signal});if(!r.ok)throw Error();const d=await r.json();if(d.status!=='ready'||d.activationEnabled!==false)throw Error();
   const valid=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0?v:null;
   if(alive)setQueue({submittedCount:valid(d.submittedMissingCount),publicCount:d.publicQueueAvailable===true?valid(d.publicMissingCount):null,privateCount:d.queueEnabled===true?valid(d.missingCount):null});
   }catch{if(alive)setQueue(null);}finally{clearTimeout(timer);working=false;}
  }
  void load();const tick=setInterval(()=>void load(),45000);const visible=()=>void load();document.addEventListener('visibilitychange',visible);
  return()=>{alive=false;clearInterval(tick);ctrl?.abort();document.removeEventListener('visibilitychange',visible);};
 },[access.token,mode,refresh]);
 const tile=([key,label]:readonly [string,string])=><div key={key} className="min-w-0 rounded-xl border border-border bg-surface p-3"><p className="text-sm text-muted-foreground">{label}</p><p className="mt-1 text-2xl font-bold break-words">{snapshot?.counts[key]===null?'ไม่แสดง':snapshot?.counts[key]?.toLocaleString('th-TH')??'—'}</p></div>;
 const title=mode==='growth'?'สมาชิกและการเติบโต':'ภาพรวมแพลตฟอร์ม';
 const adoptionSection=<><div className="grid gap-3 sm:grid-cols-3">{adoption.map(tile)}</div><p className="text-xs text-muted-foreground">ไม่แสดงกลุ่มหรือส่วนที่เหลือน้อยกว่า 5 บัญชี เพื่อรักษาความเป็นส่วนตัว ไม่มีรายละเอียดรถหรือรายการของสมาชิก</p></>;
 return <section aria-label={title} className="admin-panel space-y-4">
 <div className="flex flex-wrap items-start justify-between gap-3"><div><p className="text-xs text-action-ink">บริหารแพลตฟอร์ม</p><h2 className="text-xl font-bold">{title}</h2><p className="text-sm text-muted-foreground">ข้อมูลรวมจากบัญชีและรายการจริง ไม่แสดงข้อมูลรายบุคคล</p></div><Button className="admin-secondary" disabled={phase==='loading'} onClick={()=>setRefresh(x=>x+1)}>โหลดข้อมูลใหม่</Button></div>
 {mode==='overview'&&<section aria-label="งานเร่งด่วน Affiliate" className="space-y-2 rounded-xl border border-border bg-accent p-3"><h3 className="font-bold">รอสร้าง Affiliate Link</h3><div aria-live="polite" className="space-y-1 text-sm"><p>สินค้าที่พบและได้รับอนุญาต: <strong>{queue?.submittedCount??'ยังไม่พร้อม'}</strong></p><p>รายการสาธารณะ: <strong>{queue?.publicCount??'ยังไม่พร้อม'}</strong></p><p>ความต้องการรวมที่ได้รับอนุญาต: <strong>{queue?.privateCount??'ยังไม่เปิด / ไม่พร้อม'}</strong></p></div><Button onClick={onCommerce}>จัดการงานเร่งด่วน</Button><p className="text-xs text-muted-foreground">อัปเดตเมื่อเปิดหน้านี้</p><CommerceOwnerPush access={access}/></section>}
 {phase==='loading'&&<p role="status">กำลังโหลดข้อมูล</p>}
 {phase==='denied'&&<p role="status">ไม่มีสิทธิ์ดูภาพรวมแพลตฟอร์ม</p>}
 {phase==='error'&&<p role="status">ยังไม่สามารถโหลดข้อมูลได้ กรุณาลองใหม่</p>}
 {phase==='ready'&&snapshot&&<><p className="text-xs text-muted-foreground">ข้อมูล ณ {new Date(snapshot.asOf).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})} · DEV รวมบัญชีเจ้าของและทดสอบ ไม่ใช่จำนวนลูกค้าภายนอก</p><h3 className="font-semibold">การเติบโตของสมาชิก</h3>
 {mode==='overview'?<><div className="grid grid-cols-2 gap-3 xl:grid-cols-4">{core.filter(([key])=>['registered','enabled','new7d','activeVehicles'].includes(key)).map(tile)}</div><div className="grid grid-cols-2 gap-2">{core.filter(([key])=>['newToday','new30d'].includes(key)).map(([key,label])=><div key={key} className="rounded-lg bg-accent p-2 text-sm"><span>{label}</span><span className="ml-2 font-semibold">{snapshot.counts[key]?.toLocaleString('th-TH')}</span></div>)}</div></>:<div className="grid grid-cols-2 gap-3 sm:grid-cols-3">{core.map(tile)}</div>}
 <p className="text-xs text-muted-foreground">นับบัญชี SmartCarConnect ที่ผ่านการรับเข้า ไม่ใช่จำนวนช่องทางเข้าสู่ระบบ สถานะใช้งานไม่ใช่จำนวนคนที่เข้าใช้วันนี้</p>
 {mode==='overview'?<><section aria-label="งานบริหาร" className="space-y-2 rounded-xl border border-border p-3"><h3 className="font-semibold">งานบริหาร</h3><div className="flex flex-wrap gap-2"><Button onClick={onCommerce}>เปิด Commerce Workspace</Button><Button className="admin-secondary" onClick={onGrowth}>ดูรายละเอียดสมาชิก</Button></div><p className="text-xs text-muted-foreground">ตรวจสินค้าและลิงก์ฉบับร่างใน Commerce · รายงานการเงินจากผู้ให้บริการ</p></section><details className="rounded-xl border border-border p-3"><summary className="cursor-pointer font-semibold">การเริ่มใช้งาน</summary><div className="mt-3 space-y-2">{adoptionSection}</div></details></>:<><h3 className="font-semibold">การเริ่มใช้งาน (สะสม)</h3>{adoptionSection}<p className="text-sm text-muted-foreground">สถิติผู้เข้าใช้รายวัน การกลับมาใช้งาน ช่องทาง และอุปกรณ์ ยังไม่มีข้อมูลที่ระบบหลังบ้านได้รับอนุญาตให้อ่าน</p></>}</>}
 </section>;
}
