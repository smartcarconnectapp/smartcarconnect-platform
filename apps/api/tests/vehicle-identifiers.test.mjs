import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createVehicleIdentifierCodec,parseIdentifierPayload} from '../dist/vehicle-identifiers.js';
import {randomBytes} from 'node:crypto';
test('vehicle identifiers encrypt with fresh nonce and bind vehicle and field; fail closed',()=>{
 assert.equal(createVehicleIdentifierCodec(undefined),null);assert.throws(()=>createVehicleIdentifierCodec('bad'));
 const key=randomBytes(32).toString('hex'),codec=createVehicleIdentifierCodec(key),id='20000000-0000-4000-8000-000000000011';
 const a=codec.encrypt(id,'registration','ทดสอบ 123'),b=codec.encrypt(id,'registration','ทดสอบ 123');
 assert.notEqual(a,b);assert(!a.includes('ทดสอบ'));assert.equal(codec.decrypt(id,'registration',a),'ทดสอบ 123');
 assert.throws(()=>codec.decrypt(id,'vin',a));assert.throws(()=>codec.decrypt(id.replace('011','012'),'registration',a));
 assert.throws(()=>createVehicleIdentifierCodec(randomBytes(32).toString('hex')).decrypt(id,'registration',a));
 assert.throws(()=>codec.decrypt(id,'registration','plaintext'));assert.equal(codec.decrypt(id,'registration',null),null);
 assert.deepEqual(parseIdentifierPayload({registration:' ทดสอบ 123 ',vin:'testvin-123'}),{registration:'ทดสอบ 123',vin:'TESTVIN-123'});
 assert.equal(parseIdentifierPayload({registration:'abc',vin:'xyz',extra:1}),null);assert.equal(parseIdentifierPayload({registration:'abc',vin:'invalid space'}),null);
});
