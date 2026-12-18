import assert from 'node:assert/strict';
import {test} from 'node:test';
import {reconcileVehicleCost} from '../dist/b05-vehicle-cost.js';
const scope={garageId:'garage',vehicleId:'vehicle',periodId:'period',fromMs:0,toMs:1000};
const cash={...scope,complete:true,cashByCurrency:[{currency:'THB',minorUnits:150000,entryCount:2},{currency:'USD',minorUnits:1000,entryCount:1}]};
const odometer={...scope,meters:30000,coveredMs:1000,blockedMs:0,source:'verified_odometer',quality:'usable'};
const phone={...odometer,meters:28000,source:'phone_estimate'};
test('verified odometer wins while GPS remains distinct and currencies are not pooled',()=>{
 const r=reconcileVehicleCost(scope,cash,odometer,phone);
 assert.equal(r.observed.meters,30000);assert.equal(r.estimate.meters,28000);
 assert.equal(r.costPerKm[0].minorUnitsPerKm,5000);
 assert.deepEqual(r.costPerKm.map(x=>[x.currency,x.basis]),[['THB','verified_odometer'],['USD','verified_odometer']]);
});
test('full GPS substitute is labeled estimated; missing intervals never generate cost per km',()=>{
 assert.equal(reconcileVehicleCost(scope,cash,null,phone).costPerKm[0].basis,'phone_estimate');
 assert.equal(reconcileVehicleCost(scope,cash,null,{...phone,coveredMs:800,blockedMs:200}).costPerKm.length,0);
 assert.equal(reconcileVehicleCost(scope,cash,{...odometer,meters:0},null).costPerKm.length,0);
});
test('scope and cutoff must match, canonical totals are not invented or duplicated',()=>{
 assert.deepEqual(reconcileVehicleCost(scope,{...cash,periodId:'prior'},odometer,phone).cash,[]);
 assert.deepEqual(reconcileVehicleCost(scope,cash,{...odometer,garageId:'other'},null).costPerKm,[]);
 assert.deepEqual(reconcileVehicleCost(scope,cash,null,{...phone,toMs:2000}).costPerKm,[]);
 assert.deepEqual(reconcileVehicleCost(scope,{...cash,cashByCurrency:[cash.cashByCurrency[0],cash.cashByCurrency[0]]},odometer,null).costPerKm,[]);
 assert.deepEqual(reconcileVehicleCost(scope,{...cash,complete:false},odometer,phone).costPerKm,[]);
});