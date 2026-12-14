import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {useNavigationGuard} from './navigation';

type Kind='INSURER'|'BROKER'|'OTHER';
type Partner={id:string;code:string;displayName:string;kind:Kind;status:'DRAFT'};
type Agreement={id:string;partnerId:string;version:number;channel:string;state:'DRAFT';effectiveFrom:string|null;effectiveTo:string|null;evidenceId:string|null;remunerationTerms:string|null;quoteDistributionAllowed:false;referralAllowed:false;dataSharingAllowed:false;remunerationAllowed:false};
type List={status:'ready';activationEnabled:false;partners:Partner[];agreements:Agreement[]};
type Command={action:'draftPartner';requestId:string;code:string;displayName:string;kind:Kind}|{action:'draftAgreement';requestId:string;partnerId:string;channel:string;effectiveFrom:string|null;effectiveTo:string|null;evidenceId:string|null;remunerationTerms:string|null};
const partnerBlank={code:'',displayName:'',kind:'OTHER' as Kind};
const agreementBlank={channel:'',effectiveFrom:'',effectiveTo:'',evidenceId:'',remunerationTerms:''};
const input='block w-full min-w-0 rounded-xl border border-border bg-surface px-3 py-2 text-base';
const uid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const labels:Record<Kind,string>={INSURER:'บริษัทประกันภัย',BROKER:'นายหน้าประกันภัย',OTHER:'พันธมิตรประเภทอื่น'};
const obj=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
function isPartner(x:unknown):x is Partner{return obj(x)&&typeof x.id==='string'&&uid.test(x.id)&&typeof x.code==='string'&&typeof x.displayName==='string'&&typeof x.kind==='string'&&Object.hasOwn(labels,x.kind)&&x.status==='DRAFT';}
function isAgreement(x:unknown):x is Agreement{return obj(x)&&typeof x.id==='string'&&uid.test(x.id)&&typeof x.partnerId==='string'&&uid.test(x.partnerId)&&Number.isSafeInteger(x.version)&&Number(x.version)>0&&typeof x.channel==='string'&&x.state==='DRAFT'&&['effectiveFrom','effectiveTo','evidenceId','remunerationTerms'].every(k=>x[k]===null||typeof x[k]==='string')&&['quoteDistributionAllowed','referralAllowed','dataSharingAllowed','remunerationAllowed'].every(k=>x[k]===false);}
function isList(x:unknown):x is List{return obj(x)&&x.status==='ready'&&x.activationEnabled===false&&Array.isArray(x.partners)&&x.partners.every(isPartner)&&Array.isArray(x.agreements)&&x.agreements.every(isAgreement);}
const displayDate=(s:string|null)=>s??'ยังไม่ระบุ';
const noticeFor=(status:number)=>status===400?'ตรวจสอบข้อมูลและหลักฐานที่อ้างอิง':status===409?'ข้อมูลขัดแย้ง กรุณาตรวจสอบรายการล่าสุด':status===401||status===403?'ไม่ได้รับสิทธิ์จัดการพันธมิตร':'ยังยืนยันผลไม่ได้ กรุณาลองใหม่ด้วยคำขอเดิม';

