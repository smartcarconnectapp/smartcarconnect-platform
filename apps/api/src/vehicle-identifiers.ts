import {createCipheriv,createDecipheriv,randomBytes} from 'node:crypto';
type Field='registration'|'vin';
export function parseIdentifierPayload(value:unknown):{registration:string|null;vin:string|null}|null{
 if(!value||typeof value!=='object'||Array.isArray(value))return null;
 const p=value as Record<string,unknown>;
 if(Object.keys(p).length!==2||!Object.hasOwn(p,'registration')||!Object.hasOwn(p,'vin'))return null;
 const norm=(v:unknown,max:number)=>{if(v===null||v==='')return null;if(typeof v!=='string'||v.length>max||/[\u0000-\u001f\u007f]/.test(v))return undefined;return v.trim()||null;};
 const registration=norm(p.registration,60),vin=norm(p.vin,32);
 if(registration===undefined||vin===undefined||(vin!==null&&!/^[A-Za-z0-9-]+$/.test(vin)))return null;
 return {registration,vin:vin?.toUpperCase()??null};
}
export function createVehicleIdentifierCodec(secret:string|undefined){
 if(!secret)return null;
 if(!/^[a-fA-F0-9]{64}$/.test(secret))throw Error('Invalid vehicle identifier key configuration');
 const key=Buffer.from(secret,'hex');
 const aad=(id:string,field:Field)=>Buffer.from('scc:vehicle:v1:'+id.toLowerCase()+':'+field);
 return {
  encrypt(id:string,field:Field,value:string|null){
   if(value===null)return null;
   const iv=randomBytes(12),cipher=createCipheriv('aes-256-gcm',key,iv);
   cipher.setAAD(aad(id,field));const data=Buffer.concat([cipher.update(value,'utf8'),cipher.final()]);
   return ['v1',iv.toString('base64url'),cipher.getAuthTag().toString('base64url'),data.toString('base64url')].join('.');
  },
  decrypt(id:string,field:Field,value:unknown){
   if(value===null)return null;
   if(typeof value!=='string'||!/^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{2,512}$/.test(value))throw Error('Invalid encrypted identifier');
   const [,iv,tag,data]=value.split('.');
   const decipher=createDecipheriv('aes-256-gcm',key,Buffer.from(iv,'base64url'));
   decipher.setAAD(aad(id,field));decipher.setAuthTag(Buffer.from(tag,'base64url'));
   return Buffer.concat([decipher.update(Buffer.from(data,'base64url')),decipher.final()]).toString('utf8');
  }
 };
}
