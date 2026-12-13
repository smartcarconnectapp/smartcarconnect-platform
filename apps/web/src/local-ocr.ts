import {readLcdWithEdgeRecovery} from './seven-segment';
// Local transient OCR. No image or extracted text is sent to a remote OCR service.
export const OCR_ENGINE='Tesseract.js 6.0.1 / core 6.1.2 / eng best_int';
export type OdometerSuggestion={km:string|null;confidence:number|null;text:string;engine?:string};
export type ImageCrop={x:number;y:number;w:number;h:number};
const MAX_BYTES=10*1024*1024,MAX_PIXELS=24_000_000;
function dimensions(b:Uint8Array):[number,number]{
 const d=new DataView(b.buffer,b.byteOffset,b.byteLength);
 if(b.length>=24&&[137,80,78,71,13,10,26,10].every((v,i)=>b[i]===v)&&d.getUint32(12)===0x49484452)return [d.getUint32(16),d.getUint32(20)];
 if(b[0]===255&&b[1]===216){
  let i=2;
  while(i+4<b.length){
   if(b[i++]!==255)break;
   while(b[i]===255)i++;
   const marker=b[i++];
   if(marker===0xda||marker===0xd9)break;
   if(marker===0x01||(marker>=0xd0&&marker<=0xd7))continue;
   if(i+2>b.length)break;
   const n=d.getUint16(i);if(n<2||i+n>b.length)break;
   if([0xc0,0xc1,0xc2,0xc3,0xc5,0xc6,0xc7,0xc9,0xca,0xcb,0xcd,0xce,0xcf].includes(marker)&&n>=8)return [d.getUint16(i+5),d.getUint16(i+3)];
   i+=n;
  }
 }
 throw Error('รองรับภาพ JPEG หรือ PNG เท่านั้น');
}
export async function prepareImage(file:File):Promise<HTMLCanvasElement>{
 if(file.size===0||file.size>MAX_BYTES||!['image/jpeg','image/png'].includes(file.type))throw Error('เลือกภาพ JPEG หรือ PNG ขนาดไม่เกิน 10 MB');
 const bytes=new Uint8Array(await file.arrayBuffer()),[w,h]=dimensions(bytes);
 if(w<1||h<1||w>10000||h>10000||w*h>MAX_PIXELS)throw Error('ภาพใหญ่เกินไป กรุณาครอปบริเวณเลขไมล์ก่อน');
 const bitmap=await createImageBitmap(file);
 try{
  if(bitmap.width*bitmap.height>MAX_PIXELS)throw Error('ภาพใหญ่เกินไป');
  const scale=Math.min(1,2000/Math.max(bitmap.width,bitmap.height));
  const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));
  const ctx=canvas.getContext('2d');if(!ctx)throw Error('อุปกรณ์นี้ไม่รองรับการอ่านภาพ');
  ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);return canvas;
 }finally{bitmap.close();}
}
export async function cropOdometerImage(blob:Blob,crop:ImageCrop):Promise<HTMLCanvasElement>{
 const bitmap=await createImageBitmap(blob);
 try{
  const x=Math.max(0,Math.floor(crop.x*bitmap.width)),y=Math.max(0,Math.floor(crop.y*bitmap.height));
  const w=Math.min(bitmap.width-x,Math.ceil(crop.w*bitmap.width)),h=Math.min(bitmap.height-y,Math.ceil(crop.h*bitmap.height));
  if(w<16||h<16)throw Error('กรอบเล็กเกินไป กรุณาเลือกตัวเลขทั้งหมดอีกครั้ง');
  const scale=Math.min(1,1600/w,600/h),canvas=document.createElement('canvas');
  canvas.width=Math.max(1,Math.round(w*scale));canvas.height=Math.max(1,Math.round(h*scale));
  const ctx=canvas.getContext('2d');if(!ctx)throw Error('อุปกรณ์นี้ไม่รองรับการอ่านภาพ');
  ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,x,y,w,h,0,0,canvas.width,canvas.height);
  return canvas;
 }finally{bitmap.close();}
}
export async function recognizeCroppedOdometer(canvas:HTMLCanvasElement,signal:AbortSignal,progress:(value:number)=>void):Promise<OdometerSuggestion>{
 signal.throwIfAborted();
 const ctx=canvas.getContext('2d');if(!ctx)throw Error('อุปกรณ์นี้ไม่รองรับการอ่านภาพ');
 const rgba=ctx.getImageData(0,0,canvas.width,canvas.height).data;
 const gray=new Uint8Array(canvas.width*canvas.height);
 for(let i=0;i<gray.length;i++)gray[i]=Math.round(.299*rgba[4*i]+.587*rgba[4*i+1]+.114*rgba[4*i+2]);
 const digits=readLcdWithEdgeRecovery(gray,canvas.width,canvas.height);
 if(digits!==null)return {km:String(Number(digits)),confidence:null,text:digits,engine:'Local seven-segment v3'};
 // Generic printed digits remain supported. Do not turn ambiguous segments into guessed values.
 const fallback=await recognizeOdometer(canvas,signal,progress);
 return {...fallback,engine:'Local seven-segment v3 (ไม่พบผล) → '+OCR_ENGINE};
}
export function suggestOdometer(text:string,confidence:number):OdometerSuggestion{
 const shown=text.trim().slice(0,300);
 const normalized=shown.replace(/[๐-๙]/g,c=>String(c.charCodeAt(0)-0x0e50));
 // Never concatenate separate numbers, guess from trip readings, or silently strip decimal points.
 const match=normalized.match(/^\s*(?:ODO\s*[: ]\s*)?((?:\d{1,9}|\d{1,3}(?:,\d{3}){1,2}))\s*(?:km|กม\.?)?\s*$/i);
 const valid=Number.isFinite(confidence)&&confidence>=0&&confidence<=100;
 const digits=match?.[1].replace(/,/g,'');
 return {km:valid&&confidence>=70&&digits?String(Number(digits)):null,confidence:valid?confidence:null,text:shown};
}
export async function recognizeOdometer(canvas:HTMLCanvasElement,signal:AbortSignal,progress:(value:number)=>void):Promise<OdometerSuggestion>{
 const {createWorker,PSM}=await import('tesseract.js');
 signal.throwIfAborted();
 let worker:Awaited<ReturnType<typeof createWorker>>|undefined;
 let stopped=false;
 let timer:number|undefined;
 let abort=()=>{};
 const boundary=new Promise<never>((_,reject)=>{
  abort=()=>reject(Error('ยกเลิกการอ่านภาพ'));
  signal.addEventListener('abort',abort,{once:true});
  timer=window.setTimeout(()=>reject(Error('ใช้เวลาอ่านภาพนานเกินไป กรุณากรอกเอง')),45_000);
 });
 try{
  const path=new URL('/ocr/v1/',location.origin).href;
  const initialization=createWorker('eng',1,{workerPath:path+'worker.min.js',corePath:path+'core',langPath:path+'lang',workerBlobURL:false,cacheMethod:'none',logger:m=>{if(!stopped&&Number.isFinite(m.progress))progress(Math.round(m.progress*100));}});
  // If cancellation occurs during initialization, terminate when the worker becomes available.
  void initialization.then(w=>{if(stopped)void w.terminate().catch(()=>{});else worker=w;},()=>{});
  const w=await Promise.race([initialization,boundary]);worker=w;
  signal.throwIfAborted();
  await Promise.race([w.setParameters({tessedit_pageseg_mode:PSM.SINGLE_LINE}),boundary]);
  const {data}=await Promise.race([w.recognize(canvas),boundary]);
  return suggestOdometer(data.text,data.confidence);
 }finally{
  stopped=true;window.clearTimeout(timer);signal.removeEventListener('abort',abort);
  if(worker)void worker.terminate().catch(()=>{});
 }
}

