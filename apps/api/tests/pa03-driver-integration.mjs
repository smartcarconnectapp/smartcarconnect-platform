import assert from 'node:assert/strict';
import pg from 'pg';
import {randomUUID} from 'node:crypto';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;
assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
assert.equal(process.env.MIGRATION_DATABASE_URL,'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=public');
const admin=new pg.Pool({connectionString:'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc'});
const q=(sql,args=[])=>admin.query(sql,args),one=async(sql,args=[])=>(await q(sql,args)).rows[0];
const db=createDatabase({DATABASE_URL:url});
const actors={member:{subject:'00000000-0000-4000-8000-000000000004',sessionId:'10000000-0000-4000-8000-000000000004'}};
for(const who of ['owner','other','staff','p1','p2','p3','p4','p5','p6','p7','p8','p9','p10'])actors[who]={subject:randomUUID(),sessionId:randomUUID()};
const api=createApi(db,'isolated-pa03',{verify:async h=>{const a=actors[h?.replace('Bearer ','')];return a?{kind:'verified',...a,providers:['google']}:{kind:'unauthorized'};},config:()=>null});
try{
 for(const [who,a] of Object.entries(actors)){
  if(who!=='member'){await q('INSERT INTO auth.users(id) VALUES($1)',[a.subject]);await q('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[a.sessionId,a.subject]);}
  assert.equal((await db.establishIdentity(a.subject,a.sessionId)).status,'active');
 }
 const actorId=async who=>(await one('SELECT id FROM scc."AppUser" WHERE "authSubject"=$1',[actors[who].subject])).id;
 const owner=randomUUID(),staff=randomUUID(),member=await actorId('member');
 for(const [id,who,kind] of [[owner,'owner','OWNER'],[staff,'staff','STAFF']])await q('INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") VALUES($1,$2,$3,\'ACTIVE\',now(),now())',[id,await actorId(who),kind]);
 const provider=randomUUID(),legacy=randomUUID();
 await q('INSERT INTO scc."ServiceProvider"(id,name,status,"verificationStatus","updatedAt") VALUES($1,\'PA03 synthetic provider\',\'ACTIVE\',\'VERIFIED\',now())',[provider]);
 await q('INSERT INTO scc."SupportCase"(id,"requesterId",subject,category,"updatedAt") VALUES($1,$2,\'legacy not consented\',\'OTHER\',now())',[legacy,member]);
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 const memberPath='/api/support-cases',adminPath='/api/admin/support-cases',overview='/api/admin/partner-overview';
 async function request(path,who,code,payload){
  const response=await fetch(base+path,{method:payload===undefined?'GET':'POST',headers:{Authorization:'Bearer '+who,...(payload===undefined?{}:{'Content-Type':'application/json'})},...(payload===undefined?{}:{body:JSON.stringify(payload)})});
  assert.equal(response.status,code,JSON.stringify({path,who,status:response.status,action:payload?.action}));return response.json();
 }
 const post=(path,who,payload,code=200)=>request(path,who,code,payload);
 const list=(path,who)=>post(path,who,{action:'list'});
 const create=(id,subject='Synthetic help request')=>({action:'create',requestId:id,category:'ACCOUNT',subject,consent:true});
 const id=randomUUID(),payload=create(id);
 await request(overview,'other',403);await request(overview,'staff',403);await request(overview,'invalid',401);
 const initial=await request(overview,'owner',200);
 assert.ok(initial.partners.some(p=>p.name==='PA03 synthetic provider'&&p.verification==='VERIFIED'));
 assert.ok(initial.partners.every(p=>Object.keys(p).sort().join(',')==='insuranceKind,kind,name,state,verification'));
 assert.equal(initial.membersWithOpenSupport,null);
 await post(adminPath,'other',{action:'list'},403);await post(adminPath,'staff',{action:'list'},403);
 await post(memberPath,'member',{...payload,consent:false},400);
 await post(memberPath,'member',{...payload,vehicleId:randomUUID()},400);
 const created=await Promise.all([post(memberPath,'member',payload),post(memberPath,'member',payload),post(memberPath,'member',payload)]);
 assert.ok(created.every(r=>r.item.id===id&&r.item.state==='OPEN'));
 assert.equal((await one('SELECT count(*)::int n FROM scc."SupportCase" WHERE id=$1',[id])).n,1);
 assert.equal((await post(memberPath,'member',{action:'receipt',requestId:id})).recorded,true);
 assert.equal((await post(memberPath,'other',{action:'receipt',requestId:id})).recorded,false);
 assert.equal((await post(adminPath,'owner',{action:'receipt',requestId:id})).recorded,false);
 assert.equal((await post(memberPath,'member',{action:'receipt',requestId:randomUUID()})).recorded,false);
 assert.equal((await one('SELECT count(*)::int n FROM scc."AuditEvent" WHERE id=$1',[id])).n,1);
 await post(memberPath,'member',{...payload,subject:'Changed retry'},409);
 assert.ok(!(await list(memberPath,'other')).items.some(c=>c.id===id));
 const own=await list(memberPath,'member'),queue=await list(adminPath,'owner');
 assert.ok(own.items.some(c=>c.id===id));assert.ok(queue.items.some(c=>c.id===id));
 for(const r of [own,queue])assert.ok(r.items.every(c=>c.id!==legacy&&Object.keys(c).sort().join(',')==='category,createdAt,id,nextAction,state,subject,updatedAt'));
 const transition=(action,expectedState,caseId=id)=>({action,expectedState,caseId,requestId:randomUUID()});
 await post(memberPath,'other',transition('close','OPEN'),403);
 await post(adminPath,'owner',transition('claim','OPEN',legacy),403);
 await post(memberPath,'member',transition('claim','OPEN'),400);
 const claim=transition('claim','OPEN');assert.equal((await post(adminPath,'owner',claim)).item.state,'IN_PROGRESS');
 assert.equal((await post(adminPath,'owner',claim)).item.state,'IN_PROGRESS');
 await post(adminPath,'owner',transition('claim','OPEN'),409);
 // Existing dormant grants: resolving the explicitly submitted case revokes only its own grants.
 // Keep independent fixture groups within admission capacity; no retry or changed assertions.
 await new Promise(resolve=>setTimeout(resolve,2750));
 const vehicle=await one('SELECT v.id AS vehicle,p.id AS period FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p ON p."vehicleId"=v.id WHERE v.id=$1 ORDER BY p."startedAt" DESC LIMIT 1',['20000000-0000-4000-8000-000000000004']);
 assert.ok(vehicle);
 const grant=randomUUID(),legacyGrant=randomUUID();
 for(const [gid,cid] of [[grant,id],[legacyGrant,legacy]])await q('INSERT INTO scc."SupportAccessGrant"(id,"caseId","requesterId","vehicleId","periodId","operatorId",scope,state,reason,"startsAt","expiresAt","updatedAt") VALUES($1,$2,$3,$4,$5,$6,\'VEHICLE_METADATA\',\'PENDING\',\'Synthetic no access\',now(),now()+interval \'1 hour\',now())',[gid,cid,member,vehicle.vehicle,vehicle.period,owner]);
 const resolved=transition('resolve','IN_PROGRESS');assert.equal((await post(adminPath,'owner',resolved)).item.state,'RESOLVED');
 assert.equal((await one('SELECT state::text state FROM scc."SupportAccessGrant" WHERE id=$1',[grant])).state,'REVOKED');
 assert.equal((await one('SELECT state::text state FROM scc."SupportAccessGrant" WHERE id=$1',[legacyGrant])).state,'PENDING');
 assert.equal((await post(memberPath,'member',transition('close','RESOLVED'))).item.state,'CLOSED');
 for(const who of ['p1','p2','p3','p4','p5'])await post(memberPath,who,create(randomUUID()));
 const aggregate=await request(overview,'owner',200);assert.ok(aggregate.membersWithOpenSupport>=5);
 const continuityId=randomUUID();await post(memberPath,'other',create(continuityId));
 await post(adminPath,'owner',transition('claim','OPEN',continuityId));
 const successor=randomUUID();
 await q('INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") VALUES($1,$2,\'OWNER\',\'ACTIVE\',now(),now())',[successor,await actorId('p10')]);
 assert.equal((await list(adminPath,'p10')).items.find(c=>c.id===continuityId).nextAction,null);
 await post(adminPath,'p10',transition('recover','IN_PROGRESS',continuityId),409);
 const acl=await one(`SELECT has_table_privilege('scc_app_login','scc."SupportCase"','SELECT,INSERT,UPDATE,DELETE') AS cases,
 has_table_privilege('scc_app_login','scc."SupportAccessGrant"','SELECT,INSERT,UPDATE,DELETE') AS grants,
 has_function_privilege('anon','scc.platform_support_case(uuid,uuid,boolean,jsonb)','EXECUTE') AS anon,
 has_function_privilege('authenticated','scc.platform_partner_overview(uuid,uuid)','EXECUTE') AS auth,
 (SELECT count(*)::int FROM pg_proc WHERE oid IN ('scc.platform_support_case(uuid,uuid,boolean,jsonb)'::regprocedure,'scc.platform_partner_overview(uuid,uuid)'::regprocedure) AND proowner='scc_migration_login'::regrole AND prosecdef) AS restricted`);
 assert.deepEqual(acl,{cases:false,grants:false,anon:false,auth:false,restricted:2});
 await q('UPDATE scc."PlatformOperator" SET status=\'REVOKED\',"revokedAt"=now(),"updatedAt"=now() WHERE id=$1',[owner]);
 await request(overview,'owner',403);await post(adminPath,'owner',{action:'list'},403);
 assert.equal((await list(adminPath,'p10')).items.find(c=>c.id===continuityId).nextAction,'recover');
 const recover=transition('recover','IN_PROGRESS',continuityId);
 assert.equal((await post(adminPath,'p10',recover)).item.state,'IN_PROGRESS');
 assert.equal((await post(adminPath,'p10',{action:'receipt',requestId:recover.requestId})).recorded,true);
 assert.equal((await post(adminPath,'p10',transition('resolve','IN_PROGRESS',continuityId))).item.state,'RESOLVED');
 assert.equal((await post(adminPath,'p10',transition('close','RESOLVED',continuityId))).item.state,'CLOSED');
 console.log('PASS PA03 actual HTTP/PostgreSQL roster, consent, scoped case lifecycle, retries, grant revocation, cohort suppression and denial');
}finally{await new Promise(r=>api.close(r));await db.close();await admin.end();}
