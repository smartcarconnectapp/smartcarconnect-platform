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
 if(w<1||h<1||w>10000||h>10000||w*h>MAX_PIXELS)throw Error('ภาพใหญ่เกินไป กรุณาครอปบริเวณข้อมูลที่ต้องการก่อน');
 const bitmap=await createImageBitmap(file);
 try{
  if(bitmap.width*bitmap.height>MAX_PIXELS)throw Error('ภาพใหญ่เกินไป');
  const scale=Math.min(1,2000/Math.max(bitmap.width,bitmap.height));
  const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));
  const ctx=canvas.getContext('2d');if(!ctx)throw Error('อุปกรณ์นี้ไม่รองรับการเปิดภาพ');
  ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);return canvas;
 }finally{bitmap.close();}
}

const cap=524288;
export async function compact(file:File){
 const original=await prepareImage(file),c=document.createElement('canvas');
 try{
  const scale=Math.min(1,1600/Math.max(original.width,original.height));
  c.width=Math.max(1,Math.round(original.width*scale));c.height=Math.max(1,Math.round(original.height*scale));
  const ctx=c.getContext('2d');if(!ctx)throw Error('เปิดภาพไม่ได้');
  ctx.drawImage(original,0,0,c.width,c.height);
  for(const quality of [.86,.72,.58]){
   const b=await new Promise<Blob|null>(resolve=>c.toBlob(resolve,'image/jpeg',quality));
   if(b&&b.size<=cap)return b;
  }
  throw Error('ภาพยังใหญ่เกิน 512 KB กรุณาเลือกภาพเฉพาะข้อมูลที่ต้องการ');
 }finally{original.width=0;original.height=0;c.width=0;c.height=0;}
}
export async function base64(b:Blob){const bytes=new Uint8Array(await b.arrayBuffer());let s='';for(let i=0;i<bytes.length;i+=8192)s+=String.fromCharCode(...bytes.subarray(i,i+8192));return btoa(s);}
