// Disposable synthetic database. Uses the actual A16 candidate and the actual
// A17 admission helper; canonical write handlers are represented by strict fixture
// writers, so this is not a full migration-baseline or DEV qualification.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';

const db=new PGlite();
const u=n=>String(n).padStart(8,'0')+'-0000-4000-8000-000000000000';
const quoted=n=>"'"+u(n)+"'";
const fleetOwner=u(1),otherOwner=u(2),provider=u(3),manager=u(4),otherMember=u(5);
const actorSubject=n=>u(n+30), session=n=>u(n+40);
const setup=`
 CREATE SCHEMA scc; CREATE SCHEMA scc_auth_private;
 CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid,status text);
 CREATE TABLE scc."Garage"(id uuid PRIMARY KEY,kind text,"createdById" uuid);
 CREATE TABLE scc."GarageMembership"("garageId" uuid,"userId" uuid,role text,status text,"revokedAt" timestamptz);
 CREATE TABLE scc."FleetOrganization"(id uuid PRIMARY KEY,"garageId" uuid,"displayName" text,status text);
 CREATE TABLE scc."FleetMembership"("garageId" uuid,"userId" uuid,role text,status text,"revokedAt" timestamptz);
 CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,"garageId" uuid,status text,nickname text,"enteredMake" text,"enteredModel" text);
 CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid PRIMARY KEY,"vehicleId" uuid,"garageId" uuid,"startedAt" timestamptz,"endedAt" timestamptz);
 CREATE TABLE scc."ServiceProvider"(id uuid PRIMARY KEY,"organizationGarageId" uuid,name text,status text,"verificationStatus" text);
 CREATE TABLE scc."ServiceLocation"(id uuid PRIMARY KEY,"providerId" uuid,status text);
 CREATE TYPE scc."ProviderReadCategory" AS ENUM ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE');
 CREATE TYPE scc."MembershipStatus" AS ENUM ('PENDING','ACTIVE','REVOKED');
 CREATE TYPE scc."VehicleComplianceType" AS ENUM ('VOLUNTARY_INSURANCE','COMPULSORY_INSURANCE','ROAD_TAX');
 CREATE TABLE scc."ProviderVehicleLink"(id uuid PRIMARY KEY,"providerId" uuid,"vehicleId" uuid,"periodId" uuid,"invitedById" uuid,status scc."MembershipStatus","ownerApprovedAt" timestamptz,"providerAcceptedAt" timestamptz,"expiresAt" timestamptz,"readCategories" scc."ProviderReadCategory"[],"customRead" boolean,"customerGroup" text,"updatedAt" timestamptz,"revokedAt" timestamptz);
 CREATE TABLE scc."ProviderVehicleIntake"(id uuid PRIMARY KEY,"providerId" uuid,"createdById" uuid,"recipientId" uuid,make text,model text,"modelYear" int,"customerGroup" text,"insuranceExpiresOn" date,"compulsoryExpiresOn" date,"taxExpiresOn" date,"serviceProposals" jsonb default '[]',state text DEFAULT 'DRAFT',"createdAt" timestamptz default now(),"updatedAt" timestamptz,"expiresAt" timestamptz,"claimedAt" timestamptz,"linkId" uuid);
 CREATE TABLE scc."VehicleDocumentExpiry"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,type scc."VehicleComplianceType","expiresOn" date,status text,"supersedesId" uuid,"providerLinkId" uuid);
 CREATE TABLE scc."ServiceRecord"(id uuid PRIMARY KEY,"vehicleId" uuid,"periodId" uuid,"performedAt" timestamptz,"workType" text,status text,"providerLocationId" uuid);
 CREATE TABLE scc."AuditEvent"(id uuid PRIMARY KEY,"actorId" uuid,action text,"entityType" text,"entityRef" text,"occurredAt" timestamptz,"updatedAt" timestamptz,"safeMetadata" jsonb);
 CREATE FUNCTION scc_auth_private.is_live_session(a uuid,b uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT (substring(a::text,1,8)::int+10)=substring(b::text,1,8)::int $$;
 CREATE FUNCTION scc.personal_maintenance(a uuid,b uuid,v uuid,p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
 BEGIN
  INSERT INTO scc."VehicleDocumentExpiry" SELECT (p->>'requestId')::uuid,v,op.id,(p->>'type')::scc."VehicleComplianceType",(p->>'expiresOn')::date,'ACTIVE',NULL,NULL
  FROM scc."VehicleOwnershipPeriod" op WHERE op."vehicleId"=v AND op."endedAt" IS NULL;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  RETURN '{"status":"ready"}';
 END $$;
 CREATE FUNCTION scc.personal_services(a uuid,b uuid,v uuid,p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
 BEGIN
  INSERT INTO scc."ServiceRecord" SELECT (p->>'requestId')::uuid,v,op.id,(p->>'performedAt')::timestamptz,p->>'workType','ACTIVE',NULL
  FROM scc."VehicleOwnershipPeriod" op WHERE op."vehicleId"=v AND op."endedAt" IS NULL;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  RETURN '{"status":"ready"}';
 END $$;
 INSERT INTO scc."AppUser" VALUES
 ${[1,2,3,4,5].map(n=>`('${u(n)}','${actorSubject(n)}','ACTIVE')`).join(',')};
 INSERT INTO scc."Garage" VALUES
 (${quoted(11)},'ORGANIZATION','${fleetOwner}'),(${quoted(12)},'ORGANIZATION','${otherOwner}'),(${quoted(13)},'ORGANIZATION','${provider}'),(${quoted(14)},'PERSONAL','${fleetOwner}');
 INSERT INTO scc."GarageMembership" VALUES (${quoted(13)},'${provider}','OWNER','ACTIVE',NULL),(${quoted(14)},'${fleetOwner}','OWNER','ACTIVE',NULL);
 INSERT INTO scc."FleetOrganization" VALUES (${quoted(21)},${quoted(11)},'บริษัทหนึ่ง','ACTIVE'),(${quoted(22)},${quoted(12)},'บริษัทสอง','ACTIVE');
 INSERT INTO scc."FleetMembership" VALUES
 (${quoted(11)},'${fleetOwner}','OWNER','ACTIVE',NULL),(${quoted(12)},'${otherOwner}','OWNER','ACTIVE',NULL),
 (${quoted(11)},'${manager}','FLEET_MANAGER','ACTIVE',NULL),(${quoted(11)},'${otherMember}','DRIVER','ACTIVE',NULL);
 INSERT INTO scc."Vehicle" VALUES
 (${quoted(61)},${quoted(11)},'ACTIVE','รถจริงคันเดิม','Toyota','Hilux'),
 (${quoted(62)},${quoted(12)},'ACTIVE',NULL,'Isuzu','D-Max'),
 (${quoted(63)},${quoted(14)},'ACTIVE','รถส่วนตัว','Mitsubishi','Triton'),
 (${quoted(64)},${quoted(11)},'ARCHIVED','เก็บเข้าคลัง','Isuzu','D-Max');
 INSERT INTO scc."VehicleOwnershipPeriod" VALUES
 (${quoted(71)},${quoted(61)},${quoted(11)},now()-interval '1 year',NULL),
 (${quoted(72)},${quoted(62)},${quoted(12)},now()-interval '1 year',NULL),
 (${quoted(73)},${quoted(63)},${quoted(14)},now()-interval '1 year',NULL),
 (${quoted(74)},${quoted(64)},${quoted(11)},now()-interval '1 year',NULL);
 INSERT INTO scc."ServiceProvider" VALUES (${quoted(81)},${quoted(13)},'สถานบริการตัวอย่าง','ACTIVE','VERIFIED');
 INSERT INTO scc."ServiceLocation" VALUES (${quoted(82)},${quoted(81)},'ACTIVE');
 INSERT INTO scc."ProviderVehicleIntake"(id,"providerId","createdById","recipientId",make,"customerGroup","insuranceExpiresOn","serviceProposals",state,"updatedAt","expiresAt") VALUES
 (${quoted(91)},${quoted(81)},'${provider}','${fleetOwner}','Toyota','บริษัทหนึ่ง','2027-07-01','[{"id":"${u(100)}","performedAt":"2026-11-01T10:30:00.000Z","workType":"Oil","part":"Filter","createdById":"${provider}"}]','INVITED',now(),now()+interval '1 day'),
 (${quoted(92)},${quoted(81)},'${provider}','${manager}','Toyota','บริษัทหนึ่ง',NULL,'[]','INVITED',now(),now()+interval '1 day'),
 (${quoted(93)},${quoted(81)},'${provider}','${fleetOwner}','Toyota','บริษัทหนึ่ง','2028-02-01','[]','INVITED',now(),now()+interval '1 day'),
 (${quoted(94)},${quoted(81)},'${provider}','${fleetOwner}','Toyota','บริษัทหนึ่ง',NULL,'[]','INVITED',now(),now()-interval '1 minute'),
 (${quoted(95)},${quoted(81)},'${provider}','${fleetOwner}','Mitsubishi','ลูกค้าบุคคล',NULL,'[]','INVITED',now(),now()+interval '1 day');
 INSERT INTO scc."ServiceRecord" VALUES (${quoted(101)},${quoted(61)},${quoted(71)},now()-interval '2 days','Existing record','ACTIVE',NULL);
`;
const call=async (actor,payload,sid=session(actor))=>(await db.query('SELECT scc.a16_intake($1,$2,$3::jsonb) AS r',[actorSubject(actor),sid,JSON.stringify(payload)])).rows[0].r;
const claim={action:'claim',intakeId:u(91),newVehicle:false,vehicleId:u(61),periodId:u(71),companyId:u(21),importDates:true,importServices:true,categories:['BASIC','COMPLIANCE']};
try{
 await db.exec(setup);
 const phase1=await readFile(new URL('../../prisma/migrations/20261213_zzz_fleet_workspace/migration.sql',import.meta.url),'utf8');
 const ownership=phase1.match(/CREATE FUNCTION scc\.a17_vehicle_owner_admission\([\s\S]*?END \$owner\$;/)?.[0];
 assert.ok(ownership,'A17 owner helper not found');
 await db.exec(ownership);
 await db.exec(await readFile(new URL('./company-intake-candidate.sql',import.meta.url),'utf8'));
 assert.equal((await call(1,{action:'inbox'},session(2))).status,'denied');
 let inbox=await call(1,{action:'inbox'});
 assert.equal(inbox.status,'ready');
 assert.deepEqual(inbox.companyVehicles,[{id:u(61),companyId:u(21),companyName:'บริษัทหนึ่ง',periodId:u(71),title:'รถจริงคันเดิม'}]);
 assert.equal(inbox.companyVehiclesHasMore,false);
 assert.deepEqual((await call(4,{action:'inbox'})).companyVehicles,[]);
 assert.deepEqual((await call(2,{action:'inbox'})).companyVehicles,[]);
 for(const [actor,partial,expected] of [
  [2,{},'denied'],[4,{intakeId:u(92)},'denied'],[5,{},'denied'],[1,{vehicleId:u(62),periodId:u(72),companyId:u(22)},'denied'],
  [1,{vehicleId:u(63),periodId:u(73)},'denied'],[1,{periodId:u(72)},'denied'],[1,{vehicleId:u(64),periodId:u(74)},'denied'],
  [1,{categories:null},'invalid'],[1,{categories:['BASIC','FUEL']},'invalid'],
  [1,{newVehicle:true,vehicleId:null},'invalid'],[1,{intakeId:u(94)},'conflict']
 ]) assert.equal((await call(actor,{...claim,...partial})).status,expected,JSON.stringify(partial));
 assert.equal((await db.query('SELECT count(*)::int n FROM scc."ProviderVehicleLink"')).rows[0].n,0);
 const admitted=await call(1,claim);
 assert.equal(admitted.status,'ready');
 assert.equal(admitted.vehicleId,u(61));
 assert.equal((await call(1,claim)).status,'ready');
 assert.equal((await call(1,{...claim,intakeId:u(93),categories:['SERVICE']})).status,'conflict','conflicting expiry must not replace link or evidence');
 assert.equal((await call(1,{...claim,intakeId:u(93),importDates:false,importServices:false,categories:['SERVICE']})).status,'ready');
 const links=(await db.query('SELECT "vehicleId" AS vehicle,"periodId" AS period,"readCategories"::text AS read,"customerGroup" AS customer FROM scc."ProviderVehicleLink"')).rows;
 assert.deepEqual(links,[{vehicle:u(61),period:u(71),read:'{BASIC,COMPLIANCE}',customer:'บริษัทหนึ่ง'}]);
 const history=await db.query('SELECT "vehicleId" AS vehicle,"periodId" AS period,"workType" AS work FROM scc."ServiceRecord" ORDER BY "workType"');
 assert.deepEqual(history.rows,[{vehicle:u(61),period:u(71),work:'Existing record'},{vehicle:u(61),period:u(71),work:'Oil'}]);
 assert.equal((await db.query('SELECT count(*)::int n FROM scc."VehicleDocumentExpiry"')).rows[0].n,1);
 assert.equal((await db.query('SELECT count(*)::int n FROM scc."Vehicle"')).rows[0].n,4);
 const personal=await call(1,{action:'claim',intakeId:u(95),newVehicle:false,vehicleId:u(63),importDates:false,importServices:false,categories:['BASIC']});
 assert.equal(personal.vehicleId,u(63),'legacy personal claim remains available');
 await db.exec(`UPDATE scc."ProviderVehicleLink" SET status='REVOKED',"revokedAt"=now() WHERE "vehicleId"=${quoted(61)}`);
 assert.equal((await call(1,claim)).status,'conflict');
 await db.exec(`UPDATE scc."FleetMembership" SET status='REVOKED',"revokedAt"=now() WHERE "userId"='${fleetOwner}'`);
 assert.equal((await call(1,claim)).status,'denied');
 console.log('SCC20Y_COMPANY_INTAKE_PGLITE_PASS');
} finally{await db.close();}
