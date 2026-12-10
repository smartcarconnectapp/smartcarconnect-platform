import assert from 'node:assert/strict';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;
assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
const subject='00000000-0000-4000-8000-000000000004',sessionId='10000000-0000-4000-8000-000000000004',vehicleId='20000000-0000-4000-8000-000000000004';
const db=createDatabase({DATABASE_URL:url});
const api=createApi(db,'isolated-a05',{verify:async h=>h==='Bearer isolated-fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
const id='30000000-0000-4000-8000-000000000051',line='30000000-0000-4000-8000-000000000052',pay='30000000-0000-4000-8000-000000000053';
try {
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+api.address().port;
 const post=(path,details,vehicle=vehicleId,authorized=true)=>fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',...(authorized?{Authorization:'Bearer isolated-fixture'}:{})},body:JSON.stringify({vehicleId:vehicle,details})});
 const record={action:'record',requestId:id,performedAt:'2025-04-02T00:00:00Z',workType:'oil change',provider:'fixture shop',odometerKm:'1100',lines:[{id:line,type:'PART',description:'oil',brand:'fixture',code:'X',quantity:'2',unitCost:'125'}],payments:[{id:pay,mode:'new',amount:'250.00',category:'MAINTENANCE',paidAt:'2025-04-02T00:00:00Z'},{id:'30000000-0000-4000-8000-000000000058',mode:'new',amount:'50.25',category:'LABOR',paidAt:'2025-04-02T00:00:00Z'}],warranties:[{lineId:line,startsOn:'2025-04-02',endsOn:'2026-04-02'}],tasks:['ENGINE_OIL']};
 const initial=await post('/api/services/list',{action:'list'});assert.equal(initial.status,200);
 const retries=await Promise.all(Array.from({length:6},()=>post('/api/services/record',record)));
 for(const response of retries){assert.equal(response.status,200);const data=await response.json();assert.equal(data.entries.length,1);assert.equal(data.entries[0].payments.length,2);assert.equal(data.entries[0].lines[0].description,'oil');assert.equal(data.entries[0].warranties[0].lineId,line);assert.equal(data.entries[0].odometerKm,1100);}
 assert.equal((await post('/api/services/record',{...record,workType:'conflict'})).status,400);
 assert.equal((await post('/api/services/list',{action:'list'},vehicleId,false)).status,401);
 assert.equal((await post('/api/services/list',{action:'list'},'20000000-0000-4000-8000-000000000099')).status,403);
 const ledger=async()=>{const r=await post('/api/expenses/list',{action:'list',period:'2025-04',scope:'vehicle'});assert.equal(r.status,200);return r.json();};
 assert.equal((await ledger()).totals[0].amount,'950.50');
 const generalId='30000000-0000-4000-8000-000000000054';
 assert.equal((await post('/api/expenses/record',{action:'record',period:'2025-04',scope:'vehicle',requestId:generalId,occurredAt:'2025-04-03T00:00:00Z',amount:'125.50',category:'MAINTENANCE'})).status,200);
 const adoption={action:'record',requestId:'30000000-0000-4000-8000-000000000055',performedAt:'2025-04-03T00:00:00Z',workType:'repair',payments:[{id:generalId,mode:'existing'}]};
 assert.equal((await post('/api/services/record',adoption)).status,200);
 assert.equal((await post('/api/services/record',adoption)).status,200);
 assert.equal((await ledger()).totals[0].amount,'1076.00');
 const invalid={...adoption,requestId:'30000000-0000-4000-8000-000000000056',payments:[{id:'30000000-0000-4000-8000-000000000057',mode:'new',amount:'10',category:'LABOR',paidAt:'2025-04-03T00:00:00Z'},{id:generalId,mode:'existing'}]};
 assert.equal((await post('/api/services/record',invalid)).status,400);
 assert.equal((await ledger()).totals[0].amount,'1076.00');
 const final=await (await post('/api/services/list',{action:'list'})).json();assert.equal(final.entries.length,2);assert.equal(final.eligible.some(x=>x.id===generalId),false);
 const noPay={action:'record',requestId:'30000000-0000-4000-8000-000000000059',performedAt:'2025-04-04T00:00:00Z',workType:'inspection without charge',noPayment:'true'};
 const none=await (await post('/api/services/record',noPay)).json();assert.equal(none.entries[0].paymentState,'NONE');
 const unknown=await (await post('/api/services/record',{...noPay,requestId:'30000000-0000-4000-8000-000000000060',workType:'unknown cost',noPayment:'false'})).json();assert.equal(unknown.entries.find(x=>x.workType==='unknown cost').paymentState,'UNKNOWN');assert.equal((await ledger()).totals[0].amount,'1076.00');
 console.log('PASS A05 actual driver/API, concurrent service replay, canonical ledger, explicit adoption, atomic rollback, warranty, odometer and scope');
}finally{await new Promise(resolve=>api.close(resolve));await db.close();}
