import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
const src=await readFile(new URL('../src/b09-personal-drive.ts',import.meta.url),'utf8');
const {createDriverInvitationLinks}=await import('data:text/javascript;base64,'+Buffer.from(stripTypeScriptTypes(src)).toString('base64'));
test('company link SQL is selected only with all-mode plus company gate',async()=>{
 const calls=[];const q=async (sql,args)=>{calls.push({sql,args});return {rows:[{result:{status:'ready'}}]};};
 const input={vehicleId:'v',periodId:'p',requestId:'r'};
 for(const [mode,enabled,sqlName,pilot] of [['all',true,'vehicle_driver_invitation_link_action',false],['all',false,'driver_invitation_link_action',false],['pilot',true,'driver_invitation_link_action',true]]){
  await createDriverInvitationLinks(mode,q,enabled)('u','s','link-approve',input);
  const call=calls.pop();assert.ok(call.sql.startsWith('SELECT scc.'+sqlName+'('));
  assert.deepEqual(call.args,['u','s','approve','v','p',null,'r',null,pilot]);
 }
 assert.equal(createDriverInvitationLinks('off',q,true),undefined);
 for(const [mode,enabled,expected] of [['all',true,'vehicle_driver_invitation_link_direct_action'],['all',false,'driver_invitation_link_action'],['pilot',true,'driver_invitation_link_action']]){
  await createDriverInvitationLinks(mode,q,enabled,true)('u','s','link-request',{token:'t'});
  assert.ok(calls.pop().sql.startsWith('SELECT scc.'+expected+'('));
 }
});