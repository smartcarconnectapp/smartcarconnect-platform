// Disposable CI only. All care evidence and consent are synthetic; no real customer enrollment.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;
assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
assert.equal(process.env.MIGRATION_DATABASE_URL,'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=public');
const admin=new pg.Pool({connectionString:'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc'});
const db=createDatabase({DATABASE_URL:url});
const owner={subject:'00000000-0000-4000-8000-000000000113',sessionId:'10000000-0000-4000-8000-000000000113'};
const other={subject:'00000000-0000-4000-8000-000000000112',sessionId:'10000000-0000-4000-8000-000000000112'};
const api=createApi(db,'isolated-a12-care',{verify:async h=>h==='Bearer owner'?{kind:'verified',...owner,providers:['google']}:h==='Bearer other'?{kind:'verified',...other,providers:['google']}:{kind:'unauthorized'},config:()=>null});
const q=(s,a=[])=>admin.query(s,a);const one=async(s,a=[])=> (await q(s,a)).rows[0];
try{
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const path='http://127.0.0.1:'+api.address().port+'/api/admin/care-analytics';
 async function post(who='owner',payload={action:'list'},expected=200){const r=await fetch(path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+who},body:JSON.stringify(payload)});const b=await r.json();assert.equal(r.status,expected,JSON.stringify(b));return b;}
 assert.equal((await post()).availability,'DISABLED');await post('other',undefined,403);await post('none',undefined,401);await post('owner',{action:'list',userId:randomUUID()},400);
 const op=(await one('SELECT p.id FROM scc."PlatformOperator" p JOIN scc."AppUser" u ON u.id=p."userId" WHERE u."authSubject"=$1 AND p.status=\'ACTIVE\'',[owner.subject])).id;
 const times=await one(`SELECT ((date_trunc('month',now() AT TIME ZONE 'Asia/Bangkok')-interval '1 month') AT TIME ZONE 'Asia/Bangkok')+interval '1 day' AS start,
 ((date_trunc('month',now() AT TIME ZONE 'Asia/Bangkok')-interval '1 month') AT TIME ZONE 'Asia/Bangkok')+interval '3 days' AS due,
 ((date_trunc('month',now() AT TIME ZONE 'Asia/Bangkok')-interval '1 month') AT TIME ZONE 'Asia/Bangkok')+interval '4 days' AS done,
 ((date_trunc('month',now() AT TIME ZONE 'Asia/Bangkok')-interval '1 month') AT TIME ZONE 'Asia/Bangkok')+interval '10 days' AS finish`);
 await q(`INSERT INTO scc."FeatureRelease"(id,"featureKey",environment,version,state,"rolloutPercent","startsAt","endsAt","changedById","updatedAt") VALUES(gen_random_uuid(),'A12_CARE_ANALYTICS','DEV',1,'ACTIVE',100,now()-interval '1 minute',now()+interval '1 day',$1,now())`,[op]);
 assert.equal((await post()).availability,'INSUFFICIENT');
 const sp=randomUUID(),sl=randomUUID(),so=randomUUID();
 await q('INSERT INTO scc."ServiceProvider"(id,name,"updatedAt") VALUES($1,\'synthetic\',now())',[sp]);
 await q('INSERT INTO scc."ServiceLocation"(id,"providerId",name,"updatedAt") VALUES($1,$2,\'synthetic\',now())',[sl,sp]);
 await q('INSERT INTO scc."ServiceOffering"(id,"locationId",name,"updatedAt") VALUES($1,$2,\'synthetic\',now())',[so,sl]);
 const users=[];
 for(let i=0;i<15;i++){
  const subject=randomUUID(),session=randomUUID(),v=randomUUID(),o=randomUUID(),x=randomUUID(),e=randomUUID();
  await q('INSERT INTO auth.users(id) VALUES($1)',[subject]);await q('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[session,subject]);
  const a=await db.establishIdentity(subject,session);assert.equal(a.status,'active');assert.equal((await db.personalGarage(subject,session,'create',v,{nickname:'synthetic care'})).status,'ready');
  const p=(await one('SELECT id FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=$1',[v])).id;users.push(a.accountId);
  await q('UPDATE scc."VehicleOwnershipPeriod" SET "startedAt"=$2 WHERE id=$1',[p,times.start]);
  await q(`INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt") VALUES(gen_random_uuid(),$1,'A12_CARE_ANALYTICS','A12_CARE_ANALYTICS_V1',$2,now())`,[a.accountId,times.start]);
  await q(`INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","updatedAt") VALUES($1,$2,$3,'ROAD_TAX',($4::timestamptz AT TIME ZONE 'Asia/Bangkok')::date,now())`,[x,v,p,times.due]);
  await q(`INSERT INTO scc."CareOpportunity"(id,"vehicleId","periodId","expiryId","cycleKey","triggerState",eligibility,"triggerVersion","dueOn","detectedAt","actualDueAt","observationWindowEndsAt","updatedAt") VALUES($1,$2,$3,$4,'fixture-cycle','DUE','ELIGIBLE','fixture-v1',($5::timestamptz AT TIME ZONE 'Asia/Bangkok')::date,$6,$5,$7,now())`,[o,v,p,x,times.due,times.start,times.finish]);
  if(i<5||i>=10){
   await q(`INSERT INTO scc."RecommendationExposure"(id,"opportunityId","vehicleId","periodId","serviceOfferingId","eventKey","presentedAt","recordedAt","rankingVersion",position,channel,"presentationVersion","updatedAt") VALUES($1,$2,$3,$4,$5,$1::uuid::text,$6,$6,'fixture',1,'fixture','fixture',now())`,[e,o,v,p,so,times.due]);
   if(i>=10){for(let j=0;j<2;j++)await q(`INSERT INTO scc."RecommendationEngagementEvent"(id,"exposureId","opportunityId","eventKey",kind,"occurredAt","recordedAt","updatedAt") VALUES($1,$2,$3,$1::uuid::text,'CLICK',$4,$4,now())`,[randomUUID(),e,o,times.done]);}
  }
  if(i<5){
   const sr=randomUUID();
   await q(`INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","recordedById","updatedAt") VALUES($1,$2,$3,$4,'synthetic service',$5,now())`,[sr,v,p,times.done,a.accountId]);
   await q(`INSERT INTO scc."CareOutcome"(id,"opportunityId","vehicleId","periodId","serviceRecordId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","evidenceKey","occurredAt","observedAt","updatedAt") VALUES($1,$2,$3,$4,$5,'SERVICE_RECORD','CARE_COMPLETION','CONFIRMED','OUTSIDE_PLATFORM',$1::uuid::text,$5::uuid::text,'fixture','fixture evidence',$6,$6,now())`,[randomUUID(),o,v,p,sr,times.done]);
  }else{
   const out=randomUUID();
   await q(`INSERT INTO scc."CareOutcome"(id,"opportunityId","vehicleId","periodId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","occurredAt","observedAt","updatedAt") VALUES($1,$2,$3,$4,'USER_REPORT','CARE_COMPLETION','REPORTED','USER_REPORTED',$1::uuid::text,$1::uuid::text,'fixture',$5,$5,now())`,[out,o,v,p,times.done]);
   if(i>=10)await q(`INSERT INTO scc."CareOutcome"(id,"opportunityId","vehicleId","periodId",source,kind,state,attribution,"eventKey","sourceCorrelationKey","attributionVersion","occurredAt","observedAt","supersedesOutcomeId","updatedAt") VALUES($1,$2,$3,$4,'USER_REPORT','CARE_COMPLETION','REVERSED','USER_REPORTED',$1::uuid::text,$5::uuid::text,'fixture',$6,$6,$5,now())`,[randomUUID(),o,v,p,out,times.done]);
  }
 }
 const before=await one('SELECT count(*)::int n FROM scc."CareOutcome"');
 const r=await post();assert.equal(r.availability,'AVAILABLE');assert.deepEqual(r.metrics,{eligible:15,mature:15,exposed:10,clicked:5,recordedCare:5,reportedCare:5,unknownCare:5,coveragePercent:'66.67',completionPercent:'66.67'});assert.equal(r.uptake,null);
 assert.ok(!JSON.stringify(r).includes(users[0]));assert.deepEqual(await one('SELECT count(*)::int n FROM scc."CareOutcome"'),before);
 await q('UPDATE scc."Consent" SET "revokedAt"=now() WHERE "userId"=$1 AND purpose=\'A12_CARE_ANALYTICS\'',[users[0]]);
 const small=await post();assert.equal(small.availability,'INSUFFICIENT');assert.equal(small.metrics,null);
 await q(`UPDATE scc."FeatureRelease" SET state='PAUSED' WHERE "featureKey"='A12_CARE_ANALYTICS'`);
 assert.equal((await post()).availability,'DISABLED');
 console.log('A12 actual care HTTP/PostgreSQL: closed release, consent, owner scope, unique cycles, clicks not conversions, reversed reports, small-cell suppression PASS');
}finally{if(api.listening)await new Promise(r=>api.close(r));await db.close();await admin.end();}
