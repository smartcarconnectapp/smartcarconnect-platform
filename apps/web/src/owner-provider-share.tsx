import {useEffect,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {usePartnerRequest} from './partner-request';
import {sharePrefix,sharePattern,getOwnerProviderShare,clearOwnerProviderShare} from './owner-provider-share-token';
const field='w-full rounded-xl border border-border bg-surface px-3 py-3 text-sm';
export function OwnerProviderShare({access,vehicleId}:{access:GarageAccess;vehicleId:string}){
 const {request,busy,error}=usePartnerRequest(access);
 const [expanded,setExpanded]=useState(false),[open,setOpen]=useState(false),[ready,setReady]=useState(false),[url,setUrl]=useState(''),[notice,setNotice]=useState('');
 async function load(){const j=await request('links',{action:'providerShareStatus',vehicleId});if(j){setOpen(j.open===true);setReady(true);if(!j.open)setUrl('');}}
 useEffect(()=>{setReady(false);setOpen(false);setUrl('');setNotice('');if(expanded)void load();},[access.token,vehicleId,expanded]);
 async function issue(){if(!window.confirm('อนุญาตให้สถานบริการที่รับลิงก์เห็นข้อมูลพื้นฐานรถ ชื่อเจ้าของ และวันครบกำหนดเอกสาร เมื่อยืนยันรับสิทธิ์? ส่งให้ร้านที่คุณไว้ใจเท่านั้น ลิงก์เดิม (ถ้ามี) จะใช้ไม่ได้'))return;
 const j=await request('links',{action:'providerShareIssue',vehicleId});if(j&&typeof j.token==='string'&&sharePattern.test(j.token)){setOpen(true);setUrl(window.location.origin+'/'+sharePrefix+j.token);setNotice('');}}
 async function copy(){try{await navigator.clipboard.writeText(url);setNotice('คัดลอกแล้ว ส่งให้สถานบริการทาง LINE ได้เลย');}catch{setNotice('เลือกคัดลอกลิงก์ด้านล่าง');}}
 async function share(){try{if(navigator.share){await navigator.share({title:'คำเชิญดูแลรถ SmartCarConnect',url});return;}}catch(e){if(e instanceof DOMException&&e.name==='AbortError')return;}await copy();}
 async function revoke(){if(!window.confirm('ปิดลิงก์ที่ยังไม่ได้ใช้? สิทธิ์ที่เชื่อมโยงแล้วไม่เปลี่ยน'))return;const j=await request('links',{action:'providerShareRevoke',vehicleId});if(j){setOpen(false);setUrl('');setNotice('ปิดลิงก์แล้ว');}}
 if(!expanded)return <Button type="button" onClick={()=>setExpanded(true)}>เชิญสถานบริการผ่าน LINE</Button>;
 return <section className="space-y-2 rounded-xl border border-border p-3" aria-label="เชิญสถานบริการผ่าน LINE"><h3 className="font-semibold">เชิญสถานบริการ</h3><p className="text-sm">แบ่งปันข้อมูลรถ ชื่อเจ้าของ และวันหมดอายุเท่านั้น ไม่รวมพิกัด ค่าใช้จ่าย หรือสิทธิ์แก้ไข</p><p className="text-xs">ใช้ได้ครั้งเดียวใน 48 ชั่วโมง ส่งเฉพาะร้านที่ไว้ใจ</p>{error&&<p role="alert">{error}</p>}
 {ready?<>{open&&<p>รอสถานบริการรับสิทธิ์</p>}{(!url||!open)&&<Button disabled={busy} type="button" onClick={()=>void issue()}>{open?'สร้างลิงก์ใหม่':'สร้างลิงก์'}</Button>}
 {url&&<><Button type="button" onClick={()=>void share()}>แชร์ลิงก์ทาง LINE</Button><Button type="button" onClick={()=>void copy()}>คัดลอกลิงก์</Button><input className={field} aria-label="ลิงก์เชิญสถานบริการ" readOnly value={url} onFocus={e=>e.target.select()}/></>}
 {open&&<Button type="button" disabled={busy} onClick={()=>void revoke()}>ปิดลิงก์</Button>}<Button type="button" disabled={busy} onClick={()=>void load()}>ตรวจสอบล่าสุด</Button></>:<Button disabled={busy} type="button" onClick={()=>void load()}>ตรวจสอบลิงก์</Button>}
 {notice&&<p role="status">{notice}</p>}</section>;
}
type Store={id:string;name:string;vehicleName?:string};
export function OwnerProviderShareEntry({access,onFinished}:{access:GarageAccess|null;onFinished:(store?:Store)=>void}){
 const [token,setToken]=useState(getOwnerProviderShare);function close(store?:Store){clearOwnerProviderShare();setToken(null);onFinished(store);}
 if(!token)return null;
 return <section className="space-y-3 rounded-xl border border-border bg-surface p-4" aria-label="คำเชิญจากเจ้าของรถ"><h2 className="font-bold text-lg">คำเชิญจากเจ้าของรถ</h2>{access?<Recipient key={access.accountId} access={access} token={token} finish={close}/>:<p>เข้าสู่บัญชีของสถานบริการก่อนรับสิทธิ์</p>}<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>close()}>ปิด</Button></section>;
}
function Recipient({access,token,finish}:{access:GarageAccess;token:string;finish:(store?:Store)=>void}){
 const {request,busy,error}=usePartnerRequest(access);const [providers,setProviders]=useState<Store[]|null>(null),[chosen,setChosen]=useState(''),[claimed,setClaimed]=useState(false);
 async function load(){const j=await request('links',{action:'providerSharePreview',token});if(j?.state==='CLAIMED'){setClaimed(true);return;}if(j?.state==='OPEN'&&Array.isArray(j.providers)){setProviders(j.providers);setChosen(j.providers.length===1?j.providers[0].id:'');}}
 useEffect(()=>{void load();},[access.token,token]);
 async function claim(){const j=await request('links',{action:'providerShareClaim',token,providerId:chosen});if(j?.state==='CLAIMED')finish({id:j.providerId,name:j.providerName,vehicleName:typeof j.vehicleName==="string"?j.vehicleName:undefined});}
 return <div className="space-y-3">{error&&<p role="alert">{error}</p>}{claimed?<p role="status">รับสิทธิ์เรียบร้อยแล้ว เปิดแท็บรถลูกค้าได้เลย</p>:providers?<>{providers.length?<><p>เลือกสถานบริการที่ต้องการรับรถเข้าดูแล คุณจะเห็นเฉพาะข้อมูลที่เจ้าของอนุญาต</p><select className={field} aria-label="สถานบริการที่รับสิทธิ์" value={chosen} onChange={e=>setChosen(e.target.value)}><option value="">เลือกสถานบริการ</option>{providers.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select><Button disabled={busy||!chosen} onClick={()=>void claim()}>ยืนยันรับสิทธิ์</Button></>:<p>ยังไม่มีสถานบริการในบัญชีนี้ กรุณาเพิ่มสถานบริการก่อน แล้วเปิดลิงก์เดิมอีกครั้ง</p>}</>:<Button disabled={busy} onClick={()=>void load()}>ตรวจคำเชิญ</Button>}</div>;
}