// Thai/English document capture: same-origin versioned assets, no persistent OCR cache.
export const DOCUMENT_OCR_ENGINE='Tesseract.js 6.0.1 / core 6.1.2 / tha+eng best_int 1.0.0';
export async function recognizeDocument(canvas:HTMLCanvasElement,signal:AbortSignal,progress:(value:number)=>void):Promise<{text:string;confidence:number|null;elapsedMs:number}>{
 const started=performance.now(),{createWorker,PSM}=await import('tesseract.js');signal.throwIfAborted();
 let worker:Awaited<ReturnType<typeof createWorker>>|undefined,stopped=false,timer:number|undefined,abort=()=>{};
 const boundary=new Promise<never>((_,reject)=>{abort=()=>reject(Error('ยกเลิกการอ่านเอกสาร'));signal.addEventListener('abort',abort,{once:true});timer=window.setTimeout(()=>reject(Error('อ่านเอกสารนานเกินไป กรุณากรอกเอง')),45_000);});
 try{
  const path=new URL('/ocr/v1/',location.origin).href;
  const initialization=createWorker(['tha','eng'],1,{workerPath:path+'worker.min.js',corePath:path+'core',langPath:path+'lang',workerBlobURL:false,cacheMethod:'none',logger:m=>{if(!stopped&&Number.isFinite(m.progress))progress(Math.round(m.progress*100));}});
  void initialization.then(w=>{if(stopped)void w.terminate().catch(()=>{});else worker=w;},()=>{});
  const w=await Promise.race([initialization,boundary]);worker=w;signal.throwIfAborted();
  await Promise.race([w.setParameters({tessedit_pageseg_mode:PSM.AUTO}),boundary]);
  const {data}=await Promise.race([w.recognize(canvas),boundary]);
  return {text:data.text.slice(0,12000),confidence:Number.isFinite(data.confidence)&&data.confidence>=0&&data.confidence<=100?data.confidence:null,elapsedMs:Math.round(performance.now()-started)};
 }finally{stopped=true;window.clearTimeout(timer);signal.removeEventListener('abort',abort);if(worker)void worker.terminate().catch(()=>{});}
}
