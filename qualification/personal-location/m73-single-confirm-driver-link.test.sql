\set ON_ERROR_STOP on
\ir m70-company-driver-links.fixture.sql
ALTER TABLE scc."Vehicle" ADD COLUMN nickname text, ADD COLUMN "enteredMake" text, ADD COLUMN "enteredModel" text;
CREATE TABLE scc.android_employee_invitation_scope(owner_user_id uuid,vehicle_id uuid,period_id uuid,garage_id uuid);
CREATE TABLE scc.b09_personal_drive_invitation(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid,invitee_id uuid,vehicle_id uuid,period_id uuid,garage_id uuid,
 issued_at timestamptz, starts_at timestamptz, ends_at timestamptz, accepted_at timestamptz, revoked_at timestamptz,
 CONSTRAINT b09_personal_drive_invitation_check1 CHECK(isfinite(issued_at) AND isfinite(starts_at) AND isfinite(ends_at)));
INSERT INTO scc."Garage" VALUES(scc.f(42),'PERSONAL');
INSERT INTO scc."Vehicle"(id,"garageId",status) VALUES(scc.f(43),scc.f(42),'ACTIVE');
INSERT INTO scc."VehicleOwnershipPeriod" VALUES(scc.f(44),scc.f(43),scc.f(42),NULL,now()-interval '1 day');
CREATE FUNCTION scc.b09_vehicle_drive_admission(uuid,uuid,uuid) RETURNS TABLE(period_id uuid,access_basis text) LANGUAGE sql AS $$
 SELECT o.id,'VEHICLE_OWNER'::text FROM scc."VehicleOwnershipPeriod" o JOIN scc."Vehicle" v ON v.id=o."vehicleId" AND v.status='ACTIVE'
 WHERE $1=scc.f(31) AND $2=scc.f(43) AND $3=scc.f(42) AND o.id=scc.f(44) AND o."endedAt" IS NULL
