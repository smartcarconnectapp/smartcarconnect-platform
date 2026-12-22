import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import {nativeEnrollmentIntentLink,nativeEnrollmentLink} from '../src/device-enrollment-link.ts';
import {nativeHomeShareIntentLink,homeShareRequestLink} from '../src/personal-phone-link.ts';
const id='00000000-0000-4000-a000-000000000001';
const origin='https://smartcarconnect.vercel.app';
const path='/gps/phone.html';
const ua='Mozilla/5.0 (Linux; Android 13) Chrome/132.0 Mobile Safari/537.36';
const html=readFileSync(new URL('../public/gps/phone.html',import.meta.url),'utf8');
const script=html.match(/<script>([\s\S]+)<\/script>/)[1];
function simulate(hash, patch={}, agent=ua){
 const events={},buttonEvents={},navigations=[];
 const button={hidden:true,addEventListener:(name,callback)=>buttonEvents[name]=callback};
 const message={};
 const document={visibilityState:'visible',getElementById:id=>id==='open-app'?button:message,addEventListener:(name,callback)=>events[name]=callback};
 runInNewContext(script,{location:{origin,pathname:path,search:'',hash,replace:target=>navigations.push(target),...patch},navigator:{userAgent:agent},
   document,window:{addEventListener:(name,callback)=>events[name]=callback}});
 return Object.assign(button,{events,buttonEvents,navigations,document});
}
test('gesture uses the exact Android package and derives the safe first party fallback',()=>{
 const https=nativeEnrollmentLink(id);
 assert.equal(nativeEnrollmentIntentLink(id,ua),'intent://smartcarconnect.vercel.app/gps/phone.html#connect='+id+'#Intent;scheme=https;package=app.smartcarconnect.releasebridge;S.browser_fallback_url='+encodeURIComponent(https)+';end');
 assert.equal(nativeEnrollmentIntentLink(id,'Android Firefox'),https);
 assert.equal(nativeEnrollmentIntentLink(id+';end',ua),null);
});
test('fallback opens only the exact opaque enrollment or authenticated home request after a human tap',()=>{
 for(const key of ['connect','home']){
  const hash='#'+key+'='+id;
  const button=simulate(hash);
  assert.equal(button.hidden,false);
  assert.equal(button.href,'intent://smartcarconnect.vercel.app/gps/phone.html'+hash+'#Intent;scheme=https;package=app.smartcarconnect.releasebridge;S.browser_fallback_url='+encodeURIComponent(origin+path+hash)+';end');
 }
 assert.ok(!script.includes('location.assign'));
 assert.ok(!script.includes('.click('));
});
test('card launches the exact native package from Chrome with a first-party fallback',()=>{
 const https=homeShareRequestLink(id);
 assert.equal(nativeHomeShareIntentLink(id,ua),'intent://smartcarconnect.vercel.app/gps/phone.html#home='+id+'#Intent;scheme=https;package=app.smartcarconnect.releasebridge;S.browser_fallback_url='+encodeURIComponent(https)+';end');
 assert.equal(nativeHomeShareIntentLink(id,'Android Firefox'),https);
 assert.equal(nativeHomeShareIntentLink(id+';end',ua),null);
});
test('after a tapped home fallback actually leaves and returns, restore the vehicle card',()=>{
 const b=simulate('#home='+id);
 b.document.visibilityState='hidden';b.events.visibilitychange();
 b.document.visibilityState='visible';b.events.visibilitychange();
 assert.deepEqual(b.navigations,[]);
 b.buttonEvents.click();b.events.pageshow();assert.deepEqual(b.navigations,[]);
 b.document.visibilityState='hidden';b.events.visibilitychange();
 b.document.visibilityState='visible';b.events.visibilitychange();b.events.pageshow();
 assert.deepEqual(b.navigations,['/']);
 const enrollment=simulate('#connect='+id);
 assert.equal(enrollment.buttonEvents.click,undefined);
});
test('wrong host, path, device, malformed, extra, or injected fragment do not offer launch',()=>{
 for(const hash of ['', '#home='+id+'&token=x','#home='+id+'#Intent;package=other;end','#connect='+id.toUpperCase(),'#unknown='+id,'#connect='+id+'%0a'])assert.equal(simulate(hash).hidden,true);
 assert.equal(simulate('#home='+id,{origin:'https://other.example'}).hidden,true);
 assert.equal(simulate('#home='+id,{search:'?token=x'}).hidden,true);
 assert.equal(simulate('#home='+id,{pathname:'/other'}).hidden,true);
 assert.equal(simulate('#home='+id,{},'Desktop Chrome').hidden,true);
});
test('fallback document is not cacheable and reveals no referrer',()=>{
 const config=JSON.parse(readFileSync(new URL('../vercel.json',import.meta.url),'utf8'));
 const headers=config.headers.find(r=>r.source===path).headers;
 assert.equal(headers.find(h=>h.key==='Cache-Control').value,'no-store');
 assert.equal(headers.find(h=>h.key==='Referrer-Policy').value,'no-referrer');
});