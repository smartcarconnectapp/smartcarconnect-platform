import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
import {CompanyDriverLocationStatus} from './company-driver-location-status';
import {useNavigationGuard} from './navigation';
import {OwnerAndroidDownload} from './owner-android-download';
import {driverLinksEnabled} from './driver-invitation-links';
const inviteTrial=import.meta.env.VITE_SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED==='true';
export const personalDriveEnabled=inviteTrial||import.meta.env.VITE_SCC_B09_PERSONAL_DRIVE_ENABLED==='true';
type OwnerVehicle={vehicleId:string;periodId:string;scopeId:string};
type Invitation={invitationId:string;vehicleId:string;periodId:string;vehicle:string;direction:'incoming'|'outgoing';accepted:boolean;startsAt:string;endsAt:string|null;recipientSuffix?:string};
const durations=[['1','1 วัน'],['3','3 วัน'],['7','7 วัน'],['14','14 วัน'],['30','30 วัน']];
const time=(s:string)=>new Date(s).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'});
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const input='w-full rounded-xl border border-border bg-surface px-3 py-2';
export function B09PersonalDrivePanel({access,vehicle,onOpenInbox}:{access:GarageAccess;vehicle?:OwnerVehicle;onOpenInbox?:()=>void}){
 const [rows,setRows]=useState<Invitation[]|null>(null),[busy,setBusy]=useState(false),[writing,setWriting]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const [recipient,setRecipient]=useState(''),[days,setDays]=useState('1');
 const [issuer,setIssuer]=useState<OwnerVehicle|null>(null);
 const canIssue=!!vehicle&&(!inviteTrial||!!issuer&&issuer.vehicleId===vehicle.vehicleId&&issuer.periodId===vehicle.periodId&&issuer.scopeId===vehicle.scopeId);
 const pending=useRef<{recipient:string;days:string;endsAt:string;id:string}|null>(null);
 const inFlight=useRef<AbortController|null>(null);
 // Background reads are abortable; only a real invitation write guards navigation.
 useNavigationGuard(writing);
 async function send(b:Record<string,unknown>,signal:AbortSignal){
  const r=await fetch('/api/b09/personal-drive',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+access.token},body:JSON.stringify(b),cache:'no-store',signal});
  if(!r.ok)throw Error(r.status===403?'บัญชีหรือรถไม่มีสิทธิ์สำหรับรายการนี้แล้ว':r.status===409?'มีคำเชิญเดิมอยู่ กรุณาตรวจสอบรายการปัจจุบัน':r.status===400?'ตรวจรหัสบัญชีและระยะเวลาอีกครั้ง':'ยังยืนยันผลไม่ได้ กรุณาลองอีกครั้ง');
  const j=await r.json();if(j.status!=='ready')throw Error('ยังยืนยันผลไม่ได้ กรุณาลองอีกครั้ง');return j;
 }
 async function run(body?:Record<string,unknown>,done?:()=>void){
  if(inFlight.current)return;
  const c=new AbortController();inFlight.current=c;setBusy(true);setWriting(!!body);setError('');setNotice('');
  try{
   if(body){await send(body,c.signal);if(!c.signal.aborted){done?.();setNotice(body.action==='issue'?'บันทึกคำเชิญแล้ว ผู้รับตอบรับใน SmartCarConnect ได้':body.action==='accept'?'ตอบรับสิทธิ์ขับรถแล้ว':'เพิกถอนสิทธิ์แล้ว');}}
   const result=await send({action:'list'},c.signal);
   if(!c.signal.aborted){if(!Array.isArray(result.invitations))throw Error('ยังอ่านคำเชิญไม่ได้');setRows(result.invitations);setIssuer(result.issuerScope??null);}
  }catch(e){if(!c.signal.aborted){setRows(null);setIssuer(null);setError(e instanceof Error?e.message:'ยังยืนยันผลไม่ได้');}}
  finally{if(inFlight.current===c){inFlight.current=null;if(!c.signal.aborted){setBusy(false);setWriting(false);}}}
 }
 useEffect(()=>{setRows(null);setIssuer(null);setBusy(false);setWriting(false);pending.current=null;void run();return()=>{const c=inFlight.current;inFlight.current=null;c?.abort();};},[access.token,vehicle?.vehicleId,vehicle?.periodId]);
 const visible=rows?.filter(row=>vehicle?row.direction==='outgoing'&&row.vehicleId===vehicle.vehicleId&&row.periodId===vehicle.periodId:row.direction==='incoming')??[];
 if(inviteTrial&&vehicle&&!canIssue)return null;
 if(onOpenInbox){const inbox=driverLinksEnabled?visible.filter(i=>!i.accepted):visible;if(!inbox.length)return null;return <section aria-label="รถที่ได้รับคำเชิญ" className="space-y-2 rounded-xl border border-border bg-surface p-4">
  <h2 className="font-semibold">รถที่ได้รับคำเชิญ</h2><ul className="space-y-1 text-sm">{inbox.map(i=><li key={i.invitationId}>{i.vehicle} · {i.accepted?'ตอบรับแล้ว':'รอตอบรับ'}</li>)}</ul>
  <Button type="button" onClick={onOpenInbox}>ดูคำเชิญขับรถ</Button>
 </section>;}
 return <section aria-label="สิทธิ์คนขับรถส่วนตัว" className="space-y-3 rounded-xl border border-border bg-surface p-4">
  <h2 className="font-semibold">{vehicle?'คนขับรถคันนี้':'คำเชิญขับรถ'}</h2>
  <p className="text-xs text-muted-foreground">คำเชิญมีผลเฉพาะรถและช่วงเวลาที่ระบุ ไม่เปิดการแชร์ตำแหน่งหรือให้สิทธิ์ดูพิกัด</p>
  {!vehicle&&!driverLinksEnabled&&<label className="block text-sm">รหัสบัญชีสำหรับรับคำเชิญ<input className={input} readOnly value={access.accountId} onFocus={e=>e.target.select()}/></label>}
  {canIssue&&vehicle&&!driverLinksEnabled&&<form className="space-y-2" onSubmit={e=>{e.preventDefault();const name=recipient.trim();if(!uuid.test(name)||name===access.accountId||busy)return;
   if(pending.current?.recipient!==name||pending.current.days!==days){pending.current={recipient:name,days,id:crypto.randomUUID(),
    endsAt:new Date(Date.now()+Number(days)*86400000).toISOString()};}
   const request=pending.current;void run({action:'issue',invitationId:request.id,inviteeId:name,endsAt:request.endsAt,...vehicle},()=>{pending.current=null;setRecipient('');});}}>
   <label className="block text-sm">รหัสบัญชีคนขับ<input className={input} required value={recipient} maxLength={36} onChange={e=>{pending.current=null;setRecipient(e.target.value);}}/></label>
   <label className="block text-sm">ระยะเวลาที่อนุญาต<select className={input} value={days} onChange={e=>{pending.current=null;setDays(e.target.value);}}>{durations.map(([v,l])=><option key={v} value={v}>{l}</option>)}</select></label>
   <Button type="submit" disabled={busy||!uuid.test(recipient.trim())||recipient.trim()===access.accountId}>บันทึกคำเชิญ</Button>
  </form>}
  {busy&&<p role="status">กำลังตรวจสอบคำเชิญ</p>}{notice&&<p role="status">{notice}</p>}{error&&<p role="alert">{error}</p>}
  {!busy&&rows&&visible.length===0&&<p className="text-sm">{vehicle?'ยังไม่มีคำเชิญสำหรับรถคันนี้':'ยังไม่มีคำเชิญขับรถ'}</p>}
  {visible.map(i=><article key={i.invitationId} className="space-y-2 rounded-xl border border-border p-3">
   <p className="font-medium">{i.vehicle}{i.recipientSuffix&&' · บัญชีลงท้าย '+i.recipientSuffix}</p>
   <p className="text-sm">{!i.accepted?'รอตอบรับ':Date.parse(i.startsAt)>Date.now()?'ตอบรับแล้ว · ยังไม่ถึงเวลา':'ตอบรับแล้ว'} · {i.endsAt===null?'ไม่กำหนดวันหมดอายุ':'ถึง '+time(i.endsAt)}</p>
   {!vehicle&&i.direction==='incoming'&&i.accepted&&Date.parse(i.startsAt)<=Date.now()&&i.endsAt!==null&&Date.parse(i.endsAt)>Date.now()&&[i.invitationId,i.vehicleId,i.periodId].every(x=>uuid.test(x))&&import.meta.env.VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true'&&<CompanyDriverLocationStatus key={access.accountId+':'+i.invitationId+':'+i.periodId} scope={{scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId}} accountId={access.accountId} token={access.token} kind="PERSONAL_GUEST"/>}
   {!vehicle&&i.accepted&&Date.parse(i.startsAt)<=Date.now()&&(i.endsAt===null||Date.parse(i.endsAt)>Date.now())&&<OwnerAndroidDownload token={access.token} scope={{kind:'PERSONAL_GUEST',scopeId:i.invitationId,vehicleId:i.vehicleId,periodId:i.periodId}}/>}
   {!vehicle&&!i.accepted&&<Button type="button" disabled={busy} onClick={()=>void run({action:'accept',invitationId:i.invitationId})}>ตอบรับคำเชิญ</Button>}
   <Button type="button" disabled={busy} onClick={()=>{if(window.confirm(vehicle?'เพิกถอนสิทธิ์สำหรับรถคันนี้?':'ยกเลิกคำเชิญหรือสิทธิ์ขับรถคันนี้?'))void run({action:'revoke',invitationId:i.invitationId});}}>{vehicle?'เพิกถอนสิทธิ์':i.accepted?'ยกเลิกสิทธิ์ขับ':'ไม่รับคำเชิญ'}</Button>
  </article>)}
  <Button type="button" disabled={busy} onClick={()=>void run()}>ตรวจสอบคำเชิญล่าสุด</Button>
 </section>;
}
