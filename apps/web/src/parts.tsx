import {useEffect,useState} from 'react';
import {Search} from 'lucide-react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
type Category={code:string;name:string};
type Part={id:string;code:string;name:string;manufacturer:string;category:string;kind:string;evidence:{title:string;reference:string;version:string|null}[];oemReferences:{code:string;manufacturer:string;reference:string}[]};
type Requirement={id:string;taskName:string;viscosity:string|null;standard:string|null;quantity:string|null;unit:string;title:string;reference:string};
type Snapshot={status:'ready';vehicleId:string;periodId:string;variantKnown:boolean;categories:Category[];parts:Part[];requirements:Requirement[]};
export function PartsPanel({access,vehicleId,periodId,vehicleName}:{access:GarageAccess;vehicleId:string;periodId:string;vehicleName:string}){
 const [category,setCategory]=useState(''),[search,setSearch]=useState(''),[query,setQuery]=useState(''),[data,setData]=useState<Snapshot|null>(null),[error,setError]=useState(''),[retry,setRetry]=useState(0),[busy,setBusy]=useState(true);
 useEffect(()=>{const controller=new AbortController();setBusy(true);setError('');setData(null);
 void fetch('/api/parts/list',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({vehicleId,details:{action:'list',category:category||null,query}}),cache:'no-store',signal:controller.signal}).then(async r=>{if(!r.ok)throw Error('unavailable');const j=await r.json();if(j.status!=='ready'||j.vehicleId!==vehicleId||j.periodId!==periodId||!Array.isArray(j.categories)||!Array.isArray(j.parts)||!Array.isArray(j.requirements))throw Error('invalid');if(!controller.signal.aborted)setData(j);}).catch(()=>{if(!controller.signal.aborted)setError('ยังไม่สามารถตรวจสอบข้อมูลอะไหล่ได้');}).finally(()=>{if(!controller.signal.aborted)setBusy(false);});
 return ()=>controller.abort();
 },[access.token,vehicleId,periodId,category,query,retry]);
 return <section aria-label="อะไหล่" className="space-y-3"><h2 className="text-lg font-semibold">อะไหล่สำหรับรถของคุณ</h2><p className="text-sm">{vehicleName}</p>
 <form className="flex gap-2" onSubmit={e=>{e.preventDefault();setQuery(search.trim());setRetry(n=>n+1);}}><input aria-label="ค้นหาชื่อหรือรหัสอะไหล่" value={search} onChange={e=>setSearch(e.target.value)} maxLength={100} placeholder="ค้นหาชื่อหรือรหัสอะไหล่" className="min-w-0 flex-1 rounded-xl border border-border bg-surface px-3 py-2 text-sm"/><Button type="submit" aria-label="ค้นหา"><Search size={18}/></Button></form>
 {busy&&<p role="status" className="text-sm">กำลังตรวจสอบข้อมูล</p>}
 {error&&<><p role="alert" className="text-sm">{error}</p><Button onClick={()=>setRetry(n=>n+1)}>ลองใหม่</Button></>}
 {data&&<><nav aria-label="ประเภทอะไหล่" className="grid grid-cols-2 gap-2"><Button aria-pressed={!category} className={!category?'':'bg-surface text-action-ink ring-1 ring-border'} onClick={()=>setCategory('')}>ทั้งหมด</Button>{data.categories.map(c=><Button key={c.code} aria-pressed={category===c.code} className={category===c.code?'':'bg-surface text-action-ink ring-1 ring-border'} onClick={()=>setCategory(c.code)}>{c.name}</Button>)}</nav>
 {!data.variantKnown?<p role="status" className="rounded-xl border border-border bg-surface p-3 text-sm">ยังไม่ยืนยันรุ่นย่อยและเครื่องยนต์ที่ตรงกับรถคันนี้ จึงยังไม่แนะนำอะไหล่ โปรดตรวจข้อมูลรถ ไม่จำเป็นต้องกรอก VIN</p>:data.parts.length===0&&data.requirements.length===0?<p role="status" className="text-sm">ยังไม่มีข้อมูลที่ยืนยันว่าตรงกับรถในกลุ่มนี้</p>:null}
 {data.requirements.map(r=><article key={r.id} className="rounded-xl border border-border bg-surface p-3 space-y-1"><h3 className="font-medium">{r.taskName} · สเปกที่ต้องการ</h3><p>{[r.standard,r.viscosity].filter(Boolean).join(' · ')||'ยังไม่ระบุสเปก'}</p><p className="text-sm">ปริมาณ: {r.quantity??'ไม่ทราบ'} {r.quantity?r.unit:''}</p><details><summary className="text-sm">แหล่งอ้างอิง</summary><p className="break-all text-xs">{r.title} — {r.reference}</p></details></article>)}
 {data.parts.map(p=><article key={p.id} className="rounded-xl border border-border bg-surface p-3 space-y-1"><h3 className="font-medium">{p.name}</h3><p className="text-sm">{p.manufacturer} · {p.code}</p><p className="text-xs">{p.kind==='OEM'?'OEM':p.kind==='AFTERMARKET'?'อะไหล่ทดแทน':'ไม่ระบุประเภท'}</p><details><summary className="text-sm">หลักฐานและรหัสอ้างอิง OEM</summary>{p.oemReferences.map(o=><p key={o.manufacturer+o.code} className="break-all text-xs">{o.manufacturer} {o.code} — {o.reference}</p>)}{p.evidence.map(e=><p key={e.reference+e.title} className="break-all text-xs">{e.title} — {e.reference}</p>)}</details></article>)}
 </>}
 </section>;
}
