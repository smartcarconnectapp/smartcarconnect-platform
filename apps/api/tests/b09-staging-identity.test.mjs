import test from 'node:test';
import assert from 'node:assert/strict';
import {createIdentity} from '../dist/identity.js';
import {createDatabase} from '../dist/database.js';
const stage='https://mnoevtwjngysachswivj.supabase.co';
const dev='https://dlgqnjsyseshrsetdvte.supabase.co';
const actor='d1e7ab92-3aa8-47ed-8cb6-ad91391300c2';
const sess='bae801ca-5d51-4d6b-82b4-96531ed3cf37';
const key='sb_publishable_synthetic_only';
const conf={SCC_ENV:'staging',SCC_B09_ISOLATED_AUTH:'true',SCC_AUTH_URL:stage,SCC_AUTH_PUBLISHABLE_KEY:key,SCC_AUTH_PROVIDERS:'email'};
const fake=(issuer)=>'x.'+Buffer.from(JSON.stringify({sub:actor,session_id:sess,iss:issuer+'/auth/v1',role:'authenticated',exp:Math.floor(Date.now()/1000)+900})).toString('base64url')+'.x';
test('B09 staging only trusts the isolated identity issuer for the email test provider',async()=>{
 let count=0;
 const identity=createIdentity({...conf,SCC_AUTH_MANUAL_LINKING:'true'},async (uri)=>{
  assert.equal(uri,stage+'/auth/v1/user');++count;
  return Response.json({id:actor,role:'authenticated',is_anonymous:false,identities:[{provider:'email'}]});
 });
 assert.deepEqual(identity.config(),{url:stage,publishableKey:key,providers:['email'],manualLinking:false});
 assert.deepEqual(await identity.verify('Bearer '+fake(dev)),{kind:'unauthorized'});
 assert.deepEqual(await identity.verify('Bearer '+fake(stage)),{kind:'verified',subject:actor,sessionId:sess,providers:['email']});
 assert.equal(count,1);
 assert.throws(()=>createIdentity({...conf,SCC_AUTH_URL:dev}));
 assert.throws(()=>createIdentity({...conf,SCC_ENV:'dev'}));
 assert.throws(()=>createIdentity({...conf,SCC_ENV:'dev',SCC_AUTH_URL:dev}));
 assert.throws(()=>createIdentity({...conf,SCC_AUTH_PROVIDERS:'google'}));
});
test('B09 staging database may not point to DEV, wrong role, or disable certificate validation',()=>{
 const e={SCC_ENV:'staging',SCC_B09_ISOLATED_AUTH:'true',DATABASE_CA_PEM:'synthetic-not-used'};
 for(const url of [
  'postgresql://scc_app_login.dlgqnjsyseshrsetdvte:fake@aws-0-ap-southeast-2.pooler.supabase.com:5432/postgres',
  'postgresql://postgres.mnoevtwjngysachswivj:fake@aws-0-ap-southeast-1.pooler.supabase.com:5432/postgres',
  'postgresql://scc_app_login.mnoevtwjngysachswivj:fake@aws-0-ap-southeast-1.pooler.supabase.com:5432/postgres?sslmode=disable'
 ])assert.throws(()=>createDatabase({...e,DATABASE_URL:url}),/B09 isolated staging database boundary/);
});
