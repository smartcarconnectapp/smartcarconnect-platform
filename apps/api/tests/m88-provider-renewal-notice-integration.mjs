import assert from 'node:assert/strict';
import {randomUUID,generateKeyPairSync} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
import {createRenewalNoticeService} from '../dist/renewal-notice.js';
const url=process.env.SCC_M88_FIXTURE_URL;
assert.equal(url,'postgresql://scc_app_login@127.0.0.1:5788/scc_m88_final2');
const admin=new pg.Pool({connectionString:'postgresql://scc@127.0.0.1:5788/scc_m88_final2'});
const app=new pg.Pool({connectionString:url});
const identities=Object.fromEntries(['provider','owner','foreign'].map(x=>[x,{kind:'verified',subject:randomUUID(),sessionId:randomUUID(),providers:['google']}]));
const db=createDatabase({DATABASE_URL:url});
const privateKey=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey.export({type:'pkcs8',format:'pem'});
let calls=0,requests=0,responseStatus=201;
const service=createRenewalNoticeService({SCC_RENEWAL_PUSH_ENABLED:'true',SCC_RENEWAL_PUSH_PRIVATE_KEY:privateKey,SCC_RENEWAL_PUSH_SUBJECT:'https://smartcarconnect.vercel.app'},(sql,values)=>app.query(sql,values),async(endpoint,options)=>{
 calls++;assert.equal(endpoint,'https://fcm.googleapis.com/fcm/send/fixture-'+identities.owner.subject);assert.equal(options.method,'POST');assert.ok(options.headers.Authorization.startsWith('vapid '));assert.equal(options.headers.Topic,'scc-renewal');assert.equal(options.body,undefined);return new Response(null,{status:responseStatus});
});
assert.ok(service);
const api=createApi({...db,renewalNotice:service},'isolated-m88',{verify:async h=>identities[h?.replace('Bearer fixture-','')]??{kind:'unauthorized'},config:()=>null});
try{
 const q=await admin.query("SELECT current_database() name,inet_server_port() port,inet_server_addr()::text addr,to_regclass('scc.\"ProviderOwnerInviteLink\"') AS m87");
 assert.equal(q.rows[0].name,'scc_m88_final2');assert.equal(q.rows[0].port,5788);assert.equal(q.rows[0].addr,'127.0.0.1/32');assert.ok(q.rows[0].m87);
 for(const x of Object.values(identities)){await admin.query('INSERT INTO auth.users(id) VALUES($1)',[x.subject]);await admin.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[x.sessionId,x.subject]);assert.equal((await db.establishIdentity(x.subject,x.sessionId)).status,'active');}
 const ownerId=(await db.establishIdentity(identities.owner.subject,identities.owner.sessionId)).accountId;
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+api.address().port;
 async function post(path,body,who='provider',expected=200){const res=await fetch(base+path,{method:'POST',headers:{Authorization:'Bearer fixture-'+who,'Content-Type':'application/json'},body:JSON.stringify(body)});requests++;const j=await res.json();assert.equal(res.status,expected,JSON.stringify({action:body.action,who,status:res.status,j}));return j;}
 const w='/api/partners/workspace',i='/api/partners/intake',n='/api/partners/renewal-notices';
 const pr=randomUUID(),intake=randomUUID(),day=(await admin.query("SELECT to_char((now() AT TIME ZONE 'Asia/Bangkok')::date+31,'YYYY-MM-DD') tax,to_char((now() AT TIME ZONE 'Asia/Bangkok')::date+62,'YYYY-MM-DD') insurance")).rows[0];
 const endpoint='https://fcm.googleapis.com/fcm/send/fixture-'+identities.owner.subject;
 await post(w,{action:'register',providerId:pr,name:'M88 HTTP fixture'});
 await post(i,{action:'draft',providerId:pr,intakeId:intake,vehicleName:'M88 HTTP vehicle',ownerName:'Fixture',taxExpiresOn:day.tax,compulsoryExpiresOn:day.tax,insuranceExpiresOn:day.insurance});
 const list={action:'customerRows',providerId:pr,due:'ALL',query:'M88 HTTP vehicle',pageSize:50};
 let row=(await post(w,list)).rows[0];assert.equal(row.renewalNotices,null);
 const send={action:'send',providerId:pr,key:'I:'+intake,documentType:'TAX_AND_COMPULSORY',expiresOn:day.tax};
 await post(n,send,'provider',400);assert.equal(calls,0);
 await post(i,{action:'invite',intakeId:intake,recipientCode:ownerId});await post(i,{action:'claim',intakeId:intake,newVehicle:true,importDates:true,categories:['BASIC','COMPLIANCE']},'owner');
 row=(await post(w,list)).rows[0];assert.equal(row.kind,'LINK');assert.equal(row.renewalNotices.ready,false);
 send.key=row.key;
 const unavailable=await post(n,send);assert.equal(unavailable.notRegistered,true);assert.equal(calls,0);
 await post(n,{action:'status'},'anonymous',401);
 await post(n,{action:'register',endpoint:'https://evil.example/test'},'owner',400);
 assert.equal((await post(n,{action:'register',endpoint},'owner')).registered,true);
 await post(n,{action:'register',endpoint},'foreign',409);
 row=(await post(w,list)).rows[0];assert.equal(row.renewalNotices.ready,true);
 await post(n,send,'foreign',403);
 await post(n,{...send,expiresOn:day.insurance},'provider',409);
 await post(n,{action:'dispatch',providerId:pr,id:randomUUID()},'provider',400);
 const simultaneous=await Promise.all([post(n,send),post(n,send)]);assert.equal(calls,1);
 assert.ok(simultaneous.some(x=>x.notices?.tax?.outcome==='accepted'));
 row=(await post(w,list)).rows[0];assert.equal(row.renewalNotices.tax.outcome,'accepted');assert.equal(row.renewalNotices.compulsory.outcome,'accepted');assert.equal(row.renewalNotices.tax.acknowledgedAt,null);assert.equal(row.followups.tax,null);
 const inbox=(await post(n,{action:'inbox'},'owner')).events;assert.equal(inbox.length,1);assert.equal(inbox[0].types.length,2);assert.equal(inbox[0].acknowledgedAt,null);assert.deepEqual((await post(n,{action:'inbox'},'foreign')).events,[]);
 await post(n,{action:'ack',id:inbox[0].id},'foreign',403);await post(n,{action:'ack',id:inbox[0].id},'provider',403);
 const ack=await post(n,{action:'ack',id:inbox[0].id},'owner');assert.ok(ack.acknowledgedAt);assert.equal((await post(n,{action:'ack',id:inbox[0].id},'owner')).acknowledgedAt,ack.acknowledgedAt);
 row=(await post(w,list)).rows[0];assert.ok(row.renewalNotices.tax.acknowledgedAt);assert.ok(row.renewalNotices.compulsory.acknowledgedAt);assert.equal(row.renewalNotices.insurance,null);
 await post(n,send);assert.equal(calls,1);
 responseStatus=503;const separate=await post(n,{...send,documentType:'VOLUNTARY_INSURANCE',expiresOn:day.insurance});assert.equal(separate.notices.insurance.outcome,'unconfirmed');assert.equal(separate.notices.insurance.acceptedAt,null);assert.equal(calls,2);
 await post(n,{...send,documentType:'VOLUNTARY_INSURANCE',expiresOn:day.insurance});assert.equal(calls,2);
 await post(n,{action:'revoke',endpoint},'owner');assert.equal((await post(n,{action:'status',endpoint},'owner')).registered,false);
 await post('/api/partners/links',{action:'policy',linkId:row.id,categories:['BASIC']},'owner');
 row=(await post(w,list)).rows[0];assert.equal(row.renewalNotices,null);assert.deepEqual((await post(n,{action:'inbox'},'owner')).events,[]);
 await post(n,send,'provider',403);

 // New expiry must reset status; independently authorized company fleet must use the canonical owner.
 const org=randomUUID(),vehicle=randomUUID(),grant=randomUUID();
 await post('/api/fleet/workspace',{action:'register',organizationId:org,name:'M88 Company'},'owner');
 await post('/api/fleet/workspace',{action:'addVehicle',organizationId:org,vehicleId:vehicle,make:'Fixture',nickname:'M88 Company vehicle'},'owner');
 await post('/api/partners/workspace',{action:'inviteOrg',organizationId:org,providerId:pr,grantId:grant,readCategories:['BASIC','COMPLIANCE'],writeCategories:['COMPLIANCE']},'owner');
 await post('/api/partners/workspace',{action:'acceptOrg',grantId:grant},'provider');
 const expiryId=randomUUID();
 await admin.query('INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","updatedAt") SELECT $1,$2,p.id,\'ROAD_TAX\',$3::date,now() FROM scc."VehicleOwnershipPeriod" p WHERE p."vehicleId"=$2 AND p."endedAt" IS NULL',[expiryId,vehicle,day.tax]);
 await post(n,{action:'register',endpoint},'owner');
 responseStatus=201;
 const orgSend={action:'send',providerId:pr,key:'O:'+vehicle,documentType:'ROAD_TAX',expiresOn:day.tax};
 await post(n,orgSend,'foreign',403);await post(n,orgSend);assert.equal(calls,3);
 const orgInbox=(await post(n,{action:'inbox'},'owner')).events;assert.equal(orgInbox.length,1);assert.equal(orgInbox[0].vehicleName,'M88 Company vehicle');
 await post(n,{action:'ack',id:orgInbox[0].id},'owner');const orgList={...list,query:'M88 Company vehicle'};
 let orgRow=(await post(w,orgList)).rows[0];assert.ok(orgRow.renewalNotices.tax.acknowledgedAt);
 const nextId=randomUUID();
 await post(w,{action:'orgCompliance',grantId:grant,vehicleId:vehicle,details:{action:'record',requestId:nextId,type:'ROAD_TAX',expiresOn:day.insurance,supersedesId:expiryId}});
 orgRow=(await post(w,orgList)).rows[0];assert.equal(orgRow.renewalNotices.tax,null);await post(n,orgSend,'provider',409);
 await post(n,{...orgSend,expiresOn:day.insurance});assert.equal(calls,4);
 await post(w,{action:'revokeOrg',grantId:grant},'owner');assert.deepEqual((await post(n,{action:'inbox'},'owner')).events,[]);await post(n,orgSend,'provider',403);
 const audit=await admin.query('SELECT count(*)::int AS n FROM scc."AuditEvent" WHERE action=\'PROVIDER_RENEWAL_ACK\' AND "entityRef"=$1',[inbox[0].id]);assert.equal(audit.rows[0].n,1);

 const acl=await admin.query("SELECT has_table_privilege('scc_app_login','scc.\"ProviderRenewalNotice\"','SELECT') AS read,has_table_privilege('anon','scc.\"RenewalPushSubscription\"','SELECT') AS anon,has_function_privilege('scc_app_login','scc.renewal_notice_target(uuid,uuid)','EXECUTE') AS helper");
 assert.deepEqual(acl.rows[0],{read:false,anon:false,helper:false});
 console.log('PASS M88 HTTP requests='+requests+' mocked transports='+calls+'; explicit consent, concurrent dedupe, actual database acknowledgement, replay, stale/foreign/ACL/revoke, unconfirmed status');
}finally{await new Promise(resolve=>api.close(resolve));await db.close();await app.end();await admin.end();}
