import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_M87_FIXTURE_URL;
assert.equal(url,'postgresql://scc_app_login@127.0.0.1:5785/scc_m87q');
const admin=new pg.Pool({connectionString:'postgresql://scc@127.0.0.1:5785/scc_m87q'});
const identities=Object.fromEntries(['provider','owner','foreign'].map(k=>[k,{kind:'verified',subject:randomUUID(),sessionId:randomUUID(),providers:[k==='owner'?'custom:line':'google']}]));
const db=createDatabase({DATABASE_URL:url});
const api=createApi(db,'isolated-m87',{verify:async h=>identities[h?.replace('Bearer fixture-','')]??{kind:'unauthorized'},config:()=>null});
let count=0;
try{
 const proof=await admin.query("SELECT current_database() name,inet_server_port() port,inet_server_addr()::text addr");
 assert.equal(proof.rows[0].name,'scc_m87q');assert.equal(proof.rows[0].port,5785);assert.equal(proof.rows[0].addr,'127.0.0.1/32');
 for(const x of Object.values(identities)){await admin.query('INSERT INTO auth.users(id) VALUES($1)',[x.subject]);await admin.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[x.sessionId,x.subject]);assert.ok((await db.establishIdentity(x.subject,x.sessionId)).accountId);}
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+api.address().port;
 async function post(path,body,who='provider',expected=200){const r=await fetch(base+path,{method:'POST',headers:{Authorization:'Bearer fixture-'+who,'Content-Type':'application/json'},body:JSON.stringify(body)});count++;assert.equal(r.status,expected,JSON.stringify({action:body.action,who,status:r.status}));return r.json();}
 const pr=randomUUID(),i=randomUUID(),w='/api/partners/workspace',a='/api/partners/intake';
 await post(w,{action:'register',providerId:pr,name:'M87 HTTP Provider'});
 await post(a,{action:'draft',providerId:pr,intakeId:i,vehicleName:'M87 HTTP vehicle',ownerName:'Private fixture',taxExpiresOn:'2027-02-01',compulsoryExpiresOn:'2027-02-01'});
 const issue={action:'ownerLinkIssue',intakeId:i};
 await post(a,issue,'foreign',403);let r=await post(a,issue);const first=r.token;assert.match(first,/^[0-9a-f]{64}$/);
 r=await post(a,{action:'ownerLinkStatus',intakeId:i});assert.equal(r.open,true);assert.ok(!('token'in r));
 r=await post(w,{action:'customerRows',providerId:pr,due:'ALL',pageSize:50});assert.equal(r.rows[0].state,'INVITED');
 r=await post(a,issue);const token=r.token;assert.notEqual(token,first);
 const preview={action:'ownerLinkPreview',token};
 await post(a,preview,'missing',401);await post(a,{...preview,token:first},'owner',403);await post(a,preview,'provider',403);
 r=await post(a,preview,'owner');assert.equal(r.state,'OPEN');assert.equal(r.vehicleName,'M87 HTTP vehicle');assert.ok(!('ownerName'in r));assert.ok(!('accountCode'in r));assert.ok(!('companyVehicles'in r));
 const claim={action:'ownerLinkClaim',token,newVehicle:true,importDates:true,categories:['BASIC','COMPLIANCE'],ownerNameConsent:true};
 await post(a,{...claim,companyId:randomUUID(),periodId:randomUUID(),newVehicle:false,vehicleId:randomUUID()},'owner',403);
 await post(a,{...claim,categories:null},'owner',400);
 assert.equal((await post(a,claim,'owner')).state,'CLAIMED');
 assert.equal((await post(a,claim,'owner')).state,'CLAIMED');await post(a,claim,'foreign',403);
 r=await post(w,{action:'customerRows',providerId:pr,due:'ALL',pageSize:50});assert.equal(r.rows.length,1);assert.equal(r.rows[0].kind,'LINK');
 assert.equal((await admin.query('SELECT count(*)::int n FROM scc."Vehicle" WHERE id=$1',[i])).rows[0].n,1);
 console.log('PASS M87 actual HTTP requests='+count+' verified sessions, preview, rotate, gate, one-use claim, canonical vehicle');
}finally{await new Promise(resolve=>api.close(resolve));await db.close();await admin.end();}
