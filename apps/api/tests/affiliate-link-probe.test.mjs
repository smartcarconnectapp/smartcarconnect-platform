import test from 'node:test';
import assert from 'node:assert/strict';
import {testShopeeAffiliateLink} from '../dist/affiliate-link-probe.js';

const short='https://th.shp.ee/fixture?fromSource=copy_link';
const product='https://shopee.co.th/product/12/34?utm_medium=affiliates&utm_source=an_123&uls_trackid=test_track_1';
function route(paths,calls=[]){
 return async (url,opts)=>{
  calls.push(String(url));
  assert.equal(opts.method,'HEAD');assert.equal(opts.redirect,'manual');assert.equal(opts.credentials,'omit');
  assert.ok(opts.signal);const step=paths.get(String(url));if(!step)throw Error('unexpected transport');
  if(step instanceof Error)throw step;
  return new Response(null,{status:step[0],headers:step[1]?{location:step[1]}:{}});
 };
}
test('test must follow a real allowed redirect to a successful product response',async()=>{
 const calls=[];
 assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,[302,product]],[product,[200]]]),calls)),true);
 assert.deepEqual(calls,[short,product]);
});
test('format, expired/unavailable link, generic login page, and network errors never pass',async()=>{
 for(const result of [[200],[404],[403],[503],new Error('timeout')]){
  assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,result]]))),false);
 }
 assert.equal(await testShopeeAffiliateLink('https://attacker.invalid/anything',route(new Map())),false);
 const ordinary='https://shopee.co.th/product/12/34';
 assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,[302,ordinary]],[ordinary,[200]]]))),false);
 assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,[302,'https://shopee.co.th/buyer/login']]]))),false);
});
test('redirect targets are allowlisted and relative redirect loops stop',async()=>{
 for(const dest of ['https://127.0.0.1/internal','https://shopee.co.th.evil.invalid/product/12/34','http://shopee.co.th/product/12/34',short]){
  const calls=[];
  assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,[302,dest]]]),calls)),false);
  assert.deepEqual(calls,[short]);
 }
});

test('official tracked opaanlp product landing passes but its non-affiliate equivalent cannot',async()=>{
 const bare='https://shopee.co.th/opaanlp/12/34';
 const tracked=bare+'?utm_medium=affiliates&utm_source=an_123&uls_trackid=provider_track';
 const malformed='https://shopee.co.th/opaanlp/12/not-an-id?utm_medium=affiliates&utm_source=an_123&uls_trackid=provider_track';
 for(const [url,expected] of [[tracked,true],[bare,false],[malformed,false]]){
  assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,[301,url]],[url,[200]]]))),expected);
 }
});

test('tracked compact product and matching saved vanity path pass without accepting unrelated landing pages',async()=>{
 const opts='?utm_medium=affiliates&utm_source=an_123&uls_trackid=verified_track';
 const compact='https://shopee.co.th/_lxVendor987/47867879706';
 const saved='https://shopee.co.th/vendor/25061127441';
 for(const [landing,source,expected] of [
  [compact,undefined,true],
  [saved,saved,true],
  [saved,'https://shopee.co.th/elsewhere/25061127441',false],
  ['https://shopee.co.th/buyer/25061127441','https://shopee.co.th/buyer/25061127441',false],
  ['https://shopee.co.th/_lxtest/not-a-product',undefined,false],
 ]){
  const final=landing+opts;
  assert.equal(await testShopeeAffiliateLink(short,route(new Map([[short,[301,final]],[final,[200]]])),source),expected);
 }
});
