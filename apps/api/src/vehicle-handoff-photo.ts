import {isJpeg,parsedImage} from './temporary-evidence.js';
import type {IncomingMessage} from 'node:http';

// Strip ancillary JPEG segments on the server as well as re-encoding in the browser.
// Only accept the coding markers emitted by baseline/progressive JPEG encoders.
export function stripHandoffPhoto(value:unknown):Buffer|null{
 const b=parsedImage(value);
 if(!b)return null;
 const parts=[b.subarray(0,2)];
 let i=2,inScan=false,sawScan=false;
 while(i<b.length){
  if(inScan){
   const start=i;
   while(i<b.length){
    if(b[i++]!==255)continue;
    const mark=i-1;
    while(b[i]===255)i++;
    if(i>=b.length)return null;
    const m=b[i++];
    if(m===0||(m>=0xd0&&m<=0xd7))continue;
    i=mark;break;
   }
   parts.push(b.subarray(start,i));inScan=false;
  }
  const start=i;
  if(b[i++]!==255)return null;
  while(b[i]===255)i++;
  const m=b[i++];
  if(m===0xd9){
   if(i!==b.length||!sawScan)return null;
   const clean=Buffer.concat([...parts,b.subarray(start,i)]);
   return isJpeg(clean)?clean:null;
  }
  if(i+2>b.length)return null;
  const size=b.readUInt16BE(i);
  if(size<2||i+size>b.length)return null;
  i+=size;
  if((m>=0xe0&&m<=0xef)||m===0xfe)continue;
  if(![0xc0,0xc2,0xc4,0xda,0xdb,0xdd].includes(m))return null;
  parts.push(b.subarray(start,i));
  if(m===0xda){inScan=true;sawScan=true;}
 }
 return null;
}
export async function readHandoffPhotoBody(req:IncomingMessage):Promise<Record<string,unknown>|null>{
 try{
  if(!/^application\/json(?:;|$)/i.test(req.headers['content-type']??''))return null;
  const limit=700000;
  if(Number(req.headers['content-length']??0)>limit)return null;
  const chunks:Buffer[]=[];let size=0;
  for await(const chunk of req){const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);size+=b.length;if(size>limit)return null;chunks.push(b);}
  const parsed=JSON.parse(Buffer.concat(chunks).toString('utf8'));
  return parsed&&typeof parsed==='object'&&!Array.isArray(parsed)?parsed:null;
 }catch{return null;}
}
