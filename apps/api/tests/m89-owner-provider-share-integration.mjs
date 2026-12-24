import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_M89_FIXTURE_URL;
assert.equal(url,'postgresql://scc_app_login@127.0.0.1:5788/scc_m89_owner_share2');
const admin=new pg.Pool({connectionString:'postgresql://scc@127.0.0.1:5788/scc_m89_owner_share2'});
const names=['owner','a','b','c','foreign'];
const identities=Object.fromEntries(names.map(x=>[x,{kind:'verified',subject:randomUUID(),sessionId:randomUUID(),providers:['google']}]));
const db=createDatabase({DATABASE_URL:url});
const api=createApi(db,'isolated-m89',{verify:async h=>identities[h?.replace('Bearer fixture-','')]??{kind:'unauthorized'},config:()=>null});
let requests=0;
try{
 const q=await admin.query("SELECT current_database() name,inet_server_port() port,inet_server_addr()::text addr,to_regclass('scc.\"OwnerProviderShareLink\"') AS m89");
 assert.equal(q.rows[0].name,'scc_m89_owner_share2');assert.equal(q.rows[0].port,5788);assert.equal(q.rows[0].addr,'127.0.0.1/32');assert.ok(q.rows[0].m89);
 for(const x of Object.values(identities)){await admin.query('INSERT INTO auth.users(id) VALUES($1)',[x.subject]);await admin.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[x.sessionId,x.subject]);assert.equal((await db.establishIdentity(x.subject,x.sessionId)).status,'active');}
 const owner=(await db.establishIdentity(identities.owner.subject,identities.owner.sessionId)).accountId;
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+api.address().port;
 const w='/api/partners/workspace',i='/api/partners/intake',l='/api/partners/links';
 async function post(path,body,who,expected=200){const res=await fetch(base+path,{method:'POST',headers:{Authorization:'Bearer fixture-'+who,'Content-Type':'application/json'},body:JSON.stringify(body)});requests++;const j=await res.json();assert.ok((Array.isArray(expected)?expected:[expected]).includes(res.status),JSON.stringify({action:body.action,who,status:res.status,j}));return {code:res.status,...j};}
 const ids={a:randomUUID(),b:randomUUID(),c:randomUUID()};
 for(const a of ['a','b','c'])await post(w,{action:'register',providerId:ids[a],name:'M89 fixture '+a},a);
 async function makeVehicle(name){
 const iid=randomUUID();await post(i,{action:'draft',providerId:ids.a,intakeId:iid,vehicleName:name,ownerName:'Fixture'},'a');
 await post(i,{action:'invite',intakeId:iid,recipientCode:owner},'a');
 await post(i,{action:'claim',intakeId:iid,newVehicle:true,importDates:true,categories:['BASIC','COMPLIANCE']},'owner');
 const z=await admin.query('SELECT l."vehicleId" FROM scc."ProviderVehicleIntake" x JOIN scc."ProviderVehicleLink" l ON l.id=x."linkId" WHERE x.id=$1',[iid]);assert.ok(z.rows[0]);return z.rows[0].vehicleId;
 }
 const vehicleId=await makeVehicle('M89 vehicle one');
 const issue=()=>post(l,{action:'providerShareIssue',vehicleId},'owner');
 const preview=(token,who)=>post(l,{action:'providerSharePreview',token},who);
 await post(l,{action:'providerShareIssue',vehicleId},'foreign',403);
 await post(l,{action:'providerShareIssue',vehicleId},'anonymous',401);
 assert.equal((await post(l,{action:'providerShareStatus',vehicleId},'owner')).open,false);
 let {token}=await issue();assert.match(token,/^[0-9a-f]{64}$/);const old=token;
 const open=await preview(token,'b');assert.equal(open.state,'OPEN');assert.deepEqual(open.providers,[{id:ids.b,name:'M89 fixture b'}]);assert.ok(!('vehicleId' in open)&&!('ownerName' in open));
 assert.deepEqual((await preview(token,'foreign')).providers,[]);
 await post(l,{action:'providerShareClaim',token,providerId:ids.b},'foreign',403);
 await post(l,{action:'providerShareClaim',token,providerId:ids.b},'owner',403);
 await post(l,{action:'providerShareClaim',token,providerId:ids.c},'b',403);
 await post(l,{action:'providerShareClaim',token,providerId:ids.b,categories:['FUEL']},'b',400);
 token=(await issue()).token;await post(l,{action:'providerSharePreview',token:old},'b',403);
 await post(l,{action:'providerShareRevoke',vehicleId},'foreign',403);
 await post(l,{action:'providerShareRevoke',vehicleId},'owner');
 await post(l,{action:'providerSharePreview',token},'b',403);
 token=(await issue()).token;
 const concurrent=await Promise.all([post(l,{action:'providerShareClaim',token,providerId:ids.b},'b',[200,403]),post(l,{action:'providerShareClaim',token,providerId:ids.c},'c',[200,403])]);
 assert.deepEqual(concurrent.map(x=>x.code).sort(),[200,403]);
 const winner=concurrent[0].code===200?'b':'c',loser=winner==='b'?'c':'b',pid=ids[winner];
 assert.equal((await post(l,{action:'providerShareClaim',token,providerId:pid},winner)).state,'CLAIMED');
 await post(l,{action:'providerSharePreview',token},loser,403);
 const links=(await post(l,{action:'list',vehicleId},'owner')).links;const active=links.find(x=>x.providerId===pid);assert.equal(active.state,'ACTIVE');assert.deepEqual(active.categories,['BASIC','COMPLIANCE']);assert.deepEqual(active.writeCategories,[]);
 const rw=await post(w,{action:'customerRows',providerId:pid,due:'ALL',pageSize:50},winner);assert.ok(rw.rows.some(x=>x.key==='L:'+active.id));
 await post(l,{action:'policy',linkId:active.id,categories:['BASIC'],ownerNameConsent:false},'owner');
 token=(await issue()).token;await post(l,{action:'providerShareClaim',token,providerId:pid},winner);
 const after=(await post(l,{action:'list',vehicleId},'owner')).links.find(x=>x.id===active.id);assert.deepEqual(after.categories,['BASIC']);assert.equal(after.ownerNameConsent,false);
 await post(l,{action:'revoke',linkId:active.id},'owner');await post(l,{action:'providerShareClaim',token,providerId:pid},winner,403);
 token=(await issue()).token;await admin.query('UPDATE scc."OwnerProviderShareLink" SET "issuedAt"=now()-interval \'3 days\',"expiresAt"=now()-interval \'1 day\' WHERE "vehicleId"=$1',[vehicleId]);await post(l,{action:'providerShareClaim',token,providerId:pid},winner,403);
 const org=randomUUID(),cv=randomUUID();
 await post('/api/fleet/workspace',{action:'register',organizationId:org,name:'M89 Company'},'owner');
 await post('/api/fleet/workspace',{action:'addVehicle',organizationId:org,vehicleId:cv,make:'Fixture',nickname:'M89 Company Vehicle'},'owner');
 const companyToken=(await post(l,{action:'providerShareIssue',vehicleId:cv},'owner')).token;
 await post(l,{action:'providerShareClaim',token:companyToken,providerId:ids.b},'b');
 const companyLinks=(await post(l,{action:'list',vehicleId:cv},'owner')).links;assert.equal(companyLinks.length,1);assert.equal(companyLinks[0].state,'ACTIVE');
 assert.equal((await post(w,{action:'customerRows',providerId:ids.b,due:'ALL',query:'M89 Company Vehicle',pageSize:50},'b')).rows.length,1);
 const pendingId=randomUUID();await post(l,{action:'invite',vehicleId:cv,providerId:ids.c,linkId:pendingId,categories:['BASIC'],ownerNameConsent:false},'owner');
 let pendingToken=(await post(l,{action:'providerShareIssue',vehicleId:cv},'owner')).token;await post(l,{action:'providerShareClaim',token:pendingToken,providerId:ids.c},'c',409);
 const pending=(await post(l,{action:'list',vehicleId:cv},'owner')).links.find(x=>x.id===pendingId);assert.equal(pending.state,'PENDING');assert.deepEqual(pending.categories,['BASIC']);
 await post(l,{action:'revoke',linkId:pendingId},'owner');
 // Simulate a closed ownership period in the isolated fixture, never an actual source row.
 await admin.query('UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=now() WHERE "vehicleId"=$1 AND "endedAt" IS NULL',[cv]);
 await post(l,{action:'providerShareClaim',token:pendingToken,providerId:ids.c},'c',403);
 const acl=await admin.query("SELECT relrowsecurity,relforcerowsecurity,pg_get_userbyid(relowner) owner,has_table_privilege('scc_app_login',oid,'SELECT') can_read FROM pg_class WHERE oid='scc.\"OwnerProviderShareLink\"'::regclass");assert.deepEqual(acl.rows[0],{relrowsecurity:true,relforcerowsecurity:true,owner:'scc_migration_login',can_read:false});
 const audits=await admin.query("SELECT count(*)::int n FROM scc.\"AuditEvent\" WHERE action='OWNER_PROVIDER_SHARE_CLAIM' AND \"entityRef\"=$1",[active.id]);assert.equal(audits.rows[0].n,2);
 console.log('M89_ISOLATED_HTTP_PASS requests='+requests+' concurrent_single_claim=true scope_preserved=true revoked_and_expired_denied=true RLS=true');
}finally{await new Promise(resolve=>api.close(resolve));await db.close();await admin.end();}
