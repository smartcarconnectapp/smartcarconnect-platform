import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {usePartnerRequest} from './partner-ecosystem';
import type {GarageAccess} from './identity';
type Grant={id:string;organizationName:string;providerName:string;state:string;readCategories:string[];writeCategories:string[]};
export function ProviderOrgLinks({access,mode,id,onChanged}:{access:GarageAccess;mode:'owner'|'provider';id:string;onChanged?:()=>void}){
 const {request,busy,error}=usePartnerRequest(access);
 const [open,setOpen]=useState(false),[grants,setGrants]=useState<Grant[]>([]),[provider,setProvider]=useState(''),[service,setService]=useState(false),[complianceWrite,setComplianceWrite]=useState(false),[serviceWrite,setServiceWrite]=useState(false),[ready,setReady]=useState(false);
 const grantKey=useRef(crypto.randomUUID());
 async function load(){const r=await request('workspace',mode==='owner'?{action:'ownerOrgList',organizationId:id}:{action:'providerOrgList',providerId:id});if(r&&Array.isArray(r.grants)){setGrants(r.grants);setReady(true);}}
 useEffect(()=>{if(open)void load();},[open,id,access.token]);
 async function change(action:'acceptOrg'|'revokeOrg',g:Grant){if(!window.confirm(action==='acceptOrg'?'รับดูแลรถที่องค์กรเป็นเจ้าของตามสิทธิ์นี้?':'ยกเลิกสิทธิ์ระดับองค์กรนี้? สิทธิ์รายคันที่ได้รับแยกไว้จะยังคงอยู่'))return;const j=await request('workspace',{action,grantId:g.id});if(j){await load();onChanged?.();}}
 async function invite(){const readCategories=['BASIC','COMPLIANCE',...(service?['SERVICE']:[])],writeCategories=[...(complianceWrite?['COMPLIANCE']:[]),...(service&&serviceWrite?['SERVICE']:[])];if(!window.confirm('ส่งคำเชิญให้สถานบริการดูแลรถที่องค์กรเป็นเจ้าของตามสิทธิ์ที่เลือก?'))return;const j=await request('workspace',{action:'inviteOrg',organizationId:id,providerId:provider.trim(),grantId:grantKey.current,readCategories,writeCategories});if(j){setProvider('');grantKey.current=crypto.randomUUID();await load();}}
 return <details className="rounded-xl border border-border p-3" open={open} onToggle={e=>setOpen(e.currentTarget.open)}><summary className="font-medium">{mode==='owner'?'สถานบริการที่ดูแลรถบริษัท':'คำเชิญจากบริษัท'}</summary>
 {open&&<div className="space-y-3 pt-3">{error&&<p role="alert">{error}</p>}
 {mode==='provider'&&<p className="text-xs">รหัสสถานบริการสำหรับให้บริษัทเชิญ: <span className="break-all select-all">{id}</span></p>}
 {mode==='owner'&&<form className="space-y-2" onSubmit={e=>{e.preventDefault();void invite();}}><label className="block text-sm">รหัสสถานบริการ<input required className="w-full rounded-xl border p-3" maxLength={36} value={provider} onChange={e=>{setProvider(e.target.value);grantKey.current=crypto.randomUUID();}}/></label><p className="text-xs">อ่านข้อมูลรถและวันหมดอายุ ไม่รวมพิกัด ค่าใช้จ่าย หรือรถส่วนตัว</p>
 <label className="flex gap-2"><input type="checkbox" checked={complianceWrite} onChange={e=>{setComplianceWrite(e.target.checked);grantKey.current=crypto.randomUUID();}}/>อนุญาตบันทึกและต่ออายุเอกสาร</label>
 <label className="flex gap-2"><input type="checkbox" checked={service} onChange={e=>{setService(e.target.checked);if(!e.target.checked)setServiceWrite(false);grantKey.current=crypto.randomUUID();}}/>อนุญาตอ่านประวัติบริการ</label>
 {service&&<label className="flex gap-2"><input type="checkbox" checked={serviceWrite} onChange={e=>{setServiceWrite(e.target.checked);grantKey.current=crypto.randomUUID();}}/>อนุญาตบันทึกประวัติบริการ</label>}
 <Button disabled={busy||!provider.trim()}>เชิญสถานบริการ</Button></form>}
 {ready&&!grants.length&&<p className="text-sm">ยังไม่มีความสัมพันธ์ระดับองค์กร</p>}
 {grants.map(g=><article key={g.id} className="space-y-2 border-t border-border pt-2"><p className="font-semibold">{mode==='owner'?g.providerName:g.organizationName}</p><p className="text-xs">{g.state==='ACTIVE'?'เชื่อมแล้ว':g.state==='EXPIRED'?'คำเชิญหมดอายุ':'รอยืนยัน'} · อ่านข้อมูลรถ{g.readCategories.includes('COMPLIANCE')?' / เอกสาร':''}{g.readCategories.includes('SERVICE')?' / ประวัติบริการ':''}{g.writeCategories.includes('COMPLIANCE')?' · บันทึกเอกสาร':''}{g.writeCategories.includes('SERVICE')?' · บันทึกบริการ':''}</p>
 {mode==='provider'&&g.state==='PENDING'&&<Button disabled={busy} onClick={()=>void change('acceptOrg',g)}>ยืนยันรับดูแลรถบริษัท</Button>}<Button disabled={busy} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>void change('revokeOrg',g)}>ยกเลิกสิทธิ์</Button></article>)}</div>}
 </details>;
}
