import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import pg from 'pg';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_M85_FIXTURE_URL;
assert.equal(url,'postgresql://scc_app_login@127.0.0.1:5785/scc');
const admin=new pg.Pool({connectionString:'postgresql://scc@127.0.0.1:5785/scc'});
const identities=Object.fromEntries(['owner','provider','manager','finance','driver','foreign'].map(k=>[k,{kind:'verified',subject:randomUUID(),sessionId:randomUUID(),providers:['google']}]));
const db=createDatabase({DATABASE_URL:url});
const api=createApi(db,'isolated-m85',{verify:async h=>identities[h?.replace('Bearer fixture-','')]??{kind:'unauthorized'},config:()=>null});
try{
 const proof=await admin.query("SELECT current_database() name,inet_server_port() port,inet_server_addr()::text addr");
 assert.equal(proof.rows[0].name,'scc');assert.equal(proof.rows[0].port,5785);assert.equal(proof.rows[0].addr,'127.0.0.1/32');
 await admin.query('ALTER ROLE scc_app_login LOGIN');
 const accounts={};
 for(const [k,x] of Object.entries(identities)){await admin.query('INSERT INTO auth.users(id) VALUES($1)',[x.subject]);await admin.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[x.sessionId,x.subject]);accounts[k]=(await db.establishIdentity(x.subject,x.sessionId)).accountId;assert.ok(accounts[k]);}
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+api.address().port;
 let checks=0;
 const post=async(path,body,actor='owner',expected=200)=>{const r=await fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',...(actor?{Authorization:'Bearer fixture-'+actor}:{})},body:JSON.stringify(body)});const j=await r.json();assert.equal(r.status,expected,JSON.stringify({actor,body,actual:j}));checks++;return j;};
 const org=randomUUID(),vehicle=randomUUID(),otherOrg=randomUUID(),providerId=randomUUID(),personal=randomUUID(),link=randomUUID();
 const f=(body,actor='owner',status=200)=>post('/api/fleet/workspace',body,actor,status);
 const partner=(body,actor='provider',status=200)=>post('/api/partners/workspace',body,actor,status);
 await f({action:'register',organizationId:org,name:'M85 fixture'});
 await f({action:'register',organizationId:otherOrg,name:'Other fixture'},'foreign');
 await f({action:'addVehicle',organizationId:org,vehicleId:vehicle,make:'Original',model:'Truck',nickname:'Before'});
 for(const [actor,role] of [['manager','FLEET_MANAGER'],['finance','FINANCE'],['driver','DRIVER']]){
  const invitationId=randomUUID();await f({action:'invite',organizationId:org,recipientCode:accounts[actor],invitationId,role});await f({action:'accept',organizationId:org,invitationId},actor);
 }
 const periodId=(await f({action:'vehicles',organizationId:org})).vehicles.find(x=>x.id===vehicle).periodId;
 const read={action:'companyVehicleDetails',organizationId:org,vehicleId:vehicle,periodId};
 const mkId=randomUUID(),mdId=randomUUID();
 await admin.query('INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt") VALUES($1,$2,$3,$4,now())',[mkId,'m85-'+mkId,'M85 Catalog Make','ACTIVE']);
 await admin.query('INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt") VALUES($1,$2,$3,$4,$5,now())',[mdId,mkId,'m85-'+mdId,'M85 Catalog Model','ACTIVE']);
 const profile=await f(read);assert.equal(profile.vehicle.nickname,'Before');assert.ok(Array.isArray(profile.catalog.makes));
 const details={nickname:'After',make:'Corrected',model:'Truck 2',variant:'Test',engine:'Diesel',transmission:'Manual',drivetrain:'2WD',vehicleType:'PICKUP',modelYear:2020,makeId:null,modelId:null,variantId:null};
 const update={...read,action:'editCompanyVehicleDetails',version:profile.vehicle.version,details};
 await f(read,null,401);
 for(const actor of ['provider','manager','finance','driver','foreign']){await f(read,actor,403);await f(update,actor,403);}
 await f({...read,organizationId:otherOrg},'foreign',403);
 await f({...update,periodId:randomUUID()},'owner',403);
 await f({...update,details:{...details,garageId:org}},'owner',400);
 await f({...update,details:{...details,modelYear:1500}},'owner',400);
 await f({...update,details:{nickname:'partial'}},'owner',400);
 const r=await f(update);assert.equal(r.vehicle.nickname,'After');assert.equal(r.vehicle.periodId,periodId);assert.equal(r.vehicle.modelYear,2020);
 await f(update,'owner',409);
 assert.equal((await f({action:'vehicles',organizationId:org})).vehicles.find(x=>x.id===vehicle).nickname,'After');
 await partner({action:'register',providerId,name:'Provider fixture',providerKind:'INSPECTION_STATION'});
 const grantId=randomUUID();await partner({action:'inviteOrg',organizationId:org,providerId,grantId,readCategories:['BASIC','COMPLIANCE'],writeCategories:['COMPLIANCE']},'owner');await partner({action:'acceptOrg',grantId});
 assert.equal((await partner({action:'customerRows',providerId,due:'ALL'})).rows.find(x=>x.vehicleId===vehicle)?.vehicleName,'After');
 await f({...update,version:r.vehicle.version},'provider',403);
 const created=await post('/api/garage/vehicles/create',{vehicleId:personal,details:{nickname:'Personal linked'}});
 const personalPeriod=created.vehicles.find(x=>x.id===personal).periodId;
 await f({action:'linkVehicle',organizationId:org,vehicleId:personal,periodId:personalPeriod,linkId:link,confirmed:true});
 await f({...read,vehicleId:personal,periodId:personalPeriod},'owner',403);
 await post('/api/garage/vehicles/edit',{vehicleId:personal,details:{nickname:'Personal through original route'}});
 assert.equal((await f({action:'vehicles',organizationId:org})).vehicles.find(x=>x.id===personal).nickname,'Personal through original route');
 const mk=profile.catalog.makes.find(m=>m.id===mkId),md=profile.catalog.models.find(m=>m.id===mdId);assert.ok(mk&&md);
 const docId=randomUUID();await partner({action:'orgCompliance',grantId,vehicleId:vehicle,details:{action:'record',requestId:docId,type:'ROAD_TAX',expiresOn:new Date(Date.now()+365*86400000).toISOString().slice(0,10)}});
 {const cat=await f({...update,version:r.vehicle.version,details:{...details,nickname:'',make:'',model:'',makeId:mk.id,modelId:md.id,variant:'',engine:'',transmission:'',drivetrain:''}});const list=(await f({action:'vehicles',organizationId:org})).vehicles.find(x=>x.id===vehicle);assert.equal(list.make,mk.name);assert.equal(list.model,md.name);assert.equal(cat.vehicle.periodId,periodId);assert.match((await partner({action:'customerRows',providerId,due:'ALL'})).rows.find(x=>x.vehicleId===vehicle).vehicleName,/M85 Catalog Make M85 Catalog Model/);}
 const doc=await admin.query('SELECT count(*)::int n FROM scc."VehicleDocumentExpiry" WHERE id=$1 AND "providerOrganizationGrantId"=$2',[docId,grantId]);assert.equal(doc.rows[0].n,1);
 const actual=await admin.query('SELECT count(*)::int n FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=$1 AND id=$2 AND "endedAt" IS NULL',[vehicle,periodId]);assert.equal(actual.rows[0].n,1);
 const grant=await admin.query('SELECT count(*)::int n FROM scc."ProviderOrganizationGrant" WHERE id=$1',[grantId]);assert.equal(grant.rows[0].n,1);
 const acl=await admin.query("SELECT has_function_privilege('anon','scc.a17_company_vehicle_details(uuid,uuid,jsonb)','EXECUTE') anon,has_function_privilege('authenticated','scc.a17_company_vehicle_details(uuid,uuid,jsonb)','EXECUTE') authenticated,has_function_privilege('scc_app_login','scc.a17_company_vehicle_details(uuid,uuid,jsonb)','EXECUTE') app");assert.deepEqual(acl.rows[0],{anon:false,authenticated:false,app:true});
 console.log('PASS M85 actual isolated HTTP/PostgreSQL',checks,'requests; owner updates, invalid/stale/foreign/role/linked denial, canonical provider view, catalog labels, original personal edit and same period, ACL');
}finally{if(api.listening)await new Promise(resolve=>api.close(resolve));await db.close();await admin.end();}