// Mount only in the existing Platform OWNER Commerce workspace, after native
// registration. Remount by account/token to avoid stale cross-session state.
export function InsuranceCommerceWorkbench({access}:{access:GarageAccess}){
 return <Workbench key={JSON.stringify([access.accountId,access.token])} access={access}/>;
}
function Workbench({access}:{access:GarageAccess}){
 const [data,setData]=useState<List|null>(null),[phase,setPhase]=useState<'loading'|'ready'|'denied'|'error'>('loading'),[busy,setBusy]=useState(false),[notice,setNotice]=useState('');
 const [partnerForm,setPartnerForm]=useState(partnerBlank),[agreementForm,setAgreementForm]=useState(agreementBlank),[selected,setSelected]=useState('');
 const [pending,setPending]=useState<Command|null>(null);
 const active=useRef(true),lock=useRef(false),controller=useRef<AbortController|null>(null);
 const dirty=!!(partnerForm.code||partnerForm.displayName||partnerForm.kind!=='OTHER'||Object.values(agreementForm).some(Boolean));
 useNavigationGuard(busy||!!pending||dirty);
 const call=async(payload:Command|{action:'list'},signal:AbortSignal)=>fetch('/api/admin/insurance-commerce',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal});
 function clearPrivate(){setData(null);setSelected('');setPartnerForm(partnerBlank);setAgreementForm(agreementBlank);setPending(null);}
 async function load(){
  if(lock.current)return;lock.current=true;setBusy(true);setNotice('');
  const c=new AbortController();controller.current=c;const timeout=setTimeout(()=>c.abort(),15000);
  try{
   const r=await call({action:'list'},c.signal);
   if(!active.current||c.signal.aborted)return;
   if(r.status===401||r.status===403){clearPrivate();setPhase('denied');return;}
   if(!r.ok)throw Error();
   const value:unknown=await r.json();if(!active.current||c.signal.aborted)return;if(!isList(value))throw Error();
   setData(value);setPhase('ready');setSelected(old=>value.partners.some(p=>p.id===old)?old:'');
  }catch{if(active.current){setData(null);setPhase('error');}}finally{clearTimeout(timeout);if(controller.current===c){controller.current=null;lock.current=false;if(active.current)setBusy(false);}}
 }
 useEffect(()=>{active.current=true;void load();return()=>{active.current=false;const c=controller.current;controller.current=null;lock.current=false;c?.abort();};},[]);
 async function submit(command:Command){
  if(lock.current||phase!=='ready')return;lock.current=true;setBusy(true);setNotice('');setPending(command);
  const c=new AbortController();controller.current=c;const timeout=setTimeout(()=>c.abort(),15000);
  try{
   const r=await call(command,c.signal);if(!active.current||c.signal.aborted)return;
   if(r.status===401||r.status===403){clearPrivate();setPhase('denied');return;}
   if(r.status===400||r.status===409){setPending(null);setNotice(noticeFor(r.status));return;}
   if(!r.ok)throw Error();
   const v:unknown=await r.json();if(!active.current||c.signal.aborted)return;
   if(!obj(v)||v.status!=='ready'||v.activationEnabled!==false)throw Error();
   const draft=v.draft;
   if(command.action==='draftPartner'){
    if(!isPartner(draft)||draft.id!==command.requestId||draft.code!==command.code)throw Error();
    setData(old=>old?{...old,partners:[draft,...old.partners.filter(p=>p.id!==draft.id)]}:old);setSelected(draft.id);setPartnerForm(partnerBlank);
   }else{
    if(!isAgreement(draft)||draft.id!==command.requestId||draft.partnerId!==command.partnerId)throw Error();
    setData(old=>old?{...old,agreements:[draft,...old.agreements.filter(a=>a.id!==draft.id)]}:old);setAgreementForm(agreementBlank);
   }
   setPending(null);setNotice('บันทึกฉบับร่างเรียบร้อย ยังไม่เปิดใช้งานเชิงพาณิชย์');
  }catch{if(active.current)setNotice(noticeFor(503));}
  finally{clearTimeout(timeout);if(controller.current===c){controller.current=null;lock.current=false;if(active.current)setBusy(false);}}
 }
 const partner=data?.partners.find(p=>p.id===selected);
 const disabled=busy||!!pending;
 return <section className="space-y-4" aria-label="พันธมิตรประกันภัย">
  <header className="rounded-xl border border-border bg-surface p-4 space-y-1"><h2 className="text-lg font-semibold">พันธมิตรประกันภัย</h2><p className="text-sm text-muted-foreground">จัดทำทะเบียนพันธมิตรและข้อตกลงฉบับร่างสำหรับเจ้าของแพลตฟอร์ม ไม่เปิดรับลูกค้า ไม่ส่งข้อมูลรถ ไม่เสนอราคา และไม่คำนวณค่าตอบแทน</p><p className="text-sm font-medium">สถานะการเปิดใช้งาน: ปิด</p></header>
  {phase==='loading'?<p role="status">กำลังตรวจสอบสิทธิ์และโหลดข้อมูล…</p>:phase==='denied'?<p role="alert">ไม่ได้รับสิทธิ์จัดการพันธมิตร</p>:phase==='error'?<section className="space-y-2"><p role="alert">ยังไม่สามารถโหลดข้อมูลได้ ไม่ได้หมายความว่าไม่มีพันธมิตร</p><Button disabled={busy} onClick={()=>void load()}>ลองโหลดอีกครั้ง</Button></section>:data&&<>
   <div className="flex items-center justify-between gap-2"><h3 className="font-semibold">ทะเบียนฉบับร่าง</h3><Button type="button" disabled={disabled} onClick={()=>void load()}>อัปเดตรายการ</Button></div>
   <form className="rounded-xl border border-border bg-surface p-4 space-y-3" onSubmit={e=>{e.preventDefault();if(disabled)return;void submit({action:'draftPartner',requestId:crypto.randomUUID(),code:partnerForm.code.trim().toUpperCase(),displayName:partnerForm.displayName.trim(),kind:partnerForm.kind});}}>
    <h3 className="font-semibold">เพิ่มพันธมิตร</h3>
    <fieldset disabled={disabled} className="space-y-3">
     <label className="block text-sm">ชื่อองค์กร<input required maxLength={160} className={input} value={partnerForm.displayName} onChange={e=>setPartnerForm({...partnerForm,displayName:e.target.value})}/></label>
     <label className="block text-sm">รหัสพันธมิตร<input required maxLength={64} pattern="[A-Z0-9][A-Z0-9_\-]{0,63}" className={input} value={partnerForm.code} onChange={e=>setPartnerForm({...partnerForm,code:e.target.value.toUpperCase()})}/><span className="text-xs text-muted-foreground">ตัวอักษรอังกฤษพิมพ์ใหญ่ ตัวเลข ขีดกลาง หรือขีดล่าง</span></label>
     <label className="block text-sm">ประเภท<select className={input} value={partnerForm.kind} onChange={e=>setPartnerForm({...partnerForm,kind:e.target.value as Kind})}>{Object.entries(labels).map(([v,l])=><option key={v} value={v}>{l}</option>)}</select></label>
     <Button type="submit" className="w-full" disabled={disabled}>บันทึกพันธมิตรฉบับร่าง</Button>
    </fieldset>
   </form>
   <section className="rounded-xl border border-border bg-surface p-4 space-y-3"><h3 className="font-semibold">พันธมิตรที่บันทึกไว้</h3>{data.partners.length===0?<p className="text-sm text-muted-foreground">ยังไม่มีทะเบียนพันธมิตรฉบับร่าง</p>:<label className="block text-sm">เลือกพันธมิตร<select disabled={disabled} className={input} value={selected} onChange={e=>{setSelected(e.target.value);setAgreementForm(agreementBlank);}}><option value="">เลือกเพื่อดูข้อตกลง</option>{data.partners.map(p=><option key={p.id} value={p.id}>{p.displayName} · {p.code}</option>)}</select></label>}
    {partner&&<><p className="text-sm">{partner.displayName} · {labels[partner.kind]} · ฉบับร่าง (ยังไม่ตรวจรับรอง)</p>
     <h4 className="font-semibold">ประวัติข้อตกลง</h4>
     {data.agreements.filter(a=>a.partnerId===partner.id).length===0?<p className="text-sm text-muted-foreground">ยังไม่มีข้อตกลง</p>:<ul className="space-y-2">{data.agreements.filter(a=>a.partnerId===partner.id).sort((a,b)=>b.version-a.version).map(a=><li key={a.id} className="rounded-xl border border-border p-3 space-y-1"><p className="font-medium">ฉบับที่ {a.version} · {a.channel}</p><p className="text-sm">ช่วงวันที่ {displayDate(a.effectiveFrom)} – {displayDate(a.effectiveTo)}</p><p className="text-sm break-words">เงื่อนไขค่าตอบแทนที่บันทึก: {a.remunerationTerms??'ยังไม่ระบุ'}</p><p className="text-xs text-muted-foreground">หลักฐาน: {a.evidenceId?'มีรหัสอ้างอิง (ยังไม่ยืนยัน)':'ยังไม่แนบ'} · ไม่อนุญาตให้ส่งข้อมูล เสนอราคา ส่งต่อ หรือรับค่าตอบแทน</p></li>)}</ul>}
     <form className="space-y-3 border-t border-border pt-3" onSubmit={e=>{e.preventDefault();if(disabled)return;void submit({action:'draftAgreement',requestId:crypto.randomUUID(),partnerId:partner.id,channel:agreementForm.channel.trim(),effectiveFrom:agreementForm.effectiveFrom||null,effectiveTo:agreementForm.effectiveTo||null,evidenceId:agreementForm.evidenceId.trim()||null,remunerationTerms:agreementForm.remunerationTerms.trim()||null});}}>
      <h4 className="font-semibold">เพิ่มข้อตกลงฉบับใหม่</h4><p className="text-xs text-muted-foreground">ฉบับเดิมยังคงอยู่ ข้อกำหนดที่บันทึกเป็นร่างเพื่อพิจารณา ไม่ใช่สิทธิ์เปิดบริการ</p>
      <fieldset disabled={disabled} className="space-y-3">
       <label className="block text-sm">ช่องทางตามร่างข้อตกลง<input required maxLength={80} className={input} value={agreementForm.channel} onChange={e=>setAgreementForm({...agreementForm,channel:e.target.value})}/></label>
       <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">{(['effectiveFrom','effectiveTo'] as const).map((k,i)=><label key={k} className="block text-sm">{i===0?'วันที่เริ่มตามร่าง':'วันที่สิ้นสุดตามร่าง'}<input type="date" className={input} value={agreementForm[k]} min={k==='effectiveTo'?agreementForm.effectiveFrom||undefined:undefined} onChange={e=>setAgreementForm({...agreementForm,[k]:e.target.value})}/></label>)}</div>
       <label className="block text-sm">เงื่อนไขค่าตอบแทนตามร่าง (ถ้ามี)<input maxLength={500} className={input} value={agreementForm.remunerationTerms} onChange={e=>setAgreementForm({...agreementForm,remunerationTerms:e.target.value})}/></label>
       <details><summary className="text-sm cursor-pointer">รหัสหลักฐานที่มีในระบบ (ถ้ามี)</summary><label className="block text-sm pt-2">รหัสอ้างอิงหลักฐาน<input className={input} maxLength={36} value={agreementForm.evidenceId} onChange={e=>setAgreementForm({...agreementForm,evidenceId:e.target.value.trim().toLowerCase()})}/></label><p className="text-xs text-muted-foreground">เว้นว่างได้ ไม่ต้องสร้างหลักฐานหรือระบุข้อมูลลูกค้า</p></details>
       <Button type="submit" className="w-full" disabled={disabled}>บันทึกข้อตกลงฉบับร่าง</Button>
      </fieldset>
     </form>
    </>}
   </section>
   {pending&&<div className="rounded-xl border border-border p-3 space-y-2"><p className="text-sm">คำขอนี้ยังรอยืนยันผล ห้ามสร้างคำขอใหม่เพื่อทำรายการเดิม</p><Button disabled={busy} onClick={()=>void submit(pending)}>ลองยืนยันคำขอเดิม</Button></div>}
   {notice&&<p role="status" className="text-sm">{notice}</p>}
  </>}
 </section>;
}
