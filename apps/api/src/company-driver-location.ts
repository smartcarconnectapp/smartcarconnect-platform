import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';

const fields=['vehicleId','periodId','scopeId'] as const;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const validId=(value:unknown):value is string=>typeof value==='string'&&uuid.test(value);
type Body=Record<string,unknown>;
type Selection=Record<(typeof fields)[number],string>;
export type CompanyDriverLocation=(subject:string,session:string,selection:Selection)=>Promise<unknown>;
type Query=(text:string,params:string[])=>Promise<{rows:Array<{result?:unknown}>}>;

export function createCompanyDriverLocation(query:Query):CompanyDriverLocation {
 return async(subject,session,s)=>(await query(
   'SELECT scc.b09_company_driver_location_for_vehicle($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result',
   [subject,session,s.vehicleId,s.periodId,s.scopeId]
 )).rows[0]?.result;
}

export async function handleCompanyDriverLocation(req:IncomingMessage,res:ServerResponse,identity:Pick<Identity,'verify'>|undefined,store:CompanyDriverLocation|undefined,readBody:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/vehicles/company-driver-location/status';
 if(req.url?.split('?')[0]!==path)return false;
 const send=(code:number,payload:Body)=>{res.writeHead(code,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(payload));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try {
  const who=await identity?.verify(req.headers.authorization);
  if(!who||who.kind==='unavailable')return send(503,{status:'unavailable'});
  if(who.kind!=='verified'||!validId(who.subject)||!validId(who.sessionId))return send(401,{status:'denied'});
  const body=await readBody(req);
  if(!body||Object.keys(body).length!==fields.length||!fields.every(k=>Object.hasOwn(body,k)&&validId(body[k])))return send(400,{status:'invalid'});
  const result=await store(who.subject,who.sessionId,body as Selection) as Body|null;
  if(result?.status==='denied')return send(403,{status:'denied'});
  if(result?.status!=='ready'||result.view!=='driver'||(result.sharingState!=='sharing'&&result.sharingState!=='stopped'))return send(503,{status:'unavailable'});
  return send(200,{status:'ready',view:'driver',sharingState:result.sharingState});
 }catch{return send(503,{status:'unavailable'});}
}
