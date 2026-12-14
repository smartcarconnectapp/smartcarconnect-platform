import {useId,useState} from 'react';
export type VehicleDetails={nickname:string;make:string;model:string;variant:string;engine:string;transmission:string;drivetrain:string;makeId:string;modelId:string;variantId:string;vehicleType:string;modelYear:string};
export type VehicleCatalog={makes:{id:string;name:string}[];models:{id:string;makeId:string;name:string}[];variants:{id:string;modelId:string;code:string;market:string;yearFrom:number|null;yearTo:number|null;engine:string|null;transmission:string|null;drivetrain:string|null}[]};
export function normalizeVehicleYear(value:string):string{
 const s=value.trim().replace(/[๐-๙]/g,c=>String(c.charCodeAt(0)-0xe50));
 if(!/^[0-9]{4}$/.test(s))return s;
 const n=Number(s),max=new Date().getFullYear()+1;
 return n>=1886+543&&n<=max+543?String(n-543):s;
}
const key=(s:string)=>s.normalize('NFKC').toLowerCase().replace(/[\s\-]/g,'');
const field='w-full min-h-11 rounded-xl border border-border bg-surface px-3 py-2 text-sm text-foreground';
const types=[['','ยังไม่ระบุ'],['CAR','รถยนต์'],['PICKUP','รถกระบะ'],['MOTORCYCLE','จักรยานยนต์'],['HYBRID','Hybrid'],['EV','EV'],['OTHER','อื่น ๆ']];
type Choice={id:string;name:string};
function SearchChoice({label,value,selectedId,choices,disabled,onText,onChoice}:{label:string;value:string;selectedId:string;choices:Choice[];disabled:boolean;onText:(v:string)=>void;onChoice:(c:Choice)=>void}){
 const id=useId(),[expanded,setExpanded]=useState(false);
 const selected=choices.find(c=>c.id===selectedId);
 const shown=choices.filter(c=>!value||key(c.name).includes(key(value))).slice(0,8);
 return <div className="space-y-1">
  <label htmlFor={id} className="block text-sm font-medium">{label}</label>
  <input id={id} className={field} value={selected?.name??value} placeholder={'ค้นหาหรือพิมพ์'+label} maxLength={120} disabled={disabled} onFocus={()=>setExpanded(true)} onChange={e=>{onText(e.target.value);setExpanded(true);}} onKeyDown={e=>{if(e.key==='Escape')setExpanded(false);}} autoComplete="off"/>
  {selectedId&&!selected&&<p className="text-xs text-muted-foreground">รายการเดิมไม่เปิดใช้งานแล้ว — เลือกใหม่เมื่อจำเป็น</p>}
  {expanded&&!selectedId&&shown.length>0&&<div role="group" aria-label={'ตัวเลือก'+label} className="max-h-52 overflow-y-auto rounded-xl border border-border bg-surface divide-y divide-border">{shown.map(c=><button key={c.id} type="button" disabled={disabled} className="min-h-11 w-full px-3 py-2 text-left text-sm hover:bg-accent focus-visible:outline-2" onClick={()=>{onChoice(c);setExpanded(false);}}}>{c.name}</button>)}</div>}
  {!selectedId&&value&&choices.length>0&&expanded&&<p className="text-xs text-muted-foreground">เลือกชื่อจากรายการ หรือใช้ชื่อที่พิมพ์เองได้</p>}
 </div>;
}
export function VehicleOnboardingFields({details:d,catalog,editing,disabled,onChange}:{details:VehicleDetails;catalog:VehicleCatalog;editing:boolean;disabled:boolean;onChange:(d:VehicleDetails)=>void}){
 const yearList=useId(),[advanced,setAdvanced]=useState(editing);
 const make=catalog.makes.find(x=>x.id===d.makeId),model=catalog.models.find(x=>x.id===d.modelId&&x.makeId===d.makeId);
 const models=catalog.models.filter(x=>x.makeId===d.makeId);
 const year=normalizeVehicleYear(d.modelYear);
 const variants=catalog.variants.filter(x=>x.modelId===d.modelId&&(!year||(/^[0-9]{4}$/.test(year)&&(x.yearFrom===null||Number(year)>=x.yearFrom)&&(x.yearTo===null||Number(year)<=x.yearTo))));
 const variant=variants.find(x=>x.id===d.variantId);
 const patch=(p:Partial<VehicleDetails>)=>onChange({...d,...p});
 const modelReset={modelId:'',model:'',variantId:'',variant:'',engine:'',transmission:'',drivetrain:''};
 const variantReset={variantId:'',variant:'',engine:'',transmission:'',drivetrain:''};
 const years=Array.from({length:45},(_,i)=>new Date().getFullYear()+1-i);
 return <div className="space-y-3">
  <SearchChoice label="ยี่ห้อ" value={d.make} selectedId={d.makeId} choices={catalog.makes} disabled={disabled} onText={v=>patch({make:v,makeId:'',...modelReset})} onChoice={c=>patch({makeId:c.id,make:'',...modelReset})}/>
  <SearchChoice label="รุ่น" value={d.model} selectedId={d.modelId} choices={models} disabled={disabled} onText={v=>patch({model:v,modelId:'',...variantReset})} onChoice={c=>patch({modelId:c.id,model:'',...variantReset})}/>
  <label className="block space-y-1"><span className="text-sm font-medium">ปีรถ (พ.ศ. หรือ ค.ศ.)</span><input className={field} list={yearList} inputMode="numeric" maxLength={4} value={d.modelYear} placeholder="2551 หรือ 2008 · ไม่บังคับ" disabled={disabled} onChange={e=>patch({modelYear:e.target.value,variantId:''})} onBlur={()=>{if(year!==d.modelYear)patch({modelYear:year});}}/><datalist id={yearList}>{years.map(y=><option key={y} value={y}>{y+543} (พ.ศ.)</option>)}</datalist></label>
  {year&&/^[0-9]{4}$/.test(year)&&Number(year)>=1886&&Number(year)<=new Date().getFullYear()+1&&<p className="text-xs text-muted-foreground">พ.ศ. {Number(year)+543} · ค.ศ. {year}</p>}
  {d.modelId&&(variants.length>0||d.variantId)&&<label className="block space-y-1"><span className="text-sm font-medium">รุ่นย่อย (ถ้าทราบ)</span><select className={field} disabled={disabled} value={d.variantId} onChange={e=>patch({...variantReset,variantId:e.target.value})}><option value="">ยังไม่ระบุ / เลือกภายหลัง</option>{d.variantId&&!variant&&<option value={d.variantId}>รายการเดิมไม่ตรงเงื่อนไขแล้ว</option>}{variants.map(v=><option key={v.id} value={v.id}>{[v.code,v.market,v.engine].filter(Boolean).join(' · ')}</option>)}</select></label>}
  {variant&&<section aria-label="ข้อมูลจากรุ่นย่อยที่เลือก" className="rounded-xl bg-accent p-3 text-sm space-y-1"><p className="font-semibold">ข้อมูลจากรุ่นย่อยที่เลือก</p><p>เครื่องยนต์: {variant.engine||'ยังไม่ระบุ'}</p><p>เกียร์: {variant.transmission||'ยังไม่ระบุ'}</p><p>ระบบขับเคลื่อน: {variant.drivetrain||'ยังไม่ระบุ'}</p><p className="text-xs">ตรวจสอบว่าตรงกับรถของคุณก่อนบันทึก</p></section>}
  {!variant&&<p className="text-xs text-muted-foreground">ไม่จำเป็นต้องทราบเครื่องยนต์หรือรุ่นย่อยเพื่อเริ่มใช้งาน ระบบยังไม่รับรองอะไหล่ตรงรุ่น</p>}
  <details open={advanced} onToggle={e=>setAdvanced(e.currentTarget.open)} className="rounded-xl border border-border bg-surface p-3"><summary className="cursor-pointer min-h-9 text-sm font-semibold">ตั้งชื่อรถ / ข้อมูลเพิ่มเติม (ไม่บังคับ)</summary><div className="space-y-3 pt-2">
   <label className="block space-y-1"><span className="text-sm">ชื่อรถ</span><input className={field} maxLength={120} value={d.nickname} placeholder={[make?.name??d.make,model?.name??d.model].filter(Boolean).join(' ')||'รถของฉัน'} disabled={disabled} onChange={e=>patch({nickname:e.target.value})}/></label>
   {!d.variantId&&([['variant','รุ่นย่อย'],['engine','เครื่องยนต์'],['transmission','เกียร์'],['drivetrain','ระบบขับเคลื่อน']] as const).map(([k,label])=><label key={k} className="block space-y-1"><span className="text-sm">{label}</span><input className={field} maxLength={120} disabled={disabled} value={d[k]} onChange={e=>patch({[k]:e.target.value})}/></label>)}
   <label className="block space-y-1"><span className="text-sm">ประเภทรถ</span><select className={field} disabled={disabled} value={d.vehicleType} onChange={e=>patch({vehicleType:e.target.value})}>{types.map(([v,n])=><option key={v} value={v}>{n}</option>)}</select></label>
  </div></details>
 </div>;
}
