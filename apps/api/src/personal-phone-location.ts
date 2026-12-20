import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';

type Body=Record<string,unknown>;
type Selection={shareId:string;vehicleId:string;periodId:string;scopeId:string};
type Action='start'|'stop'|'permit'|'ingest';
export type PersonalPhoneLocationStore=(device:string,digest:string,action:Action,selection:Selection,payload:Body)=>Promise<unknown>;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const handset=/^Bearer (sccad1\.([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\.[A-Za-z0-9_-]{43})$/;
const keys=['shareId','vehicleId','periodId','scopeId'] as const;
const iso=(v:unknown):v is string=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(v)&&Number.isFinite(Date.parse(v));
const fields={start:['consent','permission'],stop:[],permit:[],ingest:['eventId','occurredAt','latitude','longitude','accuracyMeters']} as const;
const codes={ready:200,denied:403,invalid:400,conflict:409,rate_limited:429} as const;
export function createPersonalPhoneLocationStore(query:(text:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>,kind:'personal'|'company'='personal'):PersonalPhoneLocationStore {
 return async(device,digest,action,s,payload)=>(await query(kind==='company'?'SELECT scc.b09_company_phone_location_for_vehicle($1::uuid,$2::text,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result':'SELECT scc.b09_personal_phone_location($1::uuid,$2::text,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result',
  [device,digest,action,s.shareId,s.vehicleId,s.periodId,s.scopeId,JSON.stringify(payload)])).rows[0]?.result;
}
export async function handlePersonalPhoneLocation(req:IncomingMessage,res:ServerResponse,store:PersonalPhoneLocationStore|undefined,readBody:(req:IncomingMessage)=>Promise<Body|null>,kind:'personal'|'company'='personal'){
 const path=kind==='company'?'/api/vehicles/company-phone-location':'/api/vehicles/personal-phone-location';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 const match=handset.exec(req.headers.authorization??'');
 if(!match)return send(401,{status:'denied'});
 try {
  const p=await readBody(req), action=p?.action;
  if(!p||(action!=='start'&&action!=='stop'&&action!=='permit'&&action!=='ingest')||
    keys.some(k=>typeof p[k]!=='string'||!uuid.test(p[k] as string)))return send(400,{status:'invalid'});
  const all:string[]=['action',...keys,...fields[action]];
  if(Object.keys(p).length!==all.length||!all.every(k=>Object.hasOwn(p,k)))return send(400,{status:'invalid'});
  if(action==='start'&&(p.consent!==true||p.permission!==true))return send(403,{status:'denied'});
  const s=Object.fromEntries(keys.map(k=>[k,p[k]])) as Selection;
  const payload=Object.fromEntries(fields[action].map(k=>[k,p[k]]));
  const digest=createHash('sha256').update(match[1],'utf8').digest('hex');
  const data=await store(match[2],digest,action,s,payload) as Body|null;
  if(!data||typeof data.status!=='string'||!Object.hasOwn(codes,data.status))return send(503,{status:'unavailable'});
  if(data.status!=='ready')return send(codes[data.status as keyof typeof codes],{status:data.status});
  if(action==='stop')return send(200,{status:'ready',sharingState:'stopped'});
  if(action==='ingest'&&typeof data.replayed==='boolean')return send(200,{status:'ready',replayed:data.replayed});
  if((action==='start'||action==='permit')&&iso(data.endsAt)&&iso(data.serverNow)&&Date.parse(data.endsAt)>Date.parse(data.serverNow))
   return send(200,{status:'ready',sharingState:'sharing',endsAt:data.endsAt,serverNow:data.serverNow});
  return send(503,{status:'unavailable'});
 }catch{return send(503,{status:'unavailable'});}
}
