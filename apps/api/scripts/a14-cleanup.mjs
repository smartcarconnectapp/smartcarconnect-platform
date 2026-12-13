// A14 private evidence cleanup. Source only: requires separately qualified DEV scheduler,
// dedicated NOINHERIT database login and a single admin-marked Supabase Auth technical principal.
// No service/secret key, no raw table or image access, no direct metadata deletion.
import {pathToFileURL} from 'node:url';
const project='dlgqnjsyseshrsetdvte',origin='https://'+project+'.supabase.co';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const keyPattern=/^a14\/[0-9a-f-]{36}\/[0-9a-f-]{36}\.jpg$/;
export async function cleanupOnce({db,signIn,remove}){
 const batch=await db.batch();
 if(!batch||!uuid.test(batch.subject)||!Array.isArray(batch.items)||batch.items.length>32||batch.items.some(i=>!i||!uuid.test(i.id)||!keyPattern.test(i.key)||!i.key.endsWith('/'+i.id+'.jpg')))throw Error('Invalid cleanup batch');
 if(!batch.items.length)return {attempted:0,cleared:0,pending:0};
 const auth=await signIn();
 if(!auth||auth.subject!==batch.subject||typeof auth.token!=='string'||!auth.token)throw Error('Cleanup identity mismatch');
 let cleared=0;
 for(const item of batch.items){
  try{if(await remove(item.key,auth.token)&&await db.complete(item.id,item.key)===true)cleared++;}
  catch{/* durable pending state remains for the next run */}
 }
 return {attempted:batch.items.length,cleared,pending:batch.items.length-cleared};
}
export function createTransport({publishableKey,email,password,transport=fetch}){
 if(!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey??'')||!email||!password)throw Error('Invalid cleanup credentials');
 const request=(url,options)=>transport(origin+url,{...options,cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
 return {
  signIn:async()=>{
   const r=await request('/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:publishableKey,'Content-Type':'application/json'},body:JSON.stringify({email,password})});
   if(!r.ok)throw Error('Cleanup sign-in failed');
   const a=await r.json();return {subject:a.user?.id,token:a.access_token};
  },
  remove:async(key,token)=>{
   if(!keyPattern.test(key)||typeof token!=='string'||!token)return false;
   const r=await request('/storage/v1/object/scc-temp-evidence',{method:'DELETE',headers:{apikey:publishableKey,Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({prefixes:[key]})});
   if(!r.ok)return false;
   const a=await r.json();
   return Array.isArray(a)&&a.every(v=>v&&typeof v==='object'&&v.name===key);
  }
 };
}
export async function runDev(env=process.env){
 if(env.SCC_ENV!=='dev'||env.SCC_A14_CLEANUP_ENABLED!=='true'||env.SCC_AUTH_URL!==origin)throw Error('Cleanup disabled or wrong environment');
 const url=new URL(env.SCC_A14_CLEANUP_DATABASE_URL??'');
 if(!['postgres:','postgresql:'].includes(url.protocol)||!/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(url.hostname)||url.port!=='5432'||url.pathname!=='/postgres'||decodeURIComponent(url.username)!=='scc_a14_cleanup_login.'+project||url.search||url.hash||!env.DATABASE_CA_PEM)throw Error('Invalid cleanup DB boundary');
 const {default:pg}=await import('pg');
 const pool=new pg.Pool({connectionString:url,max:1,connectionTimeoutMillis:5000,query_timeout:5000,statement_timeout:5000,ssl:{ca:env.DATABASE_CA_PEM,rejectUnauthorized:true}});
 try{
  const role=await pool.query('SELECT current_user AS role');
  if(role.rows[0]?.role!=='scc_a14_cleanup_login')throw Error('Wrong cleanup DB identity');
  const db={batch:async()=>(await pool.query('SELECT scc_evidence_access.cleanup_batch() AS result')).rows[0]?.result,complete:async(id,key)=>(await pool.query('SELECT scc_evidence_access.cleanup_complete($1::uuid,$2::text) AS result',[id,key])).rows[0]?.result};
  const result=await cleanupOnce({db,...createTransport({publishableKey:env.SCC_AUTH_PUBLISHABLE_KEY,email:env.SCC_A14_CLEANUP_EMAIL,password:env.SCC_A14_CLEANUP_PASSWORD})});
  return result;
 }finally{await pool.end();}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 try{const r=await runDev();console.log(JSON.stringify(r));if(r.pending)process.exitCode=1;}
 catch{console.error('A14 cleanup did not complete');process.exitCode=1;}
}
