import assert from 'node:assert/strict';
import {test} from 'node:test';
import {estimateTelemetry} from '../dist/b08-capacity.js';
const scenario={vehicles:100,hoursPerDay:8,intervalSeconds:300,daysPerMonth:30,retentionDays:7,bytesPerObservation:600,bytesPerRequest:1150,retryPercent:5};
test('separates retention rows from monthly ingress and separates retransmissions from stored facts',()=>{
 const r=estimateTelemetry(scenario,{databaseBytes:null,monthlyIngressBytes:null});
 assert.equal(r.pointsPerVehicleDay,96);assert.equal(r.pointsPerMonth,288000);
 assert.equal(r.requestsPerMonth,302400);assert.equal(r.storageBytes,40320000);
 assert.equal(r.ingressBytes,347760000);assert.equal(r.storageLimit,'unknown');
});
test('no rates, subscriptions or assumed vendor allowances are invented',()=>{
 const r=estimateTelemetry(scenario,{databaseBytes:30000000,monthlyIngressBytes:400000000});
 assert.equal(r.storageLimit,'over');assert.equal(r.ingressLimit,'within_scenario');
 assert.throws(()=>estimateTelemetry({...scenario,intervalSeconds:0},{databaseBytes:null,monthlyIngressBytes:null}),RangeError);
});