import {useContext,useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {RenewalNoticeInbox} from './renewal-notice';
import {usePartnerRequest} from './partner-request';
import type {GarageAccess} from './identity';
import {NavigationContext} from './navigation';
import {prefix,pattern,getPendingProviderOwnerInvitation,clearPending} from './provider-owner-invite-token';
const input='w-full rounded-xl border border-border bg-surface px-3 py-2 text-sm';
type IssuerStatus={open:boolean;expiresAt?:string;legacyPending?:boolean;claimed?:boolean};
export function ProviderOwnerInviteLink({access,intakeId,refreshKey,defer=false}:{access:GarageAccess;intakeId:string;refreshKey:string;defer?:boolean}){
 const {request,busy,error}=usePartnerRequest(access);const [expanded,setExpanded]=useState(!defer),[state,setState]=useState<IssuerStatus|null>(null),[url,setUrl]=useState(''),[notice,setNotice]=useState(''),[showRaw,setShowRaw]=useState(false);
 async function status(){const j=await request('intake',{action:'ownerLinkStatus',intakeId});if(j){setState(j);if(!j.open)setUrl('');}}
 useEffect(()=>{setState(null);setUrl('');setNotice('');setShowRaw(false);if(expanded)void status();},[access.token,intakeId,refreshKey,expanded]);
 async function issue(){if(state?.open&&!window.confirm('สร้างลิงก์ใหม่? ลิงก์เดิมจะใช้ไม่ได้ทันที'))return;const j=await request('intake',{action:'ownerLinkIssue',intakeId});if(j&&typeof j.token==='string'&&pattern.test(j.token)){setState({open:true,expiresAt:j.expiresAt});setUrl(window.location.origin+'/'+prefix+j.token);setNotice('');setShowRaw(false);}}
 async function copy(){if(!url)return;try{await navigator.clipboard.writeText(url);setNotice('คัดลอกลิงก์แล้ว ส่งผ่าน LINE ได้เลย');setShowRaw(false);}catch{setShowRaw(true);setNotice('เลือกและคัดลอกลิงก์ด้านล่าง');}}
 async function share(){if(!url)return;try{if(navigator.share){await navigator.share({title:'คำเชิญรับข้อมูลรถ SmartCarConnect',url});return;}}catch(e){if(e instanceof DOMException&&e.name==='AbortError')return;}await copy();}
 async function revoke(){if(!window.confirm('ปิดลิงก์คำเชิญนี้? ข้อมูลรถลูกค้ายังอยู่'))return;const j=await request('intake',{action:'ownerLinkRevoke',intakeId});if(j){setState({open:false});setUrl('');setNotice('ปิดลิงก์แล้ว');}}
 if(!expanded)return <Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>setExpanded(true)}>เชิญเจ้าของรถผ่าน LINE</Button>;
 return <section aria-label="เชิญเจ้าของรถผ่าน LINE" className="space-y-2 rounded-xl border border-border bg-surface p-3"><h3 className="font-semibold">เชิญเจ้าของรถ</h3>{error&&<p role="alert">{error}</p>}
 {state?.claimed?<p>เจ้าของยืนยันแล้ว</p>:state?.legacyPending?<p>มีคำเชิญเดิมที่ระบุบัญชีแล้ว รอเจ้าของยืนยันหรือรอหมดอายุก่อนสร้างลิงก์ใหม่</p>:state?<>{state.open?<><p className="text-sm text-action-ink">ส่งคำเชิญได้แล้ว · รอเจ้าของยืนยัน</p>{state.expiresAt&&<p className="text-xs text-muted-foreground">ใช้ได้ถึง {new Date(state.expiresAt).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})}</p>}</>:<p className="text-sm text-muted-foreground">สร้างลิงก์ ส่งทาง LINE ให้เจ้าของรถยืนยันด้วยบัญชีของตนเอง</p>}
 {url&&<><div className="flex flex-wrap gap-2"><Button type="button" onClick={()=>void share()}>แชร์ลิงก์ทาง LINE</Button><Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void copy()}>คัดลอกลิงก์</Button></div>{showRaw&&<input className={input} value={url} aria-label="ลิงก์เชิญเจ้าของรถ" readOnly onFocus={e=>e.target.select()}/>}</>}
 {(!url||!state.open)&&<Button type="button" disabled={busy} onClick={()=>void issue()}>{state.open?'สร้างลิงก์ใหม่':'สร้างลิงก์เชิญเจ้าของรถ'}</Button>}
 {state.open&&<Button className="bg-surface text-action-ink ring-1 ring-border" disabled={busy} onClick={()=>void revoke()}>ปิดลิงก์</Button>}
 <p className="text-xs text-muted-foreground">ใช้ได้ครั้งเดียวใน 48 ชั่วโมง ส่งเฉพาะเจ้าของรถ หากแก้ข้อมูลให้สร้างลิงก์ใหม่</p></>:<Button disabled={busy} type="button" onClick={()=>void status()}>ตรวจคำเชิญ</Button>}
 {notice&&<p role="status" className="text-xs">{notice}</p>}</section>;
}
type VehicleChoice={id:string;title:string;companyId?:string;companyName?:string;periodId?:string};
type Preview={state:'OPEN'|'CLAIMED';providerName?:string;vehicleName?:string;taxExpiresOn?:string|null;compulsoryExpiresOn?:string|null;insuranceExpiresOn?:string|null;owned?:VehicleChoice[];companyVehicles?:VehicleChoice[];ownedHasMore?:boolean;companyVehiclesHasMore?:boolean;serviceCount?:number};
function thaiDate(date:string){const d=new Date(date+'T00:00:00+07:00');return Number.isFinite(d.valueOf())?d.toLocaleDateString('th-TH',{timeZone:'Asia/Bangkok'}):date;}
function keyFor(v:VehicleChoice){return v.companyId?'company:'+v.companyId+':'+v.periodId+':'+v.id:v.id;}
function Recipient({access,token,onDone}:{access:GarageAccess;token:string;onDone:(claimed:boolean,company?:VehicleChoice)=>void}){
 const {request,busy,error}=usePartnerRequest(access);const [data,setData]=useState<Preview|null>(null),[selected,setSelected]=useState(''),[dates,setDates]=useState(false),[services,setServices]=useState(false),[categories,setCategories]=useState<string[]>(['BASIC','COMPLIANCE']);
 const done=useRef(false);
 async function preview(){setData(null);setSelected('');const j=await request('intake',{action:'ownerLinkPreview',token});if(!j)return;if(j.state==='CLAIMED'){if(!done.current){done.current=true;onDone(true);}return;}setData(j);if(j.owned?.length===0&&(!j.companyVehicles||j.companyVehicles.length===0)&&!j.ownedHasMore&&!j.companyVehiclesHasMore){setSelected('NEW');setDates(true);}}
 useEffect(()=>{setData(null);setServices(false);setCategories(['BASIC','COMPLIANCE']);void preview();},[access.accountId,access.token,token]);
 const choices=[...(data?.owned??[]),...(data?.companyVehicles??[])],current=choices.find(v=>keyFor(v)===selected);
 async function confirm(){if(!data||!selected||(!current&&selected!=='NEW')||busy)return;const j=await request('intake',{action:'ownerLinkClaim',token,newVehicle:selected==='NEW',vehicleId:current?.id??null,...(current?.companyId?{companyId:current.companyId,periodId:current.periodId}:{}),importDates:dates,importServices:services,categories,ownerNameConsent:categories.includes('BASIC')});if(j?.state==='CLAIMED'&&!done.current){done.current=true;onDone(true,current?.companyId?current:undefined);}}
 return <>{busy&&!data&&<p role="status">กำลังตรวจคำเชิญ</p>}{error&&<><p role="alert">{error}</p>{!data&&<Button type="button" disabled={busy} onClick={()=>void preview()}>ลองอีกครั้ง</Button>}</>}
 {data?.state==='OPEN'&&<><p className="text-sm text-muted-foreground">จาก {data.providerName}</p><p className="text-lg font-bold break-words">{data.vehicleName}</p><p className="text-sm">ยืนยันเฉพาะรถของคุณ สถานบริการเห็นข้อมูลรถ ชื่อเจ้าของ และวันหมดอายุตามสิทธิ์ที่เลือก ไม่รวมพิกัดหรือค่าใช้จ่าย</p>
 {choices.length>0||data.ownedHasMore||data.companyVehiclesHasMore?<label className="block text-sm">เลือกรถของคุณ<select aria-label="เลือกรถของคุณ" className={input} value={selected} onChange={e=>{setSelected(e.target.value);setDates(e.target.value==='NEW');setServices(false);setCategories(['BASIC','COMPLIANCE']);}}><option value="">เลือกเพื่อป้องกันรถซ้ำ</option>{choices.map(v=><option key={keyFor(v)} value={keyFor(v)}>{v.companyName?v.companyName+' · ':''}{v.title}</option>)}<option value="NEW">ยังไม่มีรถคันนี้ – เพิ่มรถส่วนตัว</option></select></label>:<p className="text-sm">เพิ่มรถคันนี้เป็นรถส่วนตัวของคุณ</p>}
 {(data.ownedHasMore||data.companyVehiclesHasMore)&&<p className="text-xs text-muted-foreground">แสดงรถบางส่วน หากไม่พบรถคันเดิม อย่าเพิ่มรถซ้ำ</p>}
 {(data.taxExpiresOn||data.compulsoryExpiresOn||data.insuranceExpiresOn)&&<><div className="grid grid-cols-2 gap-1 text-xs text-muted-foreground">{data.taxExpiresOn&&<span>{data.taxExpiresOn===data.compulsoryExpiresOn?'ภาษี + พ.ร.บ.':'ภาษี'} {thaiDate(data.taxExpiresOn)}</span>}{data.compulsoryExpiresOn&&data.compulsoryExpiresOn!==data.taxExpiresOn&&<span>พ.ร.บ. {thaiDate(data.compulsoryExpiresOn)}</span>}{data.insuranceExpiresOn&&<span>ประกัน {thaiDate(data.insuranceExpiresOn)}</span>}</div><label className="flex gap-2 text-sm"><input type="checkbox" checked={dates} onChange={e=>setDates(e.target.checked)}/> รับวันหมดอายุที่สถานบริการบันทึก</label></>}
 {!!data.serviceCount&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={services} onChange={e=>setServices(e.target.checked)}/> รับประวัติบริการ {data.serviceCount} รายการ</label>}
 <details><summary className="text-sm text-action-ink">กำหนดสิทธิ์เพิ่มเติม</summary>{(current?.companyId?[['BASIC','ข้อมูลพื้นฐานและชื่อเจ้าของ'],['COMPLIANCE','วันหมดอายุเอกสาร'],['ODOMETER','เลขไมล์'],['SERVICE','ประวัติบริการ']]:[['BASIC','ข้อมูลพื้นฐานและชื่อเจ้าของ'],['COMPLIANCE','วันหมดอายุเอกสาร'],['ODOMETER','เลขไมล์'],['SERVICE','ประวัติบริการ'],['FUEL','ข้อมูลเติมน้ำมัน']]).map(([k,label])=><label key={k} className="flex gap-2 py-1 text-sm"><input type="checkbox" checked={categories.includes(k)} onChange={e=>{const checked=e.target.checked;setCategories(x=>checked?[...x,k]:x.filter(v=>v!==k));}}/>{label}</label>)}</details>
 <Button type="button" className="w-full" disabled={busy||!selected} onClick={()=>void confirm()}>ยืนยันรับข้อมูลรถ</Button></>}</>;
}
export function ProviderOwnerInvitationEntry({access,onFinished}:{access:GarageAccess|null;onFinished:(claimed:boolean,company?:VehicleChoice)=>void}){
 const {canLeave}=useContext(NavigationContext);
 const [token,setToken]=useState(getPendingProviderOwnerInvitation),[complete,setComplete]=useState(false);
 function finish(claimed:boolean,company?:VehicleChoice){clearPending();setToken(null);setComplete(claimed);onFinished(claimed,company);}
 if(complete)return <section className="rounded-xl bg-accent p-4 space-y-2" role="status"><p className="font-semibold">ยืนยันรับข้อมูลรถสำเร็จ</p>{access&&<RenewalNoticeInbox key={access.accountId} access={access} compact/>}<Button type="button" onClick={()=>setComplete(false)}>เรียบร้อย</Button></section>;
 if(!token)return null;
 return <section aria-label="คำเชิญรับข้อมูลรถ" className="space-y-3 rounded-xl border border-border bg-surface p-4"><h2 className="text-lg font-semibold">คำเชิญรับข้อมูลรถ</h2>{access?<Recipient key={access.accountId} access={access} token={token} onDone={finish}/>:<p>เลือกเข้าสู่ระบบด้วย LINE ด้านล่างเพื่อสมัครหรือใช้บัญชีเดิม หากเข้าผ่าน LINE ไม่ได้ ให้เปิดลิงก์เดิมใน Chrome หรือ Safari</p>}<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(canLeave())finish(false);}}>ปิดคำเชิญ</Button></section>;
}
