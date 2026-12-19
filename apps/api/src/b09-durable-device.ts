import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';

type Action='verify'|'rotate';
export type DurableDeviceStore={credential(device:string,digest:string,action:Action,next:string|null):Promise<Date|null>};
const token=/^sccad1\.([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.([A-Za-z0-9_-]{43})$/;
const prefix='/api/b09/durable-device/';
export async function handleDurableDevice(req:IncomingMessage,res:ServerResponse,store:DurableDeviceStore|undefined,
 body:(req:IncomingMessage)=>Promise<Record<string,unknown>|null>):Promise<boolean>{
 const path=new URL(req.url??'/', 'http://localhost').pathname;
 if(!path.startsWith(prefix))return false;
 const send=(status:number,data:Record<string,unknown>)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data));return true;};
 if(!store)return send(404,{status:'unavailable'});
 const action=path.slice(prefix.length);
 if(req.method!=='POST'||(action!=='verify'&&action!=='rotate'))return send(404,{status:'invalid'});
 const auth=req.headers.authorization;
 const match=typeof auth==='string'&&auth.startsWith('Bearer ')?token.exec(auth.slice(7)):null;
 if(!match)return send(401,{status:'denied'});
 const payload=await body(req);
 if(!payload||(action==='verify'?Object.keys(payload).length!==0:Object.keys(payload).length!==1||typeof payload.nextDigest!=='string'||!/^[a-f0-9]{64}$/.test(payload.nextDigest)))return send(400,{status:'invalid'});
 try{
   const digest=createHash('sha256').update(match[0],'utf8').digest('hex');
   const expiry=await store.credential(match[1]!,digest,action,action==='rotate'?payload.nextDigest as string:null);
   if(!expiry)return send(403,{status:'denied'});
   return send(200,{status:'ready',validUntil:expiry.toISOString()});
 }catch{return send(503,{status:'unavailable'});}
}

// Parameterized adapter; only wired by the explicit DEV switch. DB ACL remains closed
// until deployment uses a limited database entrypoint. No vehicle or capture access here.
type DeviceQuery=(statement:string,bind:string[]|Array<string|null>)=>Promise<{rows:Array<{valid_until:Date|null}>}>;
export function createDurableDeviceStore(query:DeviceQuery):DurableDeviceStore{
 return {async credential(device,digest,action,next){
   const result=await query('select scc.b09_durable_android_credential($1::uuid,$2::text,$3::text,$4::text) as valid_until',
     [device,digest,action,next]);
   const expiry=result.rows[0]?.valid_until;
   return expiry instanceof Date&&Number.isFinite(expiry.getTime())?expiry:null;
 }};
}
