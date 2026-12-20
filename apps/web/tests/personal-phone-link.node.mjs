import test from 'node:test';
import assert from 'node:assert/strict';
import {personalPhoneLink} from '../src/personal-phone-link.ts';
const scope={kind:'PERSONAL',vehicleId:'00000000-0000-4000-8000-000000000001',periodId:'00000000-0000-4000-8000-000000000002',scopeId:'00000000-0000-4000-8000-000000000003'};
test('exact first-party URL and scope only',()=>{
 const url=new URL(personalPhoneLink({...scope,credential:'forbidden'}));
 assert.equal(url.origin,'https://smartcarconnect.vercel.app');
 assert.equal(url.pathname,'/gps/phone.html');
 assert.equal(url.search,'');
 assert.deepEqual([...new URLSearchParams(url.hash.slice(1)).keys()],['vehicleId','periodId','scopeId']);
 assert.equal(personalPhoneLink({...scope,kind:'COMPANY'}),null);
 assert.equal(personalPhoneLink({...scope,scopeId:scope.scopeId+'&token=x'}),null);
});

test('only explicit start or stop intent is added to the canonical fragment',()=>{
 for(const action of ['start','stop']){
   const url=new URL(personalPhoneLink(scope,action));
   assert.equal(url.origin,'https://smartcarconnect.vercel.app');
   assert.equal(url.pathname,'/gps/phone.html');
   assert.equal(url.search,'');
   assert.equal(new URLSearchParams(url.hash.slice(1)).get('action'),action);
 }
 assert.equal(personalPhoneLink(scope,'toggle'),null);
 assert.equal(personalPhoneLink({...scope,kind:'COMPANY'},'start'),null);
});
