import test from 'node:test';
import assert from 'node:assert/strict';
import {homeShareRequestLink,personalPhoneLink} from '../src/personal-phone-link.ts';
import {checkSmartCarAndroidApp} from '../src/android-install-detection.ts';

const id='00000000-0000-4000-a000-000000000001';
test('home link contains only the opaque request ID, no scope or credential',()=>{
 assert.equal(homeShareRequestLink(id),'https://smartcarconnect.vercel.app/gps/phone.html#home='+id);
 assert.equal(personalPhoneLink({kind:'PERSONAL',vehicleId:id,periodId:id,scopeId:id},'start')?.includes('#home='),false);
});
test('refuses malformed, suffixed and encoded IDs',()=>{
 for(const bad of [id+'\n',id+'&action=start',id+'%0a','',null])assert.equal(homeShareRequestLink(bad),null);
});
test('recognizes only the matching APK',async()=>{
 const app={platform:'play', id:'app.smartcarconnect.releasebridge',version:'13'};
 assert.deepEqual(await checkSmartCarAndroidApp({getInstalledRelatedApps:async()=>[app]}),{status:'installed',app:{version:'13'}});
});
test('an empty result is missing only on a verified association',async()=>{
 const agent={getInstalledRelatedApps:async()=>[]};
 assert.deepEqual(await checkSmartCarAndroidApp(agent),{status:'unknown'});
 assert.deepEqual(await checkSmartCarAndroidApp(agent,true),{status:'missing'});
});
test('unsupported, timed out, rejected and malformed checks remain unknown',async()=>{
 for(const agent of [{},{getInstalledRelatedApps:()=>new Promise(()=>{})},{getInstalledRelatedApps:async()=>{throw Error('unavailable')}},{getInstalledRelatedApps:async()=>null}]){
  assert.deepEqual(await checkSmartCarAndroidApp(agent,true,10),{status:'unknown'});
 }
});
