import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,verify} from 'node:crypto';
import {createCommercePush,commercePushEndpoint} from '../dist/commerce-owner-push.js';
test('generic VAPID push only to allowlisted HTTPS endpoints, no payload or redirect',async()=>{
 const {privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
 const env={SCC_PA02_PUSH_ENABLED:'true',SCC_PA02_PUSH_PRIVATE_KEY:privateKey.export({format:'pem',type:'pkcs8'}),SCC_PA02_PUSH_SUBJECT:'mailto:test@example.invalid'};
 const endpoint='https://fcm.googleapis.com/fcm/send/fixture-token';let calls=0;
 const sender=createCommercePush(env,async(url,init)=>{
  calls++;assert.equal(url,endpoint);assert.equal(init.method,'POST');assert.equal(init.redirect,'error');assert.equal(init.body,undefined);
  const match=init.headers.Authorization.match(/^vapid t=([^,]+), k=(.+)$/);assert.ok(match);
  const [h,p,s]=match[1].split('.');assert.equal(JSON.parse(Buffer.from(p,'base64url')).aud,'https://fcm.googleapis.com');
  assert.equal(verify('sha256',Buffer.from(h+'.'+p),{key:publicKey,dsaEncoding:'ieee-p1363'},Buffer.from(s,'base64url')),true);
  return new Response(null,{status:201});
 });
 assert.ok(sender);assert.equal(sender.publicKey.length,87);assert.equal(await sender.send(endpoint),'accepted');
 for(const bad of ['http://fcm.googleapis.com/fcm/send/x','https://fcm.googleapis.com.evil.invalid/fcm/send/x','https://localhost/x','https://fcm.googleapis.com/fcm/send/../x','https://fcm.googleapis.com/fcm/send/x?a=b']){
  assert.equal(commercePushEndpoint(bad),null);assert.equal(await sender.send(bad),'rejected');
 }
 assert.equal(calls,1);assert.equal(createCommercePush({}),undefined);
 assert.equal(await createCommercePush(env,async()=>new Response(null,{status:410})).send(endpoint),'expired');
 assert.equal(await createCommercePush(env,async()=>new Response(null,{status:503})).send(endpoint),'retry');
});
