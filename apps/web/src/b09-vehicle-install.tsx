import {useEffect,useState,useRef} from 'react';
import {Button} from './components/ui/button';
import type {LocationScope} from './b09-location-model';

const base='/api/b09/owner-install/';
const maxApkBytes=25*1024*1024;
const headers=(token:string)=>({Authorization:'Bearer '+token,'Content-Type':'application/json'});
async function post(url:string,token:string,payload:object,signal:AbortSignal) {
 return fetch(url,{method:'POST',headers:headers(token),body:JSON.stringify(payload),cache:'no-store',redirect:'error',signal});
}
export async function saveAuthorizedApk(url:string,token:string,payload:object,signal:AbortSignal) {
 const r=await post(url,token,payload,signal);
 if(!r.ok||r.headers.get('content-type')?.split(';')[0].trim()!=='application/vnd.android.package-archive')throw Error('APK unavailable');
 const size=r.headers.get('content-length');
 if(size!==null&&(!/^\d+$/.test(size)||Number(size)<=0||Number(size)>maxApkBytes))throw Error('Invalid APK size');
 const blob=await r.blob();
 if(signal.aborted||blob.size===0||blob.size>maxApkBytes)throw Error('Invalid APK');
 const temp=URL.createObjectURL(blob);
 const link=document.createElement('a');link.href=temp;link.download='SmartCarConnect-Android.apk';link.click();
 setTimeout(()=>URL.revokeObjectURL(temp),10_000);
}

export function OwnerVehicleInstallCard({token,scope}:{token:string;scope:LocationScope}){
 const [admission,setAdmission]=useState<{token:string;status:'checking'|'ready'|'unavailable';apkAvailable:boolean}|null>(null);
 const [download,setDownload]=useState<'idle'|'busy'|'error'>('idle');
 const pending=useRef<AbortController|null>(null);
 const scopeId=scope.kind==='PERSONAL'?scope.scopeId:scope.organizationId;
 const fleetUseId=scope.kind==='COMPANY'?scope.fleetUseId:undefined;
 const scopeBody=():LocationScope=>scope.kind==='PERSONAL'
   ?{kind:'PERSONAL',scopeId,vehicleId:scope.vehicleId,periodId:scope.periodId}
   :{kind:'COMPANY',organizationId:scopeId,vehicleId:scope.vehicleId,periodId:scope.periodId,...(fleetUseId?{fleetUseId}:{})};
 useEffect(()=>{
  setAdmission({token,status:'checking',apkAvailable:false});setDownload('idle');
  const current=new AbortController();
  const timeout=setTimeout(()=>{current.abort();setAdmission({token,status:'unavailable',apkAvailable:false});},10_000);
  void post(base+'status',token,{scope:scopeBody()},current.signal).then(async r=>{
   if(!r.ok)throw Error('Installer not available');
   const x=await r.json();
   if(x?.status!=='ready'||typeof x.apkAvailable!=='boolean')throw Error('Installer not available');
   if(!current.signal.aborted)setAdmission({token,status:'ready',apkAvailable:x.apkAvailable});
  }).catch(()=>{if(!current.signal.aborted)setAdmission({token,status:'unavailable',apkAvailable:false});}).finally(()=>clearTimeout(timeout));
  return()=>{current.abort();clearTimeout(timeout);pending.current?.abort();pending.current=null;};
 },[token,scope.kind,scopeId,fleetUseId,scope.vehicleId,scope.periodId]);
 const authorized=admission?.token===token?admission:null;
 if(!authorized||authorized.status==='checking')return <p role="status" className="px-2 py-1 text-sm text-muted-foreground">กำลังตรวจสอบตัวเลือก GPS…</p>;
 if(authorized.status==='unavailable')return <p role="status" className="px-2 py-1 text-sm text-muted-foreground">ยังไม่มีตัวเลือกติดตั้ง GPS สำหรับรถคันนี้</p>;
 async function getPackage(){
  if(!authorized?.apkAvailable||pending.current)return;
  const c=new AbortController();
  pending.current=c;setDownload('busy');
  const timeout=setTimeout(()=>c.abort(),120_000);
  try{
   await saveAuthorizedApk(base+'apk',token,{scope:scopeBody()},c.signal);
   if(pending.current===c)setDownload('idle');
  }catch{if(pending.current===c)setDownload('error');}
  finally{clearTimeout(timeout);if(pending.current===c)pending.current=null;}
 }
 return <section aria-label="ติดตั้ง SmartCarConnect บน Android" className="space-y-2 rounded-xl border border-border bg-surface p-3">
  <h3 className="font-semibold">ติดตั้ง SmartCarConnect บน Android</h3>
  <p className="text-sm">ติดตั้งครั้งแรก แล้วกลับมาที่หน้ารถนี้ การดาวน์โหลดหรือติดตั้งยังไม่เปิดการแชร์ตำแหน่ง</p>
  {authorized.apkAvailable?<Button type="button" className="min-h-11 w-auto px-3 py-2 text-sm" disabled={download==='busy'} onClick={()=>void getPackage()}>{download==='busy'?'กำลังดาวน์โหลด…':'ดาวน์โหลดแอปสำหรับ Android'}</Button>:
   <p role="status" className="text-sm text-muted-foreground">ยังไม่มีไฟล์ติดตั้งพร้อมดาวน์โหลดจากหน้ารถนี้</p>}
  {download==='error'&&<p role="status" className="text-sm">ดาวน์โหลดไม่สำเร็จ กรุณาตรวจสอบการเชื่อมต่อหรือสิทธิ์เข้าถึงรถคันนี้</p>}
 </section>;
}
