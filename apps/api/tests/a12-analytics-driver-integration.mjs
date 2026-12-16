// Actual isolated PostgreSQL and HTTP; reuse existing committed A04 canonical fixtures.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;
assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
const admin=new pg.Pool({connectionString:'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc'});
const db=createDatabase({DATABASE_URL:url});
const subject=randomUUID(),sessionId=randomUUID(),vehicle=randomUUID(),second=randomUUID(),foreign=randomUUID(),fs=randomUUID(),fv=randomUUID();
const api=createApi(db,'isolated-a12',{verify:async h=>h==='Bearer owner'?{kind:'verified',subject,sessionId,providers:['google']}:h==='Bearer foreign'?{kind:'verified',subject:foreign,sessionId:fs,providers:['google']}:{kind:'unauthorized'},config:()=>null});
const q=(s,a=[])=>admin.query(s,a);
try{
 for(const [u,s,v] of [[subject,sessionId,vehicle],[foreign,fs,fv]]){
  await q('INSERT INTO auth.users(id) VALUES($1)',[u]);await q('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[s,u]);
  assert.equal((await db.establishIdentity(u,s)).status,'active');assert.equal((await db.personalGarage(u,s,'create',v,{nickname:'A12 fixture'})).status,'ready');
 }
 assert.equal((await db.personalGarage(subject,sessionId,'create',second,{nickname:'A12 second'})).status,'ready');
 const use=async(v,action,occurredAt,extra={})=>assert.equal((await db.personalUsage(subject,sessionId,v,{action,requestId:randomUUID(),occurredAt,...extra})).status,'ready');
 const expense=async(v,occurredAt,amount)=>assert.equal((await db.personalExpenses(subject,sessionId,v,{action:'record',requestId:randomUUID(),period:'2025',scope:'vehicle',occurredAt,amount,category:'CAR_WASH'})).status,'ready');
 await use(vehicle,'fuel','2025-04-01T00:00:00Z',{amount:'1000',quantity:'40',odometerKm:'1000',fuelType:'DIESEL',fullTank:true});
 await use(vehicle,'fuel','2025-04-10T00:00:00Z',{amount:'1000',quantity:'40',odometerKm:'1400',fuelType:'DIESEL',fullTank:true});
 await expense(vehicle,'2025-04-05T00:00:00Z','100.25');
 await expense(second,'2025-04-30T17:00:00Z','50.50'); // May in Bangkok
 await expense(second,'2025-04-30T16:59:59Z','200.00');
 await new Promise(r=>api.listen(0,'127.0.0.1',r));
 const path='http://127.0.0.1:'+api.address().port+'/api/analytics/list';
 async function post(v=vehicle,p={action:'list',period:'2025-04',scope:'vehicle'},who='owner',expected=200){const r=await fetch(path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+who},body:JSON.stringify({vehicleId:v,details:p})});const b=await r.json();assert.equal(r.status,expected,JSON.stringify(b));return b;}
 const before=await q('SELECT count(*)::int n FROM scc."Expense"');
 const a=await post();assert.equal(a.totals[0].amount,'2100.25');assert.equal(a.distance[0].km,400);assert.equal(a.distance[0].cost_per_km,'2.75');assert.equal(a.fuel[0].km_per_l,'10.00');assert.equal(a.fuel[0].derived,false);assert.equal(a.economicTco,null);assert.equal(a.evEfficiency,null);
 const all=await post(vehicle,{action:'list',period:'2025-04',scope:'all'});assert.equal(all.totals[0].amount,'2300.25');assert.equal(all.cars.length,2);
 const year=await post(vehicle,{action:'list',period:'2025',scope:'all'});assert.equal(year.totals[0].amount,'2350.75');assert.equal(year.months.length,2);
 const empty=await post(vehicle,{action:'list',period:'2025-03',scope:'all'});assert.deepEqual(empty.totals,[]);assert.equal(empty.vehicles.length,2);
 await post(fv,undefined,'owner',403);await post(vehicle,undefined,'foreign',403);await post(vehicle,undefined,'none',401);await post(vehicle,{action:'record',period:'2025',scope:'all'},'owner',400);
 await post(vehicle,{action:'list',period:'2025-13',scope:'all'},'owner',400);
 assert.deepEqual((await q('SELECT count(*)::int n FROM scc."Expense"')).rows,before.rows);
 // Verify actual canonical service payment and explicit no-payment service, not duplicated line estimates.
 const service=await db.personalServices(subject,sessionId,vehicle,{action:'record',requestId:randomUUID(),performedAt:'2025-04-06T00:00:00Z',workType:'Synthetic service',lines:[{id:randomUUID(),type:'PART',description:'Fixture',quantity:'2',unitCost:'300'}],payments:[{id:randomUUID(),mode:'new',amount:'250.00',category:'MAINTENANCE',paidAt:'2025-04-06T00:00:00Z'}]});
 assert.equal(service.status,'ready');let report=await post();assert.equal(report.totals[0].amount,'2350.25');assert.equal(report.services[0].n,1);assert.equal(report.serviceCash[0].amount,'250.00');
 const root=(await q('SELECT id FROM scc."OdometerRecord" WHERE "vehicleId"=$1 AND "valueKm"=1400',[vehicle])).rows[0].id;
 assert.equal((await db.personalUsage(subject,sessionId,vehicle,{action:'correction',requestId:randomUUID(),correctionOfId:root,odometerKm:'1500'})).status,'ready');
 report=await post();assert.equal(report.distance[0].km,500);assert.equal(report.fuel[0].km_per_l,'12.50');
 await use(vehicle,'fuel','2025-04-12T00:00:00Z',{amount:'250',fuelType:'DIESEL'});
 await use(vehicle,'fuel','2025-04-15T00:00:00Z',{amount:'1000',unitPrice:'25',fuelType:'DIESEL',fullTank:true,odometerKm:'1900'});
 report=await post();assert.equal(report.fuel.length,0);assert.equal(report.energy[0].n,4);assert.equal(report.energy[0].known,3);assert.equal(report.energy[0].derived_count,1);
 await use(vehicle,'reset','2025-04-20T00:00:00Z',{odometerKm:'10',resetReason:'Synthetic meter replacement'});
 report=await post();assert.equal(report.distance.length,0);assert.equal(report.fuel.length,0);
 await use(second,'charging','2025-04-15T00:00:00Z',{amount:'120',quantity:'20'});
 report=await post(second);assert.equal(report.totals[0].amount,'320.00');assert.equal(report.energy[0].unit,'kWh');assert.equal(report.evEfficiency,null);
 const acl=(await q(`SELECT has_table_privilege('scc_app_login','scc."Expense"','SELECT') raw,has_function_privilege('scc_app_login','scc.personal_analytics(uuid,uuid,uuid,jsonb)','EXECUTE') admitted`)).rows[0];assert.deepEqual(acl,{raw:false,admitted:true});
 console.log('A12 actual native HTTP report: exact cash, Bangkok month, multi-car, covered distance, full-to-full, no write, access denial PASS');
}finally{if(api.listening)await new Promise(r=>api.close(r));await db.close();await admin.end();}
