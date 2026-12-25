import test from 'node:test';
import assert from 'node:assert/strict';
import {ownerReceiptKey,readOwnerReceipt,reserveOwnerReceipt,clearOwnerReceipt,hasReceiptRow} from '../src/owner-write-receipt.ts';
const scope={accountId:'owner-a',vehicleId:'car-a',periodId:'period-a',kind:'expense'};
const a='00000000-0000-4000-8000-000000000001',b='00000000-0000-4000-8000-000000000002';
const storage=()=>{const values=new Map();return {values,getItem:k=>values.get(k)??null,setItem:(k,v)=>values.set(k,v),removeItem:k=>values.delete(k)}};
test('same admitted scope reopens the opaque receipt, with no financial payload or raw ids',async()=>{
 const s=storage(),key=await ownerReceiptKey(scope);
 assert.match(key,/^scc:owner-write-receipt:v1:[a-f0-9]{64}$/);
 assert.equal(reserveOwnerReceipt(key,a,s),'saved');
 assert.equal(readOwnerReceipt(await ownerReceiptKey(scope),s),a);
 assert.deepEqual([...s.values.values()],[a]);
 for(const changed of [{accountId:'owner-b'},{vehicleId:'car-b'},{periodId:'period-b'},{kind:'energy'},{kind:'service'}])assert.equal(readOwnerReceipt(await ownerReceiptKey({...scope,...changed}),s),null);
});
test('lost response retries the exact id, a different id cannot replace pending',async()=>{
 const s=storage(),key=await ownerReceiptKey(scope);
 assert.equal(reserveOwnerReceipt(key,a,s),'saved');
 assert.equal(reserveOwnerReceipt(key,a,s),'saved');
 assert.equal(reserveOwnerReceipt(key,b,s),'conflict');
 clearOwnerReceipt(key,b,s);assert.equal(readOwnerReceipt(key,s),a);
 assert.equal(hasReceiptRow(a,[null,{id:b},{id:a}]),true);
 assert.equal(hasReceiptRow(a,[null,{id:b}]),false);
 clearOwnerReceipt(key,a,s);assert.equal(readOwnerReceipt(key,s),null);assert.equal(reserveOwnerReceipt(key,b,s),'saved');
});
test('blocked storage and invalid UUID fail safely without throwing',async()=>{
 const key=await ownerReceiptKey(scope),s={getItem:()=>{throw Error('blocked')},setItem:()=>{throw Error('blocked')},removeItem:()=>{throw Error('blocked')}};
 assert.equal(readOwnerReceipt(key,s),null);assert.equal(reserveOwnerReceipt(key,a,s),'unavailable');clearOwnerReceipt(key,a,s);
 assert.equal(reserveOwnerReceipt(key,'not a uuid',storage()),'unavailable');
});