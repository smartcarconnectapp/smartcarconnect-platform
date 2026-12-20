import test from 'node:test';
import assert from 'node:assert/strict';
import {nativeEnrollmentLink,decodeEnrollmentCallback} from '../src/device-enrollment-link.ts';
const a=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const m={attempt:a(1),accountId:a(2),scope:a(3),vehicle:a(4),period:a(5),expires:110000};
const h='#phone-link?attempt='+m.attempt+'&challenge='+'a'.repeat(64);
test('enrollment app link only carries an opaque attempt',()=>{
 const u=new URL(nativeEnrollmentLink(a(1)));assert.equal(u.pathname,'/gps/phone.html');assert.equal(u.search,'');assert.equal(u.hash,'#connect='+a(1));
 assert.equal(nativeEnrollmentLink(a(1)+'&token=bad'),null);
});
test('callback is bound to original account, attempt, and expiry',()=>{
 assert.equal(decodeEnrollmentCallback(h,JSON.stringify(m),a(2),10000).m.vehicle,a(4));
 for(const args of [[h,JSON.stringify(m),a(9),10000],[h,JSON.stringify(m),a(2),110000],[h,JSON.stringify({...m,attempt:a(9)}),a(2),10000],[h+'&token=x',JSON.stringify(m),a(2),10000]])assert.equal(decodeEnrollmentCallback(...args),null);
});

test('same account phone callback carries only the typed company marker when selected locally',()=>{
 assert.equal(decodeEnrollmentCallback(h,JSON.stringify({...m,kind:'COMPANY'}),a(2),10000).m.kind,'COMPANY');
 assert.equal(decodeEnrollmentCallback(h,JSON.stringify({...m,kind:'PERSONAL_GUEST'}),a(2),10000).m.kind,'PERSONAL_GUEST');
 assert.equal(decodeEnrollmentCallback(h,JSON.stringify({...m,kind:'PERSONAL'}),a(2),10000),null);
 assert.equal(decodeEnrollmentCallback(h+'&kind=COMPANY',JSON.stringify(m),a(2),10000),null);
});
