import {test} from 'node:test';
import assert from 'node:assert/strict';
import {missingLinkQueue,resolveReorder} from '../dist/central-affiliate-contract.js';

const now=1000;
const identity={marketplace:'SHOPEE_TH',sellerId:'123',itemId:'456',variantId:'789'};
const proof={identity,verified:true,expiresAt:2000,policyVersion:'fixture-v1'};
const policy={providerAuthorized:true,privacyAuthorized:true,channelAuthorized:true,queueEnabled:true,affiliateEnabled:true,commercialHostingAuthorized:true,accountId:'fixture-account',channelId:'fixture-channel',version:'fixture-v1',expiresAt:2000};
const link={identity,accountId:policy.accountId,channelId:policy.channelId,url:'https://s.shopee.co.th/fixture_only',status:'ACTIVE',verified:true,expiresAt:2000,policyVersion:policy.version};
const a='https://s.shopee.co.th/private_fixture_a',b='https://s.shopee.co.th/private_fixture_b';
const original=(url=a)=>({originalUrl:url,effectiveUrl:url,source:'ORIGINAL',disclosure:null});
test('A11 central queue deduplicates exact product identity, never private fields',()=>{
 const q=missingLinkQueue([{...proof,userId:'fixture-user-1',originalUrl:a},{...proof,userId:'fixture-user-2',originalUrl:b}],[],policy,now);
 assert.deepEqual(q,[{identity,listingUrl:'https://shopee.co.th/product/123/456',status:'MISSING'}]);
 const separated=missingLinkQueue([proof,{...proof,identity:{...identity,sellerId:'124'}},{...proof,identity:{...identity,variantId:'790'}}],[],policy,now);
 assert.equal(separated.length,3);
 assert.equal(missingLinkQueue([proof],[link],policy,now)[0].status,'READY');
 assert.equal(missingLinkQueue([proof],[{...link,status:'DRAFT'}],policy,now)[0].status,'UNDER_REVIEW');
 assert.equal(missingLinkQueue([proof],[link,{...link,url:'https://s.shopee.co.th/fixture_conflict'}],policy,now)[0].status,'BLOCKED');
 assert.equal(missingLinkQueue([proof],[{...link,status:'RETIRED'}],policy,now)[0].status,'MISSING');
 assert.equal(missingLinkQueue([proof],[{...link,expiresAt:now}],policy,now)[0].status,'BLOCKED');
});
test('A11 private originals remain separate while one eligible link is resolved for both',()=>{
 for(const url of [a,b]){
  const r=resolveReorder(url,proof,[link],policy,now);
  assert.equal(r.originalUrl,url);assert.equal(r.effectiveUrl,link.url);assert.equal(r.source,'AFFILIATE');assert.ok(r.disclosure);
  assert.deepEqual(resolveReorder(url,proof,[link],policy,now,true),original(url));
 }
 const next={...link,url:'https://s.shopee.co.th/fixture_replacement'};
 assert.equal(resolveReorder(a,proof,[{...link,status:'RETIRED'},next],policy,now).effectiveUrl,next.url);
});
test('A11 unresolved, expired, ambiguous, unverified or mismatched inputs fail to original',()=>{
 for(const p of [null,{...proof,verified:false},{...proof,expiresAt:now},{...proof,policyVersion:'stale'},...['','UNKNOWN','789?user=secret'].map(variantId=>({...proof,identity:{...identity,variantId}})),{...proof,identity:{...identity,sellerId:'124'}},{...proof,identity:{...identity,itemId:'457'}},{...proof,identity:{...identity,variantId:'790'}}]){
  assert.deepEqual(resolveReorder(a,p,[link],policy,now),original());
 }
 for(const links of [[],[{...link,status:'DRAFT'}],[{...link,status:'RETIRED'}],[{...link,verified:false}],[{...link,expiresAt:now}],[{...link,policyVersion:'old'}],[{...link,accountId:'other'}],[{...link,channelId:'other'}],[{...link,url:'https://example.com/fixture'}],[link,{...link,status:'DRAFT'}]]){
  assert.deepEqual(resolveReorder(a,proof,links,policy,now),original());
 }
 assert.deepEqual(missingLinkQueue([{...proof,verified:false},{...proof,identity:{...identity,variantId:'UNKNOWN'}}],[],policy,now),[]);
});
test('A11 every authority boundary fails closed; no raw user URL enters queue',()=>{
 for(const k of ['providerAuthorized','privacyAuthorized','channelAuthorized']){
  const p={...policy,[k]:false};
  assert.deepEqual(missingLinkQueue([proof],[link],p,now),[]);
  assert.deepEqual(resolveReorder(a,proof,[link],p,now),original());
 }
 for(const p of [{...policy,affiliateEnabled:false},{...policy,commercialHostingAuthorized:false},{...policy,expiresAt:now}]){
  assert.deepEqual(resolveReorder(a,proof,[link],p,now),original());
 }
 assert.deepEqual(missingLinkQueue([proof],[],{...policy,queueEnabled:false},now),[]);
 const single={...proof,identity:{...identity,variantId:'SINGLE_VERIFIED'}};
 assert.equal(missingLinkQueue([single,proof],[],policy,now).length,2);
 assert.deepEqual(resolveReorder(a,single,[link],policy,now),original());
});
