import type {ParkedSandbox} from './parked-sandbox.js';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import type {GpsLiveDemand} from './gps-live-demand.js';
type Body=Record<string,unknown>;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const stamp=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
const ranged=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=min&&x<=max;
const record=(x:unknown):Body|null=>x&&typeof x==='object'&&!Array.isArray(x)?x as Body:null;
type VehicleScope={vehicleId:string;periodId:string;scopeId:string};
export type OwnerVehicleLocation= (subject:string,session:string,scope:VehicleScope)=>Promise<unknown>;
export function createOwnerVehicleLocationStore(query:(sql:string,args:unknown[])=>Promise<{rows:{result?:unknown}[]}>,personalGps=false,kind:'existing'|'company'|'personal-guest'|'guest-compatible'='existing'):OwnerVehicleLocation {
 return async (subject,session,s)=> (await query(kind==='guest-compatible'?'SELECT scc.b09_owner_location_guest_compatible($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result':kind==='personal-guest'?'SELECT scc.b09_personal_owner_guest_location($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result':kind==='company'?'SELECT scc.b09_company_owner_location($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result':personalGps?'SELECT scc.b09_owner_location_with_personal($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result':'SELECT scc.b02_owner_vehicle_location($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result',
   [subject,session,s.vehicleId,s.periodId,s.scopeId])).rows[0]?.result;
}
const fields=['vehicleId','periodId','scopeId'] as const;
function safeResult(data:unknown,input:VehicleScope,reporterExpected=false) {
 const p=record(data),s=record(p?.scope);
 if(p?.status==='denied')return {status:'denied'} as const;
 if(p?.status!=='ready'||p.view!=='owner'||!s||!(s.kind==='PERSONAL'||s.kind==='COMPANY')||
   fields.some(k=>s[k]!==input[k]))return {status:'unavailable'} as const;
 const scope={kind:s.kind,...input};
 if(p.sharingState==='stopped'||p.sharingState==='not_started'||p.sharingState==='unknown')
   return {status:'ready',view:'owner',scope,sharingState:p.sharingState,latest:null} as const;
 if(reporterExpected&&p.reporterRole!=='owner'&&p.reporterRole!=='guest')return {status:'unavailable'} as const;
 if(p.sharingState!=='sharing'||!stamp(p.startedAt)||!stamp(p.endsAt)||Date.parse(p.endsAt)<=Date.parse(p.startedAt))return {status:'unavailable'} as const;
 // The query selects only the qualified owner-visible scope; field selection below is explicit.

 const q=record(p.latest);
 if(p.latest!==null&&(!q||!stamp(q.occurredAt)||!stamp(q.receivedAt)||!ranged(q.latitude,-90,90)
   ||!ranged(q.longitude,-180,180)||!ranged(q.accuracyMeters,0,10000)))return {status:'unavailable'} as const;
 return {status:'ready',view:'owner',scope,sharingState:'sharing',startedAt:p.startedAt,endsAt:p.endsAt,
   ...(reporterExpected&&(p.reporterRole==='owner'||p.reporterRole==='guest')?{reporterRole:p.reporterRole}:{}),latest:q?{occurredAt:q.occurredAt,receivedAt:q.receivedAt,latitude:q.latitude,longitude:q.longitude,accuracyMeters:q.accuracyMeters}:null} as const;
}
export async function handleOwnerVehicleLocation(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 store:OwnerVehicleLocation|undefined,readBody:(req:IncomingMessage)=>Promise<Body|null>,kind:'existing'|'company'|'personal-guest'='existing',liveDemand?:GpsLiveDemand,parking?:ParkedSandbox,contact?:import('./contact33.js').Contact33) {
 const path=kind==='personal-guest'?'/api/vehicles/personal-owner-guest-location':kind==='company'?'/api/vehicles/company-owner-location':'/api/vehicles/owner-location';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try {
   const a=await identity?.verify(req.headers.authorization);
   if(!a||a.kind==='unavailable')return send(503,{status:'unavailable'});
   if(a.kind!=='verified')return send(401,{status:'denied'});
   const p=await readBody(req);
   if(!p||Object.keys(p).length!==fields.length||fields.some(k=>typeof p[k]!=='string'||!uuid.test(p[k] as string)))return send(400,{status:'invalid'});
   const scope={vehicleId:p.vehicleId as string,periodId:p.periodId as string,scopeId:p.scopeId as string};
   const r=safeResult(await store(a.subject,a.sessionId,scope),scope,kind==='personal-guest');
   if(r.status==='ready'&&((kind==='company'&&r.scope.kind!=='COMPANY')||(kind==='personal-guest'&&r.scope.kind!=='PERSONAL')))return send(503,{status:'unavailable'});
   const visible=contact&&r.status==='ready'&&r.sharingState==='sharing'&&r.scope.kind==='PERSONAL'?
    {...r,...await contact.owner(a.subject,a.sessionId,scope,r.startedAt,r.endsAt,r.latest&&stamp(r.latest.occurredAt)?r.latest.occurredAt:undefined)}:
    parking&&r.status==='ready'&&r.sharingState==='sharing'?
    {...r,...(r.latest&&stamp(r.latest.occurredAt)?parking.owner(scope,r.startedAt,r.endsAt,r.latest.occurredAt):{}),
      ...parking.signal?.owner(scope,r.startedAt,r.endsAt,r.latest&&stamp(r.latest.occurredAt)?r.latest.occurredAt:undefined)}:r;
   // Never accept a viewer lease from an unauthorized, inactive or malformed snapshot.
   // Old clients omit the optional header and keep the existing read-only contract.
   if(liveDemand&&req.headers['x-scc-live-view']==='1'&&r.status==='ready'&&r.sharingState==='sharing'&&
      (r.scope.kind==='PERSONAL'||r.scope.kind==='COMPANY')&&liveDemand.request(r.scope.kind,scope,r.endsAt))
     return send(200,{...visible,liveViewRequested:true});
   return send(r.status==='ready'?200:r.status==='denied'?403:503,visible);
 }catch{return send(503,{status:'unavailable'});}
}
