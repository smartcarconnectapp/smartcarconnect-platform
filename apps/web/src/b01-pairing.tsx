import {useState} from 'react';
import {IdentityPanel,type GarageAccess} from './identity';
import {Button} from './components/ui/button';

export type B01PairSetup={ticket:string;deviceDigest:string};
export function readB01PairSetup(hash:string):B01PairSetup|null {
 if(!hash.startsWith('#b01-pair?')||hash.length>350)return null;
 const params=new URLSearchParams(hash.slice('#b01-pair?'.length));
 if([...params.keys()].length!==2)return null;
 const ticket=params.get('ticket'),deviceDigest=params.get('deviceDigest');
 if(!ticket||!/^b01p\.[0-9a-f-]{36}\.[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}$/.test(ticket)||
    !deviceDigest||!/^[0-9a-f]{64}$/.test(deviceDigest))return null;
 return {ticket,deviceDigest};
}
export function B01Pairing({setup}:{setup:B01PairSetup}) {
 const [access,setAccess]=useState<GarageAccess|null>(null),[consent,setConsent]=useState(false);
 const [stage,setStage]=useState<'ready'|'busy'|'ok'|'error'>('ready');
 async function accept(){
  if(!access||!consent||stage==='busy'||stage==='ok')return;
  setStage('busy');
  try{
   const r=await fetch('/api/b01/android/redeem',{method:'POST',cache:'no-store',redirect:'error',
    headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},
    body:JSON.stringify({...setup,acceptWorkLocationConsent:true}),signal:AbortSignal.timeout(10000)});
   const result=await r.json();
   if(!r.ok||result?.status!=='ready')throw Error();
   setStage('ok');
  }catch{setStage('error');}
 }
 return <main className="mx-auto max-w-lg space-y-4 p-4">
  <h1 className="text-xl font-bold">ยืนยันโทรศัพท์สำหรับ GPS เวลางาน</h1>
  {stage==='ok'?<p role="status">ยืนยันแล้ว กลับไปที่แอป Android แล้วกด «ตรวจการลงทะเบียน» ได้เลย</p>:<>
   <p className="text-sm">ลงชื่อด้วยบัญชีคนขับที่เจ้าของมอบหมาย ถ้าต้องลงชื่อเข้าใช้ก่อน ให้กลับไปเปิดหน้ายืนยันจาก Android อีกครั้ง</p>
   <IdentityPanel profileOpen={!access} onGarageAccess={setAccess}/>
   {access&&<>
    <label className="flex gap-2 text-sm"><input type="checkbox" checked={consent} onChange={e=>setConsent(e.target.checked)}/>
     ยินยอมให้เก็บตำแหน่งเฉพาะเมื่อเริ่มงานและระบบยืนยันเวลางาน สามารถหยุดได้จากแอป</label>
    <Button disabled={!consent||stage==='busy'} onClick={()=>void accept()}>ยืนยันโทรศัพท์</Button>
   </>}
   {stage==='error'&&<p role="status">ยังยืนยันไม่ได้ ตรวจว่าบัญชีและรหัสตรงกับที่ได้รับ หรือกลับไปที่แอป Android แล้วกดตรวจการลงทะเบียน</p>}
  </>}
 </main>;
}