$$;
CREATE FUNCTION scc.driver_invitation_link_owner(uuid,uuid,uuid,uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT EXISTS(SELECT 1 FROM scc.b09_vehicle_drive_admission($1,$2,$4) d WHERE d.period_id=$3)
$$;
\ir ../../prisma/migrations/20261220_m50_driver_invitation_no_expiry/migration.sql
\ir ../../prisma/migrations/20261222_m70_company_driver_links/migration.sql
\ir ../../prisma/migrations/20261222_m73_single_confirm_driver_link/migration.sql

DO $$DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_app_login'] LOOP
  IF has_function_privilege(r,'scc.vehicle_driver_invitation_link_direct_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean)','EXECUTE') THEN RAISE EXCEPTION 'closed ACL'; END IF;
 END LOOP;
END$$;
GRANT EXECUTE ON FUNCTION scc.vehicle_driver_invitation_link_direct_action(uuid,uuid,text,uuid,uuid,uuid,uuid,integer,boolean) TO scc_app_login;

CREATE FUNCTION scc.direct_test(actor int,op text,car int,per int,tok uuid DEFAULT NULL,req uuid DEFAULT NULL,days int DEFAULT NULL,sid int DEFAULT NULL,pilot boolean DEFAULT false)
RETURNS jsonb LANGUAGE sql AS $$ SELECT scc.vehicle_driver_invitation_link_direct_action(scc.f(actor),scc.f(coalesce(sid,actor)),op,scc.f(car),scc.f(per),tok,req,days,pilot) $$;
DO $$ DECLARE car int; per int; tok uuid; oldtok uuid; req uuid; grantid uuid; a jsonb; b jsonb; prior integer; BEGIN
 FOR car,per IN SELECT * FROM (VALUES (3,4),(43,44)) v LOOP
  IF scc.direct_test(34,'create',car,per)->>'status' IS DISTINCT FROM 'denied' OR scc.direct_test(32,'create',car,per,NULL,NULL,1,20)->>'status' IS DISTINCT FROM 'denied'
   OR scc.direct_test(32,'create',car,per,NULL,NULL,1,NULL,true)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'unauthorized issue'; END IF;
  -- Old, unconfirmed links stay old even with the feature on.
  oldtok:=(scc.vehicle_driver_invitation_link_action(scc.f(32),scc.f(32),'create',scc.f(car),scc.f(per),NULL,NULL,1,false)->>'token')::uuid;
  IF oldtok IS NULL OR scc.direct_test(20,'request',car,per,oldtok)->>'state' IS DISTINCT FROM 'pending' THEN RAISE EXCEPTION 'legacy preservation'; END IF;
  PERFORM scc.direct_test(32,'close',car,per);
  IF scc.direct_test(20,'request',car,per,oldtok)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'legacy closed'; END IF;
  tok:=(scc.direct_test(32,'create',car,per,NULL,NULL,CASE WHEN car=3 THEN NULL ELSE 1 END)->>'token')::uuid;
  IF tok IS NULL OR scc.direct_test(32,'list',car,per)->>'openDirect' IS DISTINCT FROM 'true'
   OR scc.direct_test(20,'preview',car,per,tok)->>'direct' IS DISTINCT FROM 'true'
   OR scc.direct_test(32,'request',car,per,tok)->>'status' IS DISTINCT FROM 'denied'
   OR scc.direct_test(20,'request',car,per,tok,NULL,NULL,34)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'direct issue or authenticated preview'; END IF;
  a:=scc.direct_test(20,'request',car,per,tok);grantid:=(a->>'invitationId')::uuid;
  IF a->>'state' IS DISTINCT FROM 'approved' OR grantid IS NULL OR a->>'vehicleId' IS DISTINCT FROM scc.f(car)::text
   OR scc.direct_test(34,'request',car,per,tok)->>'status' IS DISTINCT FROM 'denied'
   OR scc.direct_test(20,'request',car,per,tok)->>'invitationId' IS DISTINCT FROM grantid::text
   OR scc.direct_test(32,'list',car,per)->>'open' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'single use or replay: %',a; END IF;
  IF car=3 THEN
   IF NOT EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant WHERE id=grantid AND recipient_id=scc.f(1) AND issued_by=scc.f(31) AND accepted_at IS NOT NULL AND ends_at IS NULL)
    OR EXISTS(SELECT 1 FROM scc."FleetMembership" WHERE "userId"=scc.f(1)) OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" WHERE "userId"=scc.f(1)) THEN RAISE EXCEPTION 'company authority widened'; END IF;
  ELSE
   IF NOT EXISTS(SELECT 1 FROM scc.b09_personal_drive_invitation WHERE id=grantid AND invitee_id=scc.f(1) AND owner_id=scc.f(31) AND accepted_at IS NOT NULL AND ends_at=starts_at+interval '1 day') THEN RAISE EXCEPTION 'personal direct grant scope'; END IF;
  END IF;
  req:=(scc.direct_test(32,'list',car,per)#>>'{requests,0,requestId}')::uuid;
  IF req IS NULL OR scc.direct_test(32,'revoke',car,per,NULL,req)->>'status' IS DISTINCT FROM 'ready'
   OR scc.direct_test(20,'request',car,per,tok)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoke'; END IF;
  tok:=(scc.direct_test(32,'create',car,per,NULL,NULL,NULL)->>'token')::uuid;
  UPDATE scc.driver_invitation_link SET created_at=now()-interval '48 hours',expires_at=now()-interval '24 hours' WHERE token_hash=sha256(convert_to(tok::text,'UTF8'));
  IF scc.direct_test(20,'request',car,per,tok)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'expiry'; END IF;
  tok:=(scc.direct_test(32,'create',car,per,NULL,NULL,NULL)->>'token')::uuid;
  UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=now() WHERE id=scc.f(per);
  IF scc.direct_test(20,'request',car,per,tok)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'stale ownership'; END IF;
  UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=NULL WHERE id=scc.f(per);
 END LOOP;
 IF (SELECT count(*) FROM scc."AuditEvent" WHERE action IN ('PERSONAL_DRIVER_LINK_ACCEPT','COMPANY_DRIVER_LINK_ACCEPT'))<>2
 OR EXISTS(SELECT 1 FROM scc."PersonalLocationShare") OR EXISTS(SELECT 1 FROM scc."PersonalLocationPoint") THEN RAISE EXCEPTION 'audit or GPS side effect'; END IF;
END$$;
SELECT 'SCC_M73_SINGLE_CONFIRM_BOTH_SCOPES_PASS';
