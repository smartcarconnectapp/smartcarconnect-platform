import assert from 'node:assert/strict';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
const subject='00000000-0000-4000-8000-000000000004',sessionId='10000000-0000-4000-8000-000000000004',vehicleId='20000000-0000-4000-8000-000000000004';
const db=createDatabase({DATABASE_URL:url}),api=createApi(db,'isolated-a06',{verify:async h=>h==='Bearer isolated-fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
try{
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+api.address().port;
 const post=(path,details,vehicle=vehicleId,auth=true)=>fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',...(auth?{Authorization:'Bearer isolated-fixture'}:{})},body:JSON.stringify({vehicleId:vehicle,details})});
 const initial=await post('/api/maintenance/list',{action:'list'});assert.equal(initial.status,200);const data=await initial.json();assert.equal(data.items.length,6);assert(data.items.every(x=>x.state==='UNKNOWN'&&x.dueDate===null&&x.dueKm===null));
 const plan={action:'setPlan',requestId:'30000000-0000-4000-8000-000000000081',taskCode:'ENGINE_OIL',expectedRevision:'0',kmInterval:'5000'};
 const p1=await post('/api/maintenance/record',plan);assert.equal(p1.status,200);const oil=(await p1.json()).items.find(x=>x.code==='ENGINE_OIL');assert.equal(oil.planMode,'INTERVAL');assert.equal(oil.personalKmInterval,5000);assert.equal(oil.dueKm,6100);assert.equal(oil.planRevision,1);
 const replay=await post('/api/maintenance/record',plan);assert.equal(replay.status,200);assert.equal((await replay.json()).items.find(x=>x.code==='ENGINE_OIL').planRevision,1);
 assert.equal((await post('/api/maintenance/record',{...plan,kmInterval:'7000'})).status,400);
 assert.equal((await post('/api/maintenance/record',{...plan,requestId:'30000000-0000-4000-8000-000000000082'})).status,400);
 for(const km of ['0','-100','1.5']) assert.equal((await post('/api/maintenance/record',{...plan,requestId:'30000000-0000-4000-8000-000000000086',expectedRevision:'1',kmInterval:km})).status,400);
 for(const [km,rev,id] of [['10000',1,'088'],['12000',2,'089'],['7500',3,'091'],['15000',4,'092']]){
  const response=await post('/api/maintenance/record',{...plan,requestId:'30000000-0000-4000-8000-000000000'+id,expectedRevision:String(rev),kmInterval:km});
  assert.equal(response.status,200);const item=(await response.json()).items.find(x=>x.code==='ENGINE_OIL');assert.equal(item.personalKmInterval,Number(km));assert.equal(item.dueKm,1100+Number(km));assert.equal(item.planRevision,rev+1);
 }
 const target={action:'setPlan',requestId:'30000000-0000-4000-8000-000000000083',taskCode:'OIL_FILTER',expectedRevision:'0',nextKm:'5500'};
 const pt=await post('/api/maintenance/record',target);assert.equal(pt.status,200);const filter=(await pt.json()).items.find(x=>x.code==='OIL_FILTER');assert.equal(filter.planMode,'TARGET');assert.equal(filter.dueKm,5500);assert.equal(filter.lastServiceAt,null);
 assert.equal((await post('/api/maintenance/record',{...target,requestId:'30000000-0000-4000-8000-000000000084',taskCode:'AIR_FILTER',kmInterval:'1000'})).status,400);
 assert.equal((await post('/api/maintenance/record',target,'20000000-0000-4000-8000-000000000099')).status,403);
 const clear={action:'setPlan',requestId:'30000000-0000-4000-8000-000000000085',taskCode:'OIL_FILTER',expectedRevision:'1'};const cleared=await post('/api/maintenance/record',clear);assert.equal(cleared.status,200);assert.equal((await cleared.json()).items.find(x=>x.code==='OIL_FILTER').planMode,'NONE');

 assert.equal((await post('/api/maintenance/list',{action:'list'},vehicleId,false)).status,401);
 assert.equal((await post('/api/maintenance/list',{action:'list'},'20000000-0000-4000-8000-000000000099')).status,403);
 const doc={action:'record',requestId:'30000000-0000-4000-8000-000000000061',type:'ROAD_TAX',expiresOn:'2027-01-01',eventDate:'2025-04-05',amount:'100.25',paidOn:'2025-04-05'};
 for(const r of await Promise.all(Array.from({length:6},()=>post('/api/maintenance/record',doc)))){assert.equal(r.status,200);const d=await r.json();assert.equal(d.documents.length,1);assert.equal(d.documents[0].payments[0].amount,'100.25');}
 assert.equal((await post('/api/maintenance/record',{...doc,amount:'101'})).status,400);
 const ledger=await (await post('/api/expenses/list',{action:'list',period:'2025-04',scope:'vehicle'})).json();assert.equal(ledger.totals[0].amount,'1176.25');
 const renewal={action:'record',requestId:'30000000-0000-4000-8000-000000000062',type:'ROAD_TAX',supersedesId:doc.requestId};
 assert.equal((await post('/api/maintenance/record',renewal)).status,200);
 const final=await (await post('/api/maintenance/list',{action:'list'})).json();assert.equal(final.documents.length,2);assert.equal(final.documents.find(x=>x.id===doc.requestId).superseded,true);assert.equal(final.documents.find(x=>x.id===renewal.requestId).state,'UNKNOWN');
 assert.equal((await post('/api/maintenance/record',{...renewal,requestId:'30000000-0000-4000-8000-000000000063',type:'INSPECTION'})).status,400);
 const oldId='30000000-0000-4000-8000-000000000064';
 assert.equal((await post('/api/expenses/record',{action:'record',period:'2025-04',scope:'vehicle',requestId:oldId,occurredAt:'2025-04-06T00:00:00Z',amount:'123.45',category:'COMPULSORY_INSURANCE'})).status,200);
 const adoption={action:'record',requestId:'30000000-0000-4000-8000-000000000065',type:'COMPULSORY_INSURANCE',existingExpenseId:oldId};
 assert.equal((await post('/api/maintenance/record',adoption)).status,200);assert.equal((await post('/api/maintenance/record',adoption)).status,200);
 assert.equal((await post('/api/maintenance/record',{...adoption,requestId:'30000000-0000-4000-8000-000000000066'})).status,400);
 assert.equal((await (await post('/api/expenses/list',{action:'list',period:'2025-04',scope:'vehicle'})).json()).totals[0].amount,'1299.70');
 const policy={action:'record',requestId:'30000000-0000-4000-8000-000000000067',type:'VOLUNTARY_INSURANCE',provider:'Fixture insurer',plan:'Fixture plan',insuredAmount:'250000.00',deductible:'0',coverageNotes:'Fixture terms'};
 const policyResponse=await post('/api/maintenance/record',policy);assert.equal(policyResponse.status,200);const saved=(await policyResponse.json()).documents.find(x=>x.id===policy.requestId);assert.equal(saved.insuredAmount,'250000.00');assert.equal(saved.deductible,'0.00');assert.equal(saved.coverageNotes,'Fixture terms');assert.equal(saved.state,'UNKNOWN');
 assert.equal((await post('/api/maintenance/record',{...policy,requestId:'30000000-0000-4000-8000-000000000068',insuredAmount:'-1'})).status,400);

 const notification=(details,vehicle=vehicleId,auth=true)=>post('/api/notifications/'+(details.action==='list'?'list':'record'),details,vehicle,auth);
 async function ready(details){const response=await notification(details);assert.equal(response.status,200);return response.json();}
 const start=await ready({action:'list'});assert.equal(start.channel,'IN_APP');assert.equal(start.preferences.length,14);assert(start.preferences.every(p=>!p.enabled&&p.revision===0));assert.equal(start.reminders.length,0);
 assert.equal((await notification({action:'list'},vehicleId,false)).status,401);
 assert.equal((await notification({action:'list'},'20000000-0000-4000-8000-000000000099')).status,403);
 const addDays=n=>{const d=new Date(start.asOf+'T00:00:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10);};
 const duePlan={action:'setPlan',requestId:'30000000-0000-4000-8000-000000000111',taskCode:'AIR_FILTER',expectedRevision:'0',nextDate:addDays(3)};
 assert.equal((await post('/api/maintenance/record',duePlan)).status,200);
 const enable={action:'setPreference',category:'MAINTENANCE',enabled:true,daysBefore:[7,1,0],quietStart:null,quietEnd:null,expectedRevision:0};
 assert.equal((await notification({...enable,daysBefore:[-1]})).status,400);
 assert.equal((await notification({...enable,quietStart:'25:00',quietEnd:'06:00'})).status,400);
 const n1=await ready(enable);assert.equal(n1.preferences.find(p=>p.category==='MAINTENANCE').revision,1);assert.equal(n1.reminders.length,1);assert.equal(n1.reminders[0].dueDate,addDays(3));assert.equal(n1.reminders[0].state,'PENDING');
 const reminderId=n1.reminders[0].id;
 for(const response of await Promise.all(Array.from({length:4},()=>notification(enable)))){assert.equal(response.status,200);const r=await response.json();assert.equal(r.reminders[0].id,reminderId);assert.equal(r.preferences.find(p=>p.category==='MAINTENANCE').revision,1);}
 assert.equal((await notification({...enable,daysBefore:[10]})).status,400);
 assert.equal((await notification({action:'ack',reminderId},'20000000-0000-4000-8000-000000000099')).status,403);
 for(const response of await Promise.all(Array.from({length:4},()=>notification({action:'ack',reminderId})))){assert.equal(response.status,200);assert.equal((await response.json()).reminders[0].state,'SENT');}
 assert.equal((await ready({action:'list'})).reminders[0].id,reminderId);
 const changedThreshold=await ready({...enable,daysBefore:[30],expectedRevision:1});assert.equal(changedThreshold.reminders[0].id,reminderId);assert.equal(changedThreshold.reminders[0].state,'SENT');
 const expiry={action:'record',requestId:'30000000-0000-4000-8000-000000000112',type:'INSPECTION',expiresOn:addDays(5)};
 assert.equal((await post('/api/maintenance/record',expiry)).status,200);
 const now=new Date(Date.now()+7*3600000),minutes=now.getUTCHours()*60+now.getUTCMinutes();
 const hm=m=>{m=(m+1440)%1440;return String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0');};
 const insp={...enable,category:'INSPECTION',quietStart:hm(minutes-60),quietEnd:hm(minutes+60)};
 assert.equal((await ready(insp)).reminders.filter(r=>r.category==='INSPECTION').length,0);
 const visible=await ready({...insp,quietStart:null,quietEnd:null,expectedRevision:1});const inspection=visible.reminders.find(r=>r.category==='INSPECTION');assert(inspection);assert.equal(inspection.dueDate,addDays(5));
 const renewInspection={action:'record',requestId:'30000000-0000-4000-8000-000000000113',type:'INSPECTION',supersedesId:expiry.requestId,expiresOn:addDays(90)};
 assert.equal((await post('/api/maintenance/record',renewInspection)).status,200);
 assert.equal((await ready({action:'list'})).reminders.some(r=>r.id===inspection.id),false);
 assert.equal((await notification({action:'ack',reminderId:inspection.id})).status,400);
 const disabled=await ready({...enable,enabled:false,expectedRevision:2});assert.equal(disabled.reminders.length,0);
 const pushPref=await ready({...enable,channel:'WEB_PUSH'});assert.equal(pushPref.reminders.length,0);assert.equal(pushPref.pushReminders.length,1);assert.equal(pushPref.pushReminders[0].outcome,null);assert.equal(pushPref.pushDevice.enabled,false);
 assert.equal(pushPref.preferences.find(p=>p.category==='MAINTENANCE'&&p.channel==='IN_APP').enabled,false);
 assert.equal(pushPref.preferences.find(p=>p.category==='MAINTENANCE'&&p.channel==='WEB_PUSH').enabled,true);
 assert.equal((await notification({action:'setPush',endpoint:'https://fcm.googleapis.com/fcm/send/fixture',expectedRevision:0})).status,503);
 const warranty=await ready({...enable,category:'WARRANTY',daysBefore:[365]});assert(warranty.reminders.some(r=>r.category==='WARRANTY'));assert.equal((await ready({...enable,category:'WARRANTY',daysBefore:[365],enabled:false,expectedRevision:1})).reminders.length,0);
 assert.equal((await (await post('/api/expenses/list',{action:'list',period:'2025-04',scope:'vehicle'})).json()).totals[0].amount,'1299.70');
 console.log('PASS A07 restricted driver/API: consent, date source, quiet window, renewal cancellation, duplicate preference/ack retry and scope, preserved expense');

 console.log('PASS A06 restricted driver/API: missing variant, no speculative targets, canonical compliance payment, concurrent replay, renewal and scope');
}finally{await new Promise(resolve=>api.close(resolve));await db.close();}
