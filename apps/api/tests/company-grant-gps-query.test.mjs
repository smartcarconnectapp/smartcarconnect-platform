import assert from 'node:assert/strict';
import test from 'node:test';
import {readFile} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
const source=await readFile(new URL('../src/company-grant-gps-query.ts',import.meta.url),'utf8');
const {companyGrantGpsQuery}=await import('data:text/javascript;base64,'+Buffer.from(stripTypeScriptTypes(source)).toString('base64'));
test('feature gate routes only exact intended routines; no fallback after any result',async()=>{
 const input=['subject','session','vehicle','period','scope','COMPANY'];let calls=0;
 const q=async(text,args)=>{calls++; assert.equal(args,input); return {text,status:'denied'};};
 for(const [from,to] of [
  ['b09_company_phone_location_for_vehicle','b09_company_phone_location_grant_compatible'],
  ['b09_company_driver_location_for_vehicle','b09_company_driver_status_grant_compatible'],
  ['b09_company_owner_location','b09_company_owner_location_grant_compatible'],
  ['owner_position_history','owner_position_history_grant_compatible'],
 ]){
  const raw='SELECT scc.'+from+'($1) AS result';
  assert.equal((await companyGrantGpsQuery(q,false)(raw,input)).text,raw);
  const out=await companyGrantGpsQuery(q,true)(raw,input);
  assert.equal(out.text,'SELECT scc.'+to+'($1) AS result'); assert.equal(out.status,'denied');
 }
 input[5]='PERSONAL';
 assert.equal((await companyGrantGpsQuery(q,true)('SELECT scc.owner_position_history($1) AS result',input)).text,'SELECT scc.owner_position_history($1) AS result');
 assert.equal((await companyGrantGpsQuery(q,true)('SELECT scc.b09_personal_phone_location($1) AS result',input)).text,'SELECT scc.b09_personal_phone_location($1) AS result');
 assert.equal(calls,10);
});