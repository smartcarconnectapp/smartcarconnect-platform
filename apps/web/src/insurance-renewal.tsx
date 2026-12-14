import {useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {InsuranceOwnerDeclaration} from './insurance-owner-declaration';

type InsuranceType='COMPULSORY_INSURANCE'|'VOLUNTARY_INSURANCE';
type DocumentFact={type:string;expiresOn:string|null;effectiveFrom:string|null;superseded:boolean;state:string};
type Office='UNKNOWN'|'EXISTING'|'NONE';
type Terms={premium:string;coverage:string;deductible:string;conditions:string;validUntil:string};
const blank=():Terms=>({premium:'',coverage:'',deductible:'',conditions:'',validUntil:''});
const control='w-full min-w-0 rounded-xl border border-border bg-surface px-3 py-2 text-base';

function day(value:string|null):number|null{
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))return null;
 const time=Date.parse(value+'T00:00:00Z');
 return Number.isFinite(time)&&new Date(time).toISOString().slice(0,10)===value?time/86400000:null;
}
function renewalSummary(type:InsuranceType,asOf:string,documents:DocumentFact[]){
 const today=day(asOf);
 if(today===null)return 'ยังไม่สามารถตรวจสอบวันอ้างอิงล่าสุด';
 const relevant=documents.filter(d=>d.type===type&&!d.superseded);
 const current=relevant.filter(d=>d.state!=='FUTURE'&&(d.effectiveFrom===null||(day(d.effectiveFrom)??Infinity)<=today));
 if(!current.length)return relevant.length?'ยังไม่พบรายการที่เริ่มมีผล กรุณาตรวจสอบเอกสาร':'ยังไม่ทราบวันหมดอายุ กรุณาตรวจสอบเอกสาร';
 const dates=current.map(d=>day(d.expiresOn));
 if(dates.some(d=>d===null))return 'ข้อมูลวันหมดอายุยังไม่ครบ กรุณาตรวจสอบเอกสาร';
 if(new Set(dates).size!==1)return 'พบหลายวันหมดอายุ กรุณาตรวจสอบกรมธรรม์ที่มีผลจริง';
 const expiry=dates[0]!;
 const date=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeZone:'UTC'}).format(new Date(expiry*86400000));
 const days=expiry-today;
 return 'ตามประวัติที่บันทึก: '+date+' · '+(days<0?'เลยวันหมดอายุ '+(-days)+' วัน':days===0?'ถึงวันหมดอายุวันนี้':'เหลือ '+days+' วัน');
}

function ManualComparison(){
 const [terms,setTerms]=useState<[Terms,Terms]>([blank(),blank()]);
 const fields=[['premium','เบี้ยรวม (บาท)'],['coverage','ความคุ้มครอง / วงเงิน'],['deductible','ค่าเสียหายส่วนแรก'],['conditions','ข้อยกเว้น / เงื่อนไข'],['validUntil','ข้อมูลใช้ได้ถึง']] as const;
 return <section aria-label="เปรียบเทียบข้อมูลส่วนตัว" className="space-y-3">
  <h4 className="font-semibold">เทียบข้อมูลที่คุณได้รับมาเอง</h4>
  <p className="text-sm text-muted-foreground">กรอกเฉพาะข้อมูลที่คุณมี ไม่ต้องใส่ชื่อบุคคล เลขทะเบียน เลขกรมธรรม์ หรือข้อมูลติดต่อ เว้นช่องที่ไม่ทราบได้ ระบบไม่เลือกหรือจัดอันดับให้</p>
  <div className="grid grid-cols-[minmax(0,1fr)_minmax(0,1fr)] gap-2">
   {terms.map((term,i)=><fieldset className="min-w-0 space-y-2 rounded-xl border border-border p-2" key={i}><legend className="px-1 font-medium">รายการ {i===0?'A':'B'}</legend>
    {fields.map(([key,label])=><label key={key} className="block text-sm">{label}
     <input className={control} type={key==='validUntil'?'date':'text'} inputMode={key==='premium'?'decimal':undefined} maxLength={key==='premium'?18:160} value={term[key]} onChange={e=>{const value=e.target.value;setTerms(prev=>i===0?[{...prev[0],[key]:value},prev[1]]:[prev[0],{...prev[1],[key]:value}]);}}/>
    </label>)}
   </fieldset>)}
  </div>
  <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>setTerms([blank(),blank()])}>ล้างข้อมูลเปรียบเทียบ</Button>
  <p className="text-xs text-muted-foreground">เป็นบันทึกชั่วคราวบนหน้าจอนี้เท่านั้น ไม่บันทึกเข้าบัญชีค่าใช้จ่าย ไม่ใช่ใบเสนอราคาจาก SmartCarConnect และไม่ส่งข้อมูลให้ผู้ให้บริการ เมื่อออกจากหน้าหรืออัปเดตข้อมูล รายการนี้จะหายไป</p>
 </section>;
}

