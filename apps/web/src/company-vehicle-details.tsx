import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {Pencil} from 'lucide-react';
import {VehicleOnboardingFields,normalizeVehicleYear,type VehicleDetails,type VehicleCatalog} from './vehicle-onboarding-fields';
import {useNavigationGuard} from './navigation';

export type CompanyVehicleProfile={id:string;periodId:string;version:string;nickname?:string|null;make?:string|null;model?:string|null;variant?:string|null;engine?:string|null;transmission?:string|null;drivetrain?:string|null;makeId?:string|null;modelId?:string|null;variantId?:string|null;catalogMake?:string|null;catalogModel?:string|null;catalogVariant?:string|null;vehicleType?:string|null;modelYear?:number|null};
type ProfileResult={vehicle?:CompanyVehicleProfile;catalog?:VehicleCatalog};
const toDetails=(v:CompanyVehicleProfile):VehicleDetails=>({nickname:v.nickname??'',make:v.make??'',model:v.model??'',variant:v.variant??'',engine:v.engine??'',transmission:v.transmission??'',drivetrain:v.drivetrain??'',makeId:v.makeId??'',modelId:v.modelId??'',variantId:v.variantId??'',vehicleType:v.vehicleType??'',modelYear:v.modelYear?.toString()??''});
export function CompanyVehicleDetails({organizationId,vehicleId,periodId,request,busy,onSaved}:{organizationId:string;vehicleId:string;periodId:string;request:(payload:Record<string,unknown>)=>Promise<ProfileResult|null>;busy:boolean;onSaved:(v:CompanyVehicleProfile)=>void}){
 const [profile,setProfile]=useState<CompanyVehicleProfile|null>(null),[catalog,setCatalog]=useState<VehicleCatalog|null>(null),[draft,setDraft]=useState<VehicleDetails|null>(null),[message,setMessage]=useState('');
 const alive=useRef(true),lock=useRef(false);
 useNavigationGuard(!!draft||busy);
 useEffect(()=>{alive.current=true;void load();return()=>{alive.current=false;};},[organizationId,vehicleId,periodId]);
 const scope={organizationId,vehicleId,periodId};
 function adopt(r:ProfileResult|null){if(!alive.current||!r?.vehicle||!r.catalog||r.vehicle.id!==vehicleId||r.vehicle.periodId!==periodId||typeof r.vehicle.version!=='string')return false;setProfile(r.vehicle);setCatalog(r.catalog);return true;}
 async function load(){if(lock.current)return;lock.current=true;setMessage('');try{if(!adopt(await request({action:'companyVehicleDetails',...scope}))&&alive.current)setMessage('ยังเปิดข้อมูลรถไม่ได้ กรุณาตรวจสอบสิทธิ์และลองใหม่');}finally{lock.current=false;}}
 async function save(e:React.FormEvent){e.preventDefault();if(!draft||!profile||busy||lock.current)return;
  if(![draft.nickname,draft.make,draft.model,draft.makeId].some(x=>x.trim())){setMessage('ระบุชื่อรถ ยี่ห้อ หรือรุ่น อย่างน้อยหนึ่งรายการ');return;}
  const y=normalizeVehicleYear(draft.modelYear);if(y&&!/^[0-9]{4}$/.test(y)){setMessage('ระบุปี ค.ศ. เป็นตัวเลขสี่หลัก');return;}
  lock.current=true;setMessage('');
  try{const r=await request({action:'editCompanyVehicleDetails',...scope,version:profile.version,details:{...draft,makeId:draft.makeId||null,modelId:draft.modelId||null,variantId:draft.variantId||null,vehicleType:draft.vehicleType||null,modelYear:y?Number(y):null}});
   if(adopt(r)&&r?.vehicle){setDraft(null);onSaved(r.vehicle);setMessage('บันทึกข้อมูลรถแล้ว');}else if(alive.current)setMessage('ยังไม่บันทึกข้อมูลรถ หากข้อมูลเปลี่ยนแล้วให้ยกเลิกและโหลดล่าสุด');
  }finally{lock.current=false;}
 }
 return <section aria-label="ข้อมูลรถ" className="rounded-2xl border border-border bg-surface p-4 space-y-3">
 <h2 className="text-lg font-semibold">ข้อมูลรถ</h2>
 {profile&&!draft&&<><p className="text-sm">{[profile.nickname,profile.catalogMake??profile.make,profile.catalogModel??profile.model,profile.modelYear,profile.catalogVariant??profile.variant,profile.engine,profile.transmission,profile.drivetrain].filter(Boolean).join(' · ')}</p><Button className="w-full" disabled={busy||!catalog} onClick={()=>{setMessage('');setDraft(toDetails(profile));}}><Pencil size={17}/> แก้ไข</Button><Button type="button" disabled={busy} className="w-full bg-surface text-action-ink ring-1 ring-border" onClick={()=>void load()}>ตรวจสอบข้อมูลล่าสุด</Button></>}
 {!profile&&!busy&&<Button disabled={busy} onClick={()=>void load()}>ตรวจสอบข้อมูลรถอีกครั้ง</Button>}
 {!profile&&busy&&<p role="status">กำลังโหลดข้อมูลรถ</p>}
 {draft&&catalog&&<form onSubmit={save} className="space-y-3"><h3 className="font-semibold">แก้ไขข้อมูลรถ</h3><p className="text-xs text-muted-foreground">แก้ไขข้อมูลรถหลัก ไม่เปลี่ยนเจ้าของ ประวัติ หรือสิทธิ์ที่ได้รับ</p><VehicleOnboardingFields details={draft} catalog={catalog} editing disabled={busy} onChange={setDraft}/><Button type="submit" className="w-full" disabled={busy}>บันทึกข้อมูลรถ</Button><Button type="button" className="w-full bg-surface text-action-ink ring-1 ring-action-ink" disabled={busy} onClick={()=>{setDraft(null);setMessage('');}}>ยกเลิก</Button></form>}
 {message&&<p role="status" className="text-sm">{message}</p>}
 </section>;
}
