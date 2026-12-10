import pg from 'pg';
const { Pool } = pg;
export type DatabaseHealth = {status:'ready'|'unavailable'|'unconfigured'};
export function createDatabase(env: NodeJS.ProcessEnv) {
  const url=env.DATABASE_URL;
  if (!url) return {health:async():Promise<DatabaseHealth>=>({status:'unconfigured'}),close:async()=>{}};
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
  },close:async()=>{await pool.end();}};
}
