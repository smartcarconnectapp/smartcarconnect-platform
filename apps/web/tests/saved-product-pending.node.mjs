import test from 'node:test';
import assert from 'node:assert/strict';
import {getSavedProductPending,retainSavedProductPending,clearSavedProductPending} from '../src/saved-product-pending.ts';
test('pending saved-product request is retained for same account, never exposed or cleared by a foreign account',()=>{
 clearSavedProductPending();
 const payload={action:'save',requestId:'fixture-opaque',url:'https://shopee.co.th/fixture'};
 retainSavedProductPending('owner-a',payload);
 assert.equal(getSavedProductPending('owner-a'),payload);
 assert.equal(getSavedProductPending('owner-b'),null);
 clearSavedProductPending('owner-b');
 assert.equal(getSavedProductPending('owner-a'),payload);
 clearSavedProductPending('owner-a');
 assert.equal(getSavedProductPending('owner-a'),null);
 retainSavedProductPending('owner-b',payload);
 clearSavedProductPending();
 assert.equal(getSavedProductPending('owner-b'),null);
});
