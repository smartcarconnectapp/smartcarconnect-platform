import pg from 'pg';
import {createVehicleIdentifierCodec,parseIdentifierPayload} from './vehicle-identifiers.js';
const { Pool } = pg;
export type DatabaseHealth = {status:'ready'|'unavailable'|'unconfigured'};
export type AccountIdentity={status:'active';accountId:string;locale:string;timezone:string}|{status:'denied'|'unavailable'};
export type AccountRequest={status:'queued';requestId:string}|{status:'denied'|'unavailable'};
export type GarageAction='list'|'create'|'edit'|'select'|'archive'|'restore';
export type GarageResult={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:unknown[];catalog?:unknown;privateAvailable?:boolean}|{status:'invalid'|'denied'|'unavailable'};
export type UsageResult={status:'ready';vehicleId:string;periodId:string;odometer:unknown[];estimates:unknown[];energy:unknown[];latestActual:unknown;latestEstimate:unknown;metrics:unknown;replayed:boolean;historyLimit:number}|{status:'invalid'|'denied'|'unavailable'};
export type ExpenseResult={status:'ready';vehicleId:string;periodId:string;period:string;scope:string;entries:unknown[];totals:unknown[];byCategory:unknown[];byVehicle:unknown[];categories:unknown[];count:number;truncated:boolean;replayed:boolean;cashPerKm:unknown;economicTco:null}|{status:'invalid'|'denied'|'unavailable'};
export type CatalogAdminResult={status:'ready';parts:unknown[];categories:unknown[];variants:unknown[];replayed?:boolean}|{status:'invalid'|'denied'|'unavailable'};
export type PartsResult={status:'ready';vehicleId:string;periodId:string;variantKnown:boolean;categories:unknown[];parts:unknown[];requirements:unknown[]}|{status:'invalid'|'denied'|'unavailable'};
export type MaintenanceResult={status:'ready';vehicleId:string;periodId:string;items:unknown[];documents:unknown[];warranties:unknown[];eligible:unknown[];asOf:string;variantKnown:boolean}|{status:'invalid'|'denied'|'unavailable'};
export type ServiceResult={status:'ready';vehicleId:string;periodId:string;entries:unknown[];eligible:unknown[];tasks:unknown[];replayed:boolean;historyLimit:number}|{status:'invalid'|'denied'|'unavailable'};
export type IdentifierResult={status:'ready';registration:string|null;vin:string|null}|{status:'invalid'|'denied'|'unavailable'};
export function createDatabase(env: NodeJS.ProcessEnv) {
  const codec=createVehicleIdentifierCodec(env.SCC_VEHICLE_IDENTIFIER_KEY_V1);
  const url=env.DATABASE_URL;
  if (!url) return {health:async():Promise<DatabaseHealth>=>({status:'unconfigured'}),establishIdentity:async():Promise<AccountIdentity>=>({status:'unavailable'}),requestAccountControl:async():Promise<AccountRequest>=>({status:'unavailable'}),personalGarage:async():Promise<GarageResult>=>({status:'unavailable'}),vehicleIdentifiers:async():Promise<IdentifierResult>=>({status:'unavailable'}),personalUsage:async():Promise<UsageResult>=>({status:'unavailable'}),personalExpenses:async():Promise<ExpenseResult>=>({status:'unavailable'}),personalServices:async():Promise<ServiceResult>=>({status:'unavailable'}),personalMaintenance:async():Promise<MaintenanceResult>=>({status:'unavailable'}),personalParts:async():Promise<PartsResult>=>({status:'unavailable'}),catalogAdmin:async():Promise<CatalogAdminResult>=>({status:'unavailable'}),close:async()=>{}};
  const parsed=new URL(url);
  if (!['postgres:','postgresql:'].includes(parsed.protocol)) throw new Error('Invalid database protocol');
  if (env.SCC_ENV==='dev') {
    if (!/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(parsed.hostname)||parsed.port!=='5432'||parsed.pathname!=='/postgres'||decodeURIComponent(parsed.username)!=='scc_app_login.dlgqnjsyseshrsetdvte'||!env.DATABASE_CA_PEM) throw new Error('Invalid DEV database boundary');
    if (parsed.search||parsed.hash) throw new Error('Database URL must not override TLS settings');
  }
  const pool=new Pool({connectionString:url,max:2,connectionTimeoutMillis:5000,idleTimeoutMillis:10000,query_timeout:5000,statement_timeout:5000,ssl:env.SCC_ENV==='dev'?{ca:env.DATABASE_CA_PEM,rejectUnauthorized:true}:undefined});
  pool.on('error',()=>console.error('Idle database connection failed'));
  return {health:async():Promise<DatabaseHealth>=>{
    try {const r=await pool.query('SELECT 1 AS ok');return {status:r.rows[0]?.ok===1?'ready':'unavailable'};}
    catch {return {status:'unavailable'};}
  },
  establishIdentity:async(subject:string,session:string):Promise<AccountIdentity>=>{
   try{const {rows}=await pool.query('SELECT scc.identity_admit($1::uuid,$2::uuid) AS result',[subject,session]);const r=rows[0]?.result;
    if(r?.status==='active'&&typeof r.accountId==='string'&&typeof r.locale==='string'&&typeof r.timezone==='string')return {status:'active',accountId:r.accountId,locale:r.locale,timezone:r.timezone};
    return {status:r?.status==='denied'?'denied':'unavailable'};
   }catch{return {status:'unavailable'};}
  },
  requestAccountControl:async(subject:string,session:string,kind:'export'|'delete'):Promise<AccountRequest>=>{
   try{const {rows}=await pool.query('SELECT scc.identity_account_request($1::uuid,$2::uuid,$3::text) AS result',[subject,session,kind]);const r=rows[0]?.result;
    if(r?.status==='queued'&&typeof r.requestId==='string')return {status:'queued',requestId:r.requestId};
    return {status:r?.status==='denied'?'denied':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalGarage:async(subject:string,session:string,action:GarageAction,vehicle:string|null,details:unknown):Promise<GarageResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_garage($1::uuid,$2::uuid,$3::text,$4::uuid,$5::jsonb) AS result',[subject,session,action,vehicle,details===null?null:JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&Array.isArray(r.vehicles))return {status:'ready',garageId:r.garageId??null,selectedVehicleId:r.selectedVehicleId??null,vehicles:r.vehicles,catalog:r.catalog,privateAvailable:!!codec};
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalUsage:async(subject:string,session:string,vehicle:string,details:unknown):Promise<UsageResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_usage($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&typeof r.periodId==='string'&&Array.isArray(r.odometer)&&Array.isArray(r.estimates)&&Array.isArray(r.energy))return r as UsageResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalExpenses:async(subject:string,session:string,vehicle:string,details:unknown):Promise<ExpenseResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_expenses($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&Array.isArray(r.entries)&&Array.isArray(r.totals)&&Array.isArray(r.categories)&&Array.isArray(r.byCategory)&&Array.isArray(r.byVehicle))return r as ExpenseResult;
    if(r?.status!=='denied'&&r?.status!=='invalid')console.warn('A04 expense database result unavailable',{stage:'result_shape'});
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&(/^[A-Z0-9]{5}$/.test(e.code)||['ECONNRESET','ECONNREFUSED','ETIMEDOUT','EPIPE','ENOTFOUND'].includes(e.code))?e.code:'unknown';console.warn('A04 expense database unavailable',{stage:'query',code});return {status:'unavailable'};}
  },personalServices:async(subject:string,session:string,vehicle:string,details:unknown):Promise<ServiceResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_services($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&Array.isArray(r.entries)&&Array.isArray(r.eligible)&&Array.isArray(r.tasks))return r as ServiceResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&/^[A-Z0-9]{5}$/.test(e.code)?e.code:'unknown';console.warn('A05 service database unavailable',{code});return {status:'unavailable'};}
  },personalMaintenance:async(subject:string,session:string,vehicle:string,details:unknown):Promise<MaintenanceResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_maintenance($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&Array.isArray(r.items)&&Array.isArray(r.documents)&&Array.isArray(r.warranties)&&Array.isArray(r.eligible))return r as MaintenanceResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&/^[A-Z0-9]{5}$/.test(e.code)?e.code:'unknown';console.warn('A06 maintenance unavailable',{code});return {status:'unavailable'};}
  },catalogAdmin:async(subject:string,session:string,details:unknown):Promise<CatalogAdminResult>=>{
   try{const {rows}=await pool.query('SELECT scc.catalog_parts_admin($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(details)]);const r=rows[0]?.result;
    if(r?.status==='ready'&&Array.isArray(r.parts)&&Array.isArray(r.categories)&&Array.isArray(r.variants))return r as CatalogAdminResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalParts:async(subject:string,session:string,vehicle:string,details:unknown):Promise<PartsResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_parts($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&typeof r.periodId==='string'&&typeof r.variantKnown==='boolean'&&Array.isArray(r.categories)&&Array.isArray(r.parts)&&Array.isArray(r.requirements))return r as PartsResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },vehicleIdentifiers:async(subject:string,session:string,vehicle:string,action:'read'|'write',details:unknown):Promise<IdentifierResult>=>{
   if(!codec)return {status:'unavailable'};
   const id=vehicle.toLowerCase();
   try{
    let payload:null|{registrationCiphertext:string|null;vinCiphertext:string|null;keyVersion:string}=null;
    if(action==='write'){
     const parsed=parseIdentifierPayload(details);if(!parsed)return {status:'invalid'};
     payload={registrationCiphertext:codec.encrypt(id,'registration',parsed.registration),vinCiphertext:codec.encrypt(id,'vin',parsed.vin),keyVersion:'v1'};
    }
    const {rows}=await pool.query('SELECT scc.personal_vehicle_identifiers($1::uuid,$2::uuid,$3::uuid,$4::text,$5::jsonb) AS result',[subject,session,id,action,payload===null?null:JSON.stringify(payload)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'){
     if((r.registrationCiphertext!==null||r.vinCiphertext!==null)&&r.keyVersion!=='v1')return {status:'unavailable'};
     return {status:'ready',registration:codec.decrypt(id,'registration',r.registrationCiphertext),vin:codec.decrypt(id,'vin',r.vinCiphertext)};
    }
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },close:async()=>{await pool.end();}};
}
