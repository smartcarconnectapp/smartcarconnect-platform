import {useEffect,useRef,useState} from 'react';
import {Button} from './components/ui/button';
import {Camera,Image as ImageIcon} from 'lucide-react';
import {DOCUMENT_OCR_ENGINE,prepareImage,recognizeDocument} from './local-ocr';
import {suggestDocument,validDocumentValue,type DocumentField,type DocumentValues} from './document-values';
const names:Record<DocumentField,string>={amount:'ยอดจ่ายจริง (บาท)',quantity:'ปริมาณ (ลิตร / kWh)',unitPrice:'ราคาต่อหน่วย',expiresOn:'วันหมดอายุ',effectiveFrom:'วันเริ่มมีผล',paidOn:'วันที่จ่ายจริง'};
export function DocumentReview({fields,disabled,onApply}:{fields:readonly DocumentField[];disabled:boolean;onApply:(v:DocumentValues)=>void}){
 const [open,setOpen]=useState(false),[preview,setPreview]=useState(''),[result,setResult]=useState<{text:string;confidence:number|null;elapsedMs:number}|null>(null),[values,setValues]=useState<DocumentValues>({}),[source,setSource]=useState<DocumentValues>({}),[busy,setBusy]=useState(false),[status,setStatus]=useState('');
 const job=useRef<AbortController|null>(null),seq=useRef(0),url=useRef(''),camera=useRef<HTMLInputElement>(null),gallery=useRef<HTMLInputElement>(null);
 const clear=()=>{++seq.current;job.current?.abort();job.current=null;if(url.current)URL.revokeObjectURL(url.current);url.current='';setPreview('');setResult(null);setValues({});setSource({});setBusy(false);};
 useEffect(()=>()=>{++seq.current;job.current?.abort();if(url.current)URL.revokeObjectURL(url.current);},[]);
 // When canonical submission starts, no stale OCR completion may modify the draft.
 useEffect(()=>{if(disabled){clear();setOpen(false);}},[disabled]);
 async function select(e:React.ChangeEvent<HTMLInputElement>){
  const file=e.currentTarget.files?.[0];e.currentTarget.value='';if(!file||disabled||job.current)return;
  clear();const n=++seq.current,ctrl=new AbortController();job.current=ctrl;setBusy(true);setStatus('กำลังเตรียมภาพบนอุปกรณ์');
  let canvas:HTMLCanvasElement|undefined;
  try{
   canvas=await prepareImage(file);if(n!==seq.current)return;
   const blob=await new Promise<Blob|null>(r=>canvas!.toBlob(r,'image/jpeg',.85));if(n!==seq.current)return;if(!blob)throw Error('เปิดภาพไม่ได้');
   url.current=URL.createObjectURL(blob);setPreview(url.current);setStatus('กำลังอ่านเอกสารภาษาไทยและอังกฤษบนอุปกรณ์');
   const r=await recognizeDocument(canvas,ctrl.signal,p=>{if(n===seq.current)setStatus('กำลังอ่านเอกสาร '+p+'%');});if(n!==seq.current)return;
   const proposed=suggestDocument(r.text,r.confidence,fields);setResult(r);setValues(proposed.values);setSource(proposed.source);
   setStatus(Object.keys(proposed.values).length?'ตรวจสอบค่าที่เสนอเทียบกับเอกสารก่อนใช้':'ไม่พบค่าที่ชัดเจน กรุณากรอกเฉพาะค่าที่ตรวจสอบเอง');
  }catch{if(n===seq.current)setStatus('อ่านภาพไม่สำเร็จ สามารถกรอกเองหรือใช้ภาพอื่นได้');}
  finally{if(canvas){canvas.width=0;canvas.height=0;}if(n===seq.current){job.current=null;setBusy(false);}}
 }
 const valid=fields.some(f=>!!values[f])&&fields.every(f=>!values[f]||validDocumentValue(f,values[f]!));
 return <section aria-label="อ่านใบเสร็จหรือเอกสาร" className="space-y-2 rounded-xl border border-border p-3">
 <Button type="button" disabled={disabled} className="bg-surface text-action-ink ring-1 ring-border" onClick={()=>{if(open){clear();setStatus('');}setOpen(!open);}}>{open?'ปิดการอ่านเอกสาร':'อ่านใบเสร็จ / เอกสารจากภาพ (ไม่บังคับ)'}</Button>
 {open&&<><p className="text-xs text-muted-foreground">อ่านภาพบนอุปกรณ์เท่านั้น ไม่อัปโหลดภาพหรือข้อความ ไม่บันทึกยอดอัตโนมัติ ตรวจสอบกับใบเสร็จจริงและประวัติเดิมก่อนใช้ค่าที่เสนอ</p>
 <input ref={camera} type="file" accept="image/jpeg,image/png" capture="environment" disabled={disabled||busy} className="hidden" aria-label="ถ่ายภาพเอกสาร" onChange={select}/>
 <input ref={gallery} type="file" accept="image/jpeg,image/png" disabled={disabled||busy} className="hidden" aria-label="เลือกภาพเอกสาร" onChange={select}/>
 <div className="flex flex-wrap gap-2"><Button type="button" disabled={disabled||busy} onClick={()=>camera.current?.click()}><Camera size={16}/> ถ่ายภาพ</Button><Button type="button" disabled={disabled||busy} onClick={()=>gallery.current?.click()}><ImageIcon size={16}/> เลือกภาพ</Button></div>
 {preview&&<img className="max-h-80 w-full object-contain" src={preview} alt="เอกสารสำหรับตรวจสอบ"/>}
 {status&&<p role="status" className="text-sm">{status}</p>}
 {result&&<><p className="text-xs text-muted-foreground">{DOCUMENT_OCR_ENGINE} · {(result.elapsedMs/1000).toFixed(1)} วินาที · ความเชื่อมั่น OCR {result.confidence===null?'ไม่ทราบ':Math.round(result.confidence)+'%'} (ไม่ใช่การรับรองความถูกต้อง)</p><details><summary>ข้อความที่อ่านได้ (อยู่บนอุปกรณ์)</summary><pre className="whitespace-pre-wrap break-words text-xs">{result.text}</pre></details></>}
 {fields.map(f=><label className="block text-sm" key={f}>{names[f]} ที่ตรวจสอบแล้ว<input type={f.endsWith('On')||f==='effectiveFrom'?'date':'text'} inputMode={f==='amount'||f==='quantity'||f==='unitPrice'?'decimal':undefined} className="w-full rounded-xl border border-border bg-surface px-3 py-2" disabled={busy||disabled} value={values[f]??''} onChange={e=>{setValues(v=>({...v,[f]:e.target.value}));setSource(v=>({...v,[f]:undefined}));}}/>{source[f]&&<small className="block text-muted-foreground break-words">จาก: {source[f]}</small>}</label>)}
 <p className="text-xs">เว้นค่าที่ไม่ทราบ กรอกเองได้เสมอ หากยอดจ่ายถูกบันทึกแล้วให้ใช้รายการเดิม ไม่สร้างค่าใช้จ่ายซ้ำ</p>
 <Button type="button" disabled={!valid||busy||disabled} onClick={()=>{const picked:DocumentValues={};for(const f of fields){const v=values[f];if(v&&validDocumentValue(f,v))picked[f]=v;}onApply(picked);clear();setOpen(false);setStatus('');}}>ใช้ค่าที่ตรวจสอบในแบบฟอร์ม</Button>
 {busy&&<Button type="button" onClick={()=>{clear();setStatus('ยกเลิกแล้ว กรุณากรอกเอง');}}>ยกเลิกการอ่าน</Button>}
 </>}
 </section>;
}
