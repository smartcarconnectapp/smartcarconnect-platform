import test from 'node:test';
import assert from 'node:assert/strict';
import {createDriverInvitationLinks,validDriverInvitationLink} from '../dist/b09-personal-drive.js';
const id='11111111-1111-1111-1111-111111111111';
test('link request and approval have distinct inputs, never a client-supplied invitee or GPS flag',()=>{
 assert.equal(validDriverInvitationLink('link-request',{action:'link-request',token:id}),true);
 assert.equal(validDriverInvitationLink('link-request',{action:'link-request',token:id,inviteeId:id}),false);
 assert.equal(validDriverInvitationLink('link-approve',{action:'link-approve',vehicleId:id,periodId:id,requestId:id}),true);
 assert.equal(validDriverInvitationLink('link-approve',{action:'link-approve',vehicleId:id,periodId:id,requestId:id,gps:true}),false);
 assert.equal(validDriverInvitationLink('link-create',{action:'link-create',vehicleId:id,periodId:id,days:365}),false);
 assert.equal(validDriverInvitationLink('link-create',{action:'link-create',vehicleId:id,periodId:id,days:7}),true);
 assert.equal(validDriverInvitationLink('link-create',{action:'link-create',vehicleId:id,periodId:id,days:null}),true);
 assert.equal(validDriverInvitationLink('link-create',{action:'link-create',vehicleId:id,periodId:id,days:0}),false);
});
test('production rollout is off by default and scope mode is assigned server-side',async()=>{
 let args;const q=async(sql,a)=>{assert.match(sql,/scc\.driver_invitation_link_action/);args=a;return {rows:[{result:{status:'ready'}}]};};
 assert.equal(createDriverInvitationLinks(undefined,q),undefined);
 assert.equal(createDriverInvitationLinks('true',q),undefined);
 await createDriverInvitationLinks('pilot',q)(id,id,'link-create',{days:1,pilot:false});
 assert.equal(args[2],'create'); assert.equal(args[8],true);
 await createDriverInvitationLinks('all',q)(id,id,'link-list',{});
 assert.equal(args[8],false);
});
