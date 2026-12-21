import test from 'node:test';
import assert from 'node:assert/strict';
import {personalPhoneLink,companyDriverPhoneLink,personalGuestPhoneLink,personalRouteWatchStartLink} from '../src/personal-phone-link.ts';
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

test('company Android link is exact, typed and free of assignment or account data',()=>{
 const v='00000000-0000-4000-8000-000000000011',p='00000000-0000-4000-8000-000000000012',s='00000000-0000-4000-8000-000000000013';
 const scope={kind:'COMPANY',vehicleId:v,periodId:p,scopeId:s};
 assert.equal(companyDriverPhoneLink(scope,'start'),'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+v+'&periodId='+p+'&scopeId='+s+'&kind=COMPANY&action=start');
 assert.equal(companyDriverPhoneLink({...scope,kind:'PERSONAL'},'stop'),null);
 assert.equal(companyDriverPhoneLink({...scope,scopeId:'other'},'stop'),null);
 assert.equal(companyDriverPhoneLink(scope,'setup'),null);
});

test('guest phone URL contains only the vehicle, period and accepted invitation, not the recipient',()=>{
 const v='00000000-0000-4000-8000-000000000011',p='00000000-0000-4000-8000-000000000012',i='00000000-0000-4000-8000-000000000013';
 assert.equal(personalGuestPhoneLink({vehicleId:v,periodId:p,scopeId:i},'start'),'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+v+'&periodId='+p+'&scopeId='+i+'&kind=PERSONAL_GUEST&action=start');
 assert.equal(personalGuestPhoneLink({vehicleId:v,periodId:p,scopeId:'invalid'},'stop'),null);
 assert.equal(personalGuestPhoneLink({vehicleId:v,periodId:p,scopeId:i},'audience'),null);
});

test('only the current authenticated personal pilot card can request watch consent',()=>{
 const result={scope,mode:'routine',currentState:'not_sharing'};
 const eligible=personalRouteWatchStartLink(scope,result,true);
 assert.equal(new URLSearchParams(new URL(eligible).hash.slice(1)).get('watch'),'OWNER_WATCH_V1');
 for(const action of [undefined,'start','stop'])assert.ok(!personalPhoneLink(scope,action).includes('watch='));
 assert.ok(!companyDriverPhoneLink({...scope,kind:'COMPANY'},'start').includes('watch='));
 assert.ok(!personalGuestPhoneLink(scope,'start').includes('watch='));
 assert.equal(personalRouteWatchStartLink(scope,result,false),null);
 assert.equal(personalRouteWatchStartLink(scope,null,true),null);
 assert.equal(personalRouteWatchStartLink(scope,{...result,scope:{...scope,vehicleId:scope.periodId}},true),null);
 assert.equal(personalRouteWatchStartLink(scope,{...result,scope:{...scope,periodId:scope.vehicleId}},true),null);
 assert.equal(personalRouteWatchStartLink(scope,{...result,mode:'free'},true),null);
 assert.equal(personalRouteWatchStartLink(scope,{...result,currentState:'within'},true),null);
 assert.equal(personalRouteWatchStartLink({...scope,kind:'COMPANY'},{...result,scope:{...scope,kind:'COMPANY'}},true),null);
});
