import {PGlite} from '@electric-sql/pglite';
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
const db=new PGlite();
const fixture=name=>readFile(new URL(name,import.meta.url),'utf8');
const uid=n=>'20000000-0000-4000-8000-'+String(n).padStart(12,'0');
const q=n=>"'"+uid(n)+"'";
const row=(...arr)=>'('+arr.join(',')+')';
const t="now()-interval '1 hour'";
const m=(g,u,r)=>row(q(g),q(u),"'"+r+"'","'ACTIVE'",'NULL');
let checks=0;
async function basis(u,v,g,expected){
 const result=await db.query('SELECT access_basis FROM scc.b09_vehicle_drive_admission($1,$2,$3)',[u,v,g].map(uid));
 assert.deepEqual(result.rows.map(r=>r.access_basis),expected?[expected]:[],`actor ${u}, car ${v}, scope ${g}`);
 checks++;
}
try {
 await db.exec(`
 CREATE ROLE scc_migration_login; CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE scc_app_login;
 CREATE SCHEMA scc;
 CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,status text);
 CREATE TABLE scc."Garage"(id uuid PRIMARY KEY,kind text,"createdById" uuid);
 CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,"garageId" uuid,status text);
 CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid,"vehicleId" uuid,"garageId" uuid,"startedAt" timestamptz,"endedAt" timestamptz);
 CREATE TABLE scc."GarageMembership"("garageId" uuid,"userId" uuid,role text,status text,"revokedAt" timestamptz);
 CREATE TABLE scc."FleetOrganization"("garageId" uuid,status text);
 CREATE TABLE scc."FleetMembership"(id uuid,"garageId" uuid,"userId" uuid,role text,status text,"revokedAt" timestamptz);
 CREATE TABLE scc."FleetVehicleUse"(id uuid,"garageId" uuid,"vehicleId" uuid,"periodId" uuid,"ownerUserId" uuid,"startsAt" timestamptz,"endsAt" timestamptz,"revokedAt" timestamptz);
 CREATE TABLE scc."FleetDriverAssignment"("membershipId" uuid,"garageId" uuid,"userId" uuid,"vehicleId" uuid,"periodId" uuid,"fleetUseId" uuid,"startsAt" timestamptz,"endsAt" timestamptz,"revokedAt" timestamptz);
 `); 
 const mixedMigration=await fixture('../../prisma/migrations/20261214_m29_a17_mixed_use/migration.sql');
 const currentUse=mixedMigration.match(/CREATE FUNCTION scc\.a17_use_current\b[\s\S]*?\$use\$;/)?.[0];
 assert.ok(currentUse, 'A17 shared-use helper must be present in the migration');
 await db.exec(currentUse);
 await db.exec(await fixture('vehicle-drive-admission-candidate.sql'));
 await db.exec(`
 INSERT INTO scc."AppUser" VALUES ${[1,2,3,4,5,6,7,8].map(i=>row(q(i),"'ACTIVE'")).join(',')};
 INSERT INTO scc."Garage" VALUES ${row(q(10),"'PERSONAL'",q(1))},${row(q(11),"'ORGANIZATION'",q(2))},${row(q(12),"'ORGANIZATION'",q(8))};
 INSERT INTO scc."Vehicle" VALUES ${row(q(20),q(10),"'ACTIVE'")},${row(q(21),q(11),"'ACTIVE'")};
 INSERT INTO scc."VehicleOwnershipPeriod" VALUES ${row(q(30),q(20),q(10),t,'NULL')},${row(q(31),q(21),q(11),t,'NULL')};
 INSERT INTO scc."GarageMembership" VALUES ${m(10,1,'OWNER')},${m(10,7,'EDITOR')};
 INSERT INTO scc."FleetOrganization" VALUES ${row(q(11),"'ACTIVE'")},${row(q(12),"'ACTIVE'")};
 INSERT INTO scc."FleetMembership" VALUES ${[[41,11,2,'OWNER'],[42,11,3,'DRIVER'],[43,11,4,'DRIVER'],[44,11,5,'FLEET_MANAGER'],[45,11,6,'FINANCE'],[46,12,8,'OWNER']].map(([i,...o])=>'('+q(i)+','+m(...o).slice(1)).join(',')};
 INSERT INTO scc."FleetVehicleUse" VALUES ${row(q(50),q(11),q(20),q(30),q(1),t,'NULL','NULL')};
 INSERT INTO scc."FleetDriverAssignment" VALUES
 ${row(q(42),q(11),q(3),q(20),q(30),q(50),t,'NULL','NULL')},
 ${row(q(43),q(11),q(4),q(20),q(30),q(50),t,'NULL','NULL')},
 ${row(q(43),q(11),q(4),q(21),q(31),'NULL',t,'NULL','NULL')};
 `);
 await basis(1,20,10,'VEHICLE_OWNER'); await basis(7,20,10,null); await basis(3,20,10,null);
 await basis(2,21,11,'COMPANY_OWNER'); await basis(2,20,11,'COMPANY_OWNER'); await basis(1,20,11,null);
 await basis(3,20,11,'ASSIGNED_DRIVER'); await basis(4,20,11,'ASSIGNED_DRIVER');
 await basis(3,21,11,null); await basis(4,21,11,'ASSIGNED_DRIVER');
 await basis(5,20,11,null); await basis(6,20,11,null); await basis(8,20,12,null);
 await db.exec(`UPDATE scc."FleetDriverAssignment" SET "endsAt"=now()-interval '1 minute' WHERE "membershipId"=${q(42)}`);
 await basis(3,20,11,null); await basis(4,20,11,'ASSIGNED_DRIVER');
 await db.exec(`UPDATE scc."FleetMembership" SET "revokedAt"=now() WHERE id=${q(43)}`);
 await basis(4,20,11,null); await basis(4,21,11,null);
 await db.exec(`UPDATE scc."FleetVehicleUse" SET "revokedAt"=now()`);
 await basis(2,20,11,null); await basis(1,20,10,'VEHICLE_OWNER');
 await db.exec(`UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=now() WHERE id=${q(30)}`);
 await basis(1,20,10,null);
 console.log(`B09_VEHICLE_RIGHTS_REVIEW_PASS ${checks}/${checks}`);
} finally { await db.close(); }
