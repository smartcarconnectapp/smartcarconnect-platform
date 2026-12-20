import assert from 'node:assert/strict';
import test from 'node:test';
import {createEmployeeInvitationTrial} from '../dist/b09-personal-drive.js';

test('production invitation route is independently gated and never falls back to broad actions',async()=>{
 let calls=0;const query=async(sql,args)=>{calls++;assert.match(sql,/scc\.android_employee_invitation_action/);assert.equal(args[2],'list');return {rows:[{result:{status:'ready',issuerScope:null,invitations:[]}}]};};
 assert.equal(createEmployeeInvitationTrial({SCC_ENV:'production'},query),undefined);
 assert.equal(createEmployeeInvitationTrial({SCC_ENV:'production',SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED:'true',SCC_B09_PERSONAL_DRIVE_ENABLED:'true'},query),undefined);
 assert.equal(createEmployeeInvitationTrial({SCC_ENV:'preview',SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED:'true'},query),undefined);
 const store=createEmployeeInvitationTrial({SCC_ENV:'production',SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED:'true'},query);
 assert.deepEqual(await store('subject','session','start',{}),{status:'denied'});
 assert.equal(calls,0);
 assert.deepEqual(await store('subject','session','list',{}),{status:'ready',issuerScope:null,invitations:[]});
 assert.equal(calls,1);
});
