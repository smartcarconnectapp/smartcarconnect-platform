import {useEffect,useRef,useState} from 'react';
import {useNavigationGuard} from './navigation';

export function DeactivateAccount({token,finish,disabled}:{token:string;finish:()=>Promise<void>;disabled:boolean}){
 const gps=import.meta.env.VITE_SCC_CLOSE_SERVER_GPS==='true';
 const [challenge,setChallenge]=useState(''),[checked,setChecked]=useState(false);
 const [pending,setPending]=useState(false),[notice,setNotice]=useState('');
 const request=useRef<AbortController|null>(null);
 useNavigationGuard(pending);
 function reset(){setChallenge('');setChecked(false);}
 useEffect(()=>{
  const hide=()=>{if(document.hidden)reset();};
  document.addEventListener('visibilitychange',hide);
  return ()=>{document.removeEventListener('visibilitychange',hide);request.current?.abort();request.current=null;};
 },[]);
 useEffect(()=>{
  if(!challenge)return;
  const t=setTimeout(()=>{reset();setNotice('หมดเวลายืนยัน โปรดตรวจบัญชีอีกครั้ง');},300000);
  return ()=>clearTimeout(t);
 },[challenge]);
 async function submit(confirm:boolean){
  if(request.current||disabled||document.hidden||(confirm&&(!challenge||!checked)))return;
  const c=new AbortController();request.current=c;setPending(true);setNotice('');
  try{
   const res=await fetch('/api/identity/requests/deactivate',{method:'POST',redirect:'error',cache:'no-store',
    signal:AbortSignal.any([c.signal,AbortSignal.timeout(12000)]),
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
    body:JSON.stringify({...(confirm?{action:'confirm',confirmed:true,challenge}:{action:'preview'}),...(gps?{clearServerGps:true}:{})})});
   const data=await res.json();
   if(c.signal.aborted)return;
   reset();
   if(res.status===409){
    setNotice(data.reason==='vehicles'?'กรุณาโอนรถหรือยกเลิกการบันทึกรถที่ยังใช้งานอยู่ และตรวจรายการรอยืนยันก่อนปิดบัญชี':
     data.reason==='organization'?'กรุณาตรวจสิทธิ์ผู้ดูแลหรือส่งต่อความรับผิดชอบขององค์กรก่อนปิดบัญชี':
     data.reason==='processing'?'มีคำขอที่กำลังดำเนินการ กรุณาตรวจสถานะก่อน':'คำยืนยันใช้ไม่ได้แล้ว กรุณาตรวจบัญชีใหม่');return;
   }
   if(!res.ok||data.deleted!==false)throw Error();
   if(!confirm&&data.status==='preview'&&typeof data.challenge==='string'&&/^[a-f0-9-]{36}$/.test(data.challenge)){
    if(!document.hidden)setChallenge(data.challenge);
   }else if(confirm&&data.status==='disabled'){await finish();}
   else throw Error();
  }catch{
   if(!c.signal.aborted){reset();setNotice('ไม่สามารถยืนยันผลได้ โปรดเปิดแอปใหม่เพื่อตรวจสถานะบัญชี');}
  }finally{if(request.current===c){request.current=null;setPending(false);}}
 }
 return <section aria-label="ปิดใช้งานบัญชี" className="mt-3 space-y-3 rounded-xl border border-border p-3 text-sm">
  <h4 className="font-semibold">ปิดใช้งานบัญชี</h4>
  <p>{gps?'เมื่อยืนยัน ระบบจะปิดบัญชีทุกอุปกรณ์และลบประวัติพิกัด GPS ที่บัญชีนี้ส่งไว้บนเซิร์ฟเวอร์อย่างถาวร ไม่ลบข้อมูลในโทรศัพท์ เลขไมล์ที่บันทึกไว้ หรือพิกัดของผู้ใช้อื่น':'หยุดการเข้าถึงจากทุกอุปกรณ์โดยไม่ลบข้อมูลถาวร ประวัติรถยังอยู่ และรถที่โอนสำเร็จแล้วไม่เปลี่ยนแปลง'}</p>
  {notice&&<p role="status">{notice}</p>}
  {!challenge?<button type="button" disabled={disabled||pending} className="min-h-11 underline" onClick={()=>void submit(false)}>ตรวจก่อนปิดบัญชี</button>:<>
   <p>บัญชีนี้จะใช้แอปไม่ได้แม้เข้าสู่ระบบใหม่ สิทธิ์ที่เคยได้รับและการเชื่อมต่อโทรศัพท์จะสิ้นสุดลง นี่ไม่ใช่การออกจากระบบชั่วคราว</p>
   <label className="flex min-h-11 items-center gap-2"><input type="checkbox" checked={checked} disabled={pending||disabled} onChange={e=>setChecked(e.target.checked)}/>ฉันต้องการปิดบัญชีนี้ทุกอุปกรณ์{gps?' และลบประวัติพิกัด GPS ของฉันบนเซิร์ฟเวอร์':''}</label>
   <button type="button" className="block min-h-11 underline" disabled={pending} onClick={reset}>ยังไม่ปิดบัญชี</button>
   <button type="button" className="min-h-11 w-full rounded-lg bg-red-700 px-2 text-white disabled:opacity-50" disabled={!checked||disabled||pending} onClick={()=>void submit(true)}>ยืนยันปิดใช้งานบัญชี</button>
  </>}
 </section>;
}
