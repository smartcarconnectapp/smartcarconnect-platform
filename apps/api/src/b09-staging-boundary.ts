import {Pool} from 'pg';
import {createClosedGpsDurableDeviceStore} from './b09-durable-device.js';
const AUTH='https://mnoevtwjngysachswivj.supabase.co';
const POOL='aws-1-ap-southeast-1.pooler.supabase.com';
export function assertStagingDatabaseUrl(value:string,role:'scc_app_login'|'scc_b09_staging_device'){
 const u=new URL(value);
 if(!['postgres:','postgresql:'].includes(u.protocol)||u.hostname!==POOL||u.port!=='5432'||u.pathname!=='/postgres'||
    decodeURIComponent(u.username)!==role+'.mnoevtwjngysachswivj'||!u.password||u.search||u.hash)throw new Error('Invalid B09 Staging database boundary');
}
export function createStagingDurablePool(env:NodeJS.ProcessEnv){
 if(env.SCC_ENV!=='b09-staging'||env.SCC_AUTH_URL!==AUTH||env.SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED!=='true'||
    env.SCC_B01_ANDROID_ENABLED==='true'||env.SCC_B09_OWNER_TRIAL_ENABLED==='true'||env.SCC_B09_ACCOUNT_ENROLL_ENABLED==='true')return;
 const url=env.SCC_STAGE_DURABLE_DATABASE_URL;
 if(!url||!env.DATABASE_CA_PEM)throw new Error('Staging durable role not configured');
 assertStagingDatabaseUrl(url,'scc_b09_staging_device');
 const pool=new Pool({connectionString:url,ssl:{ca:env.DATABASE_CA_PEM,rejectUnauthorized:true},max:2,
  connectionTimeoutMillis:4000,idleTimeoutMillis:10000,query_timeout:5000,statement_timeout:5000});
 pool.on('error',()=>console.error('Idle Staging device connection failed'));
 return {store:createClosedGpsDurableDeviceStore(env,(sql,bind)=>pool.query(sql,bind)),close:()=>pool.end()};
}
