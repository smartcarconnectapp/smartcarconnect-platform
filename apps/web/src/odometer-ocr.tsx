import {useEffect,useRef,useState} from 'react';
import {Camera,Image as ImageIcon} from 'lucide-react';
import {Button} from './components/ui/button';
import {OCR_ENGINE,prepareImage,recognizeOdometer,type OdometerSuggestion} from './local-ocr';

export function OdometerOcr({disabled,onApply}:{disabled:boolean;onApply:(km:string)=>void}){
 const [preview,setPreview]=useState(''),[result,setResult]=useState<OdometerSuggestion|null>(null),[km,setKm]=useState(''),[status,setStatus]=useState(''),[busy,setBusy]=useState(false);
 const job=useRef<AbortController|null>(null),sequence=useRef(0),url=useRef('');
 const cameraInput=useRef<HTMLInputElement>(null),galleryInput=useRef<HTMLInputElement>(null);
 function selected(e:React.ChangeEvent<HTMLInputElement>){const f=e.currentTarget.files?.[0];e.currentTarget.value='';if(f)void scan(f);}
 function clearPreview(){if(url.current)URL.revokeObjectURL(url.current);url.current='';setPreview('');}
 useEffect(()=>()=>{++sequence.current;job.current?.abort();if(url.current)URL.revokeObjectURL(url.current);},[]);
 function cancel(){++sequence.current;job.current?.abort();job.current=null;clearPreview();setResult(null);setKm('');setBusy(false);setStatus('ยกเลิกแล้ว สามารถกรอกเลขไมล์เองได้');}
 async function scan(file:File){
  if(disabled||job.current)return;
  const n=++sequence.current,ctrl=new AbortController();job.current=ctrl;setBusy(true);setStatus('กำลังเตรียมภาพ');setResult(null);setKm('');clearPreview();
  let canvas:HTMLCanvasElement|undefined;
  try{
   canvas=await prepareImage(file);if(n!==sequence.current)return;
   const blob=await new Promise<Blob|null>(resolve=>canvas!.toBlob(resolve,'image/png'));
   if(n!==sequence.current)return;
   if(!blob)throw Error('ไม่สามารถเปิดภาพได้');
   url.current=URL.createObjectURL(blob);setPreview(url.current);
   setStatus('กำลังอ่านภาพบนอุปกรณ์');
   const r=await recognizeOdometer(canvas,ctrl.signal,p=>{if(n===sequence.current)setStatus('กำลังอ่านภาพบนอุปกรณ์ '+p+'%');});
   if(n!==sequence.current)return;
   setResult(r);setKm(r.km??'');setStatus(r.km?'ตรวจสอบเลขไมล์จากภาพก่อนนำไปใช้':'ยังอ่านเลขไมล์ได้ไม่ชัดเจน กรุณากรอกเอง');
  }catch(e){if(n===sequence.current)setStatus(e instanceof Error&&e.message.length<160?e.message:'อ่านภาพไม่สำเร็จ กรุณากรอกเอง');}
  finally{if(canvas){canvas.width=0;canvas.height=0;}if(n===sequence.current){job.current=null;setBusy(false);}}
 }
 const valid=/^\d{1,9}$/.test(km);
 return <div aria-label="อ่านเลขไมล์จากภาพ" className="rounded-xl border border-border p-3 space-y-2">
 <p className="font-medium flex gap-2 items-center"><Camera size={17}/> อ่านเลขไมล์จากภาพ</p>
 <p className="text-xs text-muted-foreground">จอดรถก่อนถ่ายภาพ ให้เห็นเฉพาะเลขไมล์สะสม ODO ไม่ใช่ Trip ภาพจะไม่ถูกอัปโหลดหรือเก็บเป็นหลักฐานในขั้นตอนนี้</p>
 <div className="grid grid-cols-2 gap-2">
 <input ref={cameraInput} aria-label="ไฟล์ภาพจากกล้อง" className="hidden" type="file" accept="image/jpeg,image/png" capture="environment" disabled={disabled||busy} onChange={selected}/>
 <input ref={galleryInput} aria-label="ไฟล์ภาพจากคลัง" className="hidden" type="file" accept="image/jpeg,image/png" disabled={disabled||busy} onChange={selected}/>
 <Button type="button" className="min-w-0 px-2" disabled={disabled||busy} onClick={()=>cameraInput.current?.click()}><Camera size={17} className="shrink-0"/> ถ่ายภาพ</Button>
 <Button type="button" className="min-w-0 px-2 bg-surface text-action-ink ring-1 ring-border" disabled={disabled||busy} onClick={()=>galleryInput.current?.click()}><ImageIcon size={17} className="shrink-0"/> เลือกจากคลัง</Button>
 </div>
 <p className="text-xs text-muted-foreground">รองรับ JPEG / PNG ไม่เกิน 10 MB</p>
 {preview&&<img alt="ภาพสำหรับตรวจเลขไมล์" src={preview} className="max-h-48 w-full object-contain"/>}
 {status&&<p role="status" className="text-sm">{status}</p>}
 {result&&<><p className="text-xs break-words text-muted-foreground">ผลอ่าน: {result.text||'ไม่พบตัวเลข'} · ความเชื่อมั่น OCR {result.confidence===null?'ไม่ทราบ':Math.round(result.confidence)+'%'} (ไม่ใช่ความถูกต้องที่รับรอง) · {OCR_ENGINE}</p>
 <label className="block text-sm">เลขไมล์ที่ตรวจสอบแล้ว<input aria-label="เลขไมล์ที่ตรวจสอบแล้ว" className="w-full rounded-xl border border-border bg-surface px-3 py-2" inputMode="numeric" maxLength={9} value={km} disabled={disabled||busy} onChange={e=>setKm(e.target.value)}/></label>
 <Button type="button" disabled={disabled||busy||!valid} onClick={()=>{onApply(km);clearPreview();setResult(null);setKm('');setStatus('นำตัวเลขไปใส่แบบฟอร์มแล้ว ตรวจสอบและกดบันทึกด้วยตนเอง');}}>ใช้เลขไมล์นี้ในแบบฟอร์ม</Button></>}
 {(busy||preview||result)&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={cancel}>ยกเลิกการอ่านภาพ</Button>}
 </div>;
}