// The authenticated owner context is supplied by the existing vehicle workspace
// after coordinated native registration; never infer it from document facts.
type OwnerContext={access:GarageAccess;vehicleId:string};
function PrivateComparisonEntry(){
 const [compare,setCompare]=useState(false);
 return <section className="space-y-2"><p className="text-sm">ใช้ข้อมูลที่บันทึกไว้เพื่อเตรียมตัวต่ออายุและสอบถามสำนักงานด้วยตนเอง</p>
 {!compare?<Button type="button" className="w-full" onClick={()=>setCompare(true)}>เปรียบเทียบข้อมูลด้วยตนเอง</Button>:<ManualComparison/>}
 <p className="text-xs text-muted-foreground">ข้อมูลเปรียบเทียบเป็นของคุณ ไม่ใช่ข้อมูลรายได้ของสำนักงานหรือการเสนอขายของแพลตฟอร์ม</p></section>;
}
export function InsuranceRenewalPlanning({type,asOf,documents,ownerContext}:{type:InsuranceType;asOf:string;documents:DocumentFact[];ownerContext?:OwnerContext}){
 return <RenewalPlanning key={JSON.stringify([ownerContext?.access.accountId??null,ownerContext?.access.token??null,ownerContext?.vehicleId??null,type,asOf,documents.map(d=>[d.type,d.expiresOn,d.effectiveFrom,d.superseded,d.state])])} type={type} asOf={asOf} documents={documents} ownerContext={ownerContext}/>;
}
function RenewalPlanning({type,asOf,documents,ownerContext}:{type:InsuranceType;asOf:string;documents:DocumentFact[];ownerContext?:OwnerContext}){
 const [opened,setOpened]=useState(false),[office,setOffice]=useState<Office>('UNKNOWN'),[compare,setCompare]=useState(false);
 const label=type==='COMPULSORY_INSURANCE'?'พ.ร.บ.':'ประกันภัยสมัครใจ';
 function reset(){setOffice('UNKNOWN');setCompare(false);setOpened(false);}
 return <section aria-label={'เตรียมต่ออายุ '+label} className="space-y-3 rounded-xl border border-border p-3">
  {!opened?<Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>setOpened(true)}>เตรียมต่ออายุ {label}</Button>:<>
   <h4 className="font-semibold">เตรียมต่ออายุ {label}</h4>
   <p className="text-sm">{renewalSummary(type,asOf,documents)}</p>
   <p className="text-xs text-muted-foreground">ใช้วันตามข้อมูลที่บันทึกไว้ ไม่ใช่การยืนยันความคุ้มครองจริง หากข้อมูลไม่ตรงให้แก้ไขในประวัติรถ</p>
   {ownerContext?<InsuranceOwnerDeclaration access={ownerContext.access} vehicleId={ownerContext.vehicleId} type={type} renderPrivatePlanning={contextKey=><PrivateComparisonEntry key={contextKey}/>}/>:<>
   <label className="block text-sm">คุณมีสำนักงานประกันภัยที่ดูแล {label} อยู่แล้วหรือไม่?
    <select className={control} value={office} onChange={e=>{setOffice(e.target.value as Office);setCompare(false);}}>
     <option value="UNKNOWN">ยังไม่ระบุ / ไม่แน่ใจ</option><option value="EXISTING">มีผู้ดูแลอยู่แล้ว</option><option value="NONE">ยืนยันว่าไม่มีผู้ดูแล</option>
    </select>
   </label>
   {office==='EXISTING'?<p className="text-sm">ติดต่อสำนักงานที่ดูแลคุณอยู่เพื่อสอบถามวันต่ออายุ ความคุ้มครองและเงื่อนไข ระบบจะไม่แนะนำให้เปลี่ยนสำนักงาน</p>:office==='UNKNOWN'?<p className="text-sm text-muted-foreground">การยังไม่เชื่อมสำนักงานในแอป ไม่ได้แปลว่าคุณไม่มีผู้ดูแล กรุณาตรวจสอบก่อนเลือก</p>:<>
    <p className="text-sm">ตรวจสอบวันหมดอายุ ประเภทความคุ้มครอง เบี้ยรวม และข้อยกเว้นก่อนตัดสินใจ คุณสามารถสอบถามผู้ให้บริการด้วยตนเองได้</p>
    <p className="text-xs text-muted-foreground">ขณะนี้ยังไม่มีบริการขอใบเสนอราคา ส่งต่อข้อมูล หรือเสนอประกันภัยผ่านระบบ</p>
    {!compare?<Button type="button" className="w-full" onClick={()=>setCompare(true)}>เปรียบเทียบข้อมูลด้วยตนเอง</Button>:<ManualComparison/>}
   </>}
   <p className="text-xs text-muted-foreground">คำตอบนี้ใช้เฉพาะการเตรียมตัวบนหน้าจอ ไม่ใช่การยินยอมส่งข้อมูลหรือการสมัครบริการ</p></>}
   <p className="text-xs text-muted-foreground">การให้ผู้ดูแลใช้ประวัติรถเป็นสิทธิ์แยกต่างหากที่เจ้าของกำหนดในระบบผู้ที่เชื่อมโยงกับรถ ไม่ได้เปิดสิทธิ์จากหน้านี้</p>
   <Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={reset}>ปิดการเตรียมต่ออายุ</Button>
  </>}
 </section>;
}
