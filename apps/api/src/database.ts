import pg from 'pg';
const { Pool } = pg;
export type DatabaseHealth = {status:'ready'|'unavailable'|'unconfigured'};
export type AccountIdentity={status:'active';accountId:string;locale:string;timezone:string}|{status:'denied'|'unavailable'};
export type AccountRequest={status:'queued';requestId:string}|{status:'denied'|'unavailable'};
export type GarageAction='list'|'create'|'edit'|'select'|'archive'|'restore';
export type GarageResult={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:unknown[]}|{status:'invalid'|'denied'|'unavailable'};
export function createDatabase(env: NodeJS.ProcessEnv) {
  const url=env.DATABASE_URL;
  if (!url) return {health:async():Promise<DatabaseHealth>=>({status:'unconfigured'}),establishIdentity:async():Promise<AccountIdentity>=>({status:'unavailable'}),requestAccountControl:async():Promise<AccountRequest>=>({status:'unavailable'}),personalGarage:async():Promise<GarageResult>=>({status:'unavailable'}),close:async()=>{}};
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
    if(r?.status==='ready'&&Array.isArray(r.vehicles))return {status:'ready',garageId:r.garageId??null,selectedVehicleId:r.selectedVehicleId??null,vehicles:r.vehicles};
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },close:async()=>{await pool.end();}};
}
