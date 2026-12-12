import {useEffect,useRef,useState} from 'react';
import {Camera,Image as ImageIcon} from 'lucide-react';
import {Button} from './components/ui/button';
import {OCR_ENGINE,prepareImage,recognizeOdometer,cropOdometerImage,recognizeCroppedOdometer,type OdometerSuggestion,type ImageCrop} from './local-ocr';

export function OdometerOcr({disabled,onApply}:{disabled:boolean;onApply:(km:string)=>void}){
 const [preview,setPreview]=useState(''),[result,setResult]=useState<OdometerSuggestion|null>(null),[km,setKm]=useState(''),[status,setStatus]=useState(''),[busy,setBusy]=useState(false);
 const job=useRef<AbortController|null>(null),sequence=useRef(0),url=useRef('');
 const cameraInput=useRef<HTMLInputElement>(null),galleryInput=useRef<HTMLInputElement>(null);
 const [cropping,setCropping]=useState(false),[crop,setCrop]=useState<ImageCrop|null>(null);
 const source=useRef<Blob|null>(null),drag=useRef<{id:number;x:number;y:number}|null>(null);
 function selected(e:React.ChangeEvent<HTMLInputElement>){const f=e.currentTarget.files?.[0];e.currentTarget.value='';if(f)void scan(f);}
 function clearPreview(){if(url.current)URL.revokeObjectURL(url.current);url.current='';source.current=null;drag.current=null;setPreview('');setCrop(null);setCropping(false);}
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
   source.current=blob;url.current=URL.createObjectURL(blob);setPreview(url.current);
   setStatus('กำลังอ่านภาพบนอุปกรณ์');
   const r=await recognizeOdometer(canvas,ctrl.signal,p=>{if(n===sequence.current)setStatus('กำลังอ่านภาพบนอุปกรณ์ '+p+'%');});
   if(n!==sequence.current)return;
   setResult(r);setKm(r.km??'');setStatus(r.km?'ตรวจสอบเลขไมล์จากภาพก่อนนำไปใช้':'ยังอ่านเลขไมล์ได้ไม่ชัดเจน เลือกกรอบเฉพาะตัวเลขแล้วอ่านใหม่ หรือกรอกเอง');
  }catch(e){if(n===sequence.current)setStatus(e instanceof Error&&e.message.length<160?e.message:'อ่านภาพไม่สำเร็จ กรุณากรอกเอง');}
  finally{if(canvas){canvas.width=0;canvas.height=0;}if(n===sequence.current){job.current=null;setBusy(false);}}
 }
 function point(e:React.PointerEvent<HTMLDivElement>){
  const b=e.currentTarget.getBoundingClientRect();
  return {x:Math.min(1,Math.max(0,(e.clientX-b.left)/b.width)),y:Math.min(1,Math.max(0,(e.clientY-b.top)/b.height))};
 }
 function moveCrop(e:React.PointerEvent<HTMLDivElement>){
  const a=drag.current;if(!a||a.id!==e.pointerId)return;
  const b=point(e);setCrop({x:Math.min(a.x,b.x),y:Math.min(a.y,b.y),w:Math.abs(a.x-b.x),h:Math.abs(a.y-b.y)});
 }
 async function retryCrop(){
  const blob=source.current,selectedCrop=crop;if(!blob||!selectedCrop||selectedCrop.w<.02||selectedCrop.h<.02||disabled||job.current)return;
  const n=++sequence.current,ctrl=new AbortController();job.current=ctrl;setBusy(true);setCropping(false);drag.current=null;setKm('');setResult(null);setStatus('กำลังอ่านเฉพาะกรอบบนอุปกรณ์');
  let canvas:HTMLCanvasElement|undefined;
  try{
   canvas=await cropOdometerImage(blob,selectedCrop);if(n!==sequence.current)return;
   const r=await recognizeCroppedOdometer(canvas,ctrl.signal,p=>{if(n===sequence.current)setStatus('กำลังอ่านเฉพาะกรอบ '+p+'%');});
   if(n!==sequence.current)return;
   setResult(r);setKm(r.km??'');setStatus(r.km?'ตรวจสอบตัวเลขทุกหลักกับภาพก่อนนำไปใช้':'ยังอ่านไม่ได้ กรุณาเลือกกรอบใหม่หรือกรอกเอง');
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
 {preview&&<div className="space-y-2">
 <p className="text-xs text-muted-foreground">ถ้าอ่านไม่ตรง ให้เลือกกรอบครอบตัวเลข ODO ทุกหลักเท่านั้น ไม่รวมคำว่า ODO หรือเข็มหน้าปัด</p>
 <div className="flex justify-center">
 <div aria-label="พื้นที่เลือกกรอบเลขไมล์" className={'relative inline-block max-w-full '+(cropping?'touch-none cursor-crosshair':'')}
 onPointerDown={e=>{if(!cropping||busy||disabled||!e.isPrimary)return;e.preventDefault();const p=point(e);drag.current={id:e.pointerId,...p};e.currentTarget.setPointerCapture(e.pointerId);setCrop({x:p.x,y:p.y,w:0,h:0});}}
 onPointerMove={moveCrop}
 onPointerUp={e=>{moveCrop(e);if(drag.current?.id===e.pointerId)drag.current=null;}}
 onPointerCancel={()=>{drag.current=null;setCrop(null);}}>
 <img alt="ภาพสำหรับตรวจเลขไมล์" src={preview} draggable={false} className="block max-h-[420px] max-w-full w-auto h-auto select-none"/>
 {crop&&<span aria-hidden="true" className="pointer-events-none absolute border-2 border-white ring-2 ring-deep bg-white/10" style={{left:crop.x*100+'%',top:crop.y*100+'%',width:crop.w*100+'%',height:crop.h*100+'%'}}/>}
 </div></div>
 <div className="flex flex-wrap gap-2">
 <Button type="button" className="bg-surface text-action-ink ring-1 ring-border" disabled={disabled||busy} onClick={()=>{setCropping(true);setCrop(null);setKm('');setResult(null);setStatus('ลากจากมุมหนึ่งไปอีกมุมหนึ่งให้ครอบตัวเลขทั้งหมด');}}>เลือกกรอบตัวเลข</Button>
 <Button type="button" disabled={disabled||busy||!crop||crop.w<.02||crop.h<.02} onClick={()=>void retryCrop()}>อ่านเฉพาะกรอบที่เลือก</Button>
 </div></div>}
 {status&&<p role="status" className="text-sm">{status}</p>}
 {result&&<><p className="text-xs break-words text-muted-foreground">ผลอ่าน: {result.text||'ไม่พบตัวเลข'} · {result.engine??OCR_ENGINE} · {result.confidence===null?'ต้องตรวจสอบตัวเลขด้วยตนเอง':'ความเชื่อมั่น OCR '+Math.round(result.confidence)+'% (ไม่ใช่ความถูกต้องที่รับรอง)'}</p>
 <label className="block text-sm">เลขไมล์ที่ตรวจสอบแล้ว<input aria-label="เลขไมล์ที่ตรวจสอบแล้ว" className="w-full rounded-xl border border-border bg-surface px-3 py-2" inputMode="numeric" maxLength={9} value={km} disabled={disabled||busy} onChange={e=>setKm(e.target.value)}/></label>
 <Button type="button" disabled={disabled||busy||cropping||!valid} onClick={()=>{onApply(km);clearPreview();setResult(null);setKm('');setStatus('นำตัวเลขไปใส่แบบฟอร์มแล้ว ตรวจสอบและกดบันทึกด้วยตนเอง');}}>ใช้เลขไมล์นี้ในแบบฟอร์ม</Button></>}
 {(busy||preview||result)&&<Button type="button" className="bg-surface text-action-ink ring-1 ring-border" onClick={cancel}>ยกเลิกการอ่านภาพ</Button>}
 </div>;
}
