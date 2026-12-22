-- Isolated synthetic fixture ONLY; use in a newly created disposable test cluster.
CREATE ROLE scc_migration_login;
CREATE ROLE scc_app_login;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE SCHEMA scc AUTHORIZATION scc_migration_login;
CREATE SCHEMA scc_auth_private AUTHORIZATION scc_migration_login;
GRANT USAGE ON SCHEMA scc TO scc_app_login,authenticated;
SET ROLE scc_migration_login;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid NOT NULL UNIQUE,status text NOT NULL);
CREATE TABLE scc.fixture_live(subj uuid,sid uuid,PRIMARY KEY(subj,sid));
CREATE FUNCTION scc_auth_private.is_live_session(a uuid,b uuid) RETURNS boolean LANGUAGE sql STABLE AS $f$
 SELECT EXISTS(SELECT FROM scc.fixture_live WHERE subj=a AND sid=b);
$f$;
CREATE TABLE scc."Garage"(id uuid PRIMARY KEY,kind text);
CREATE TABLE scc."FleetOrganization"(id uuid PRIMARY KEY,"garageId" uuid,status text);
CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,"garageId" uuid,status text);
CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid PRIMARY KEY,"vehicleId" uuid,"garageId" uuid,"startedAt" timestamptz,"endedAt" timestamptz);
CREATE TABLE scc.company_vehicle_driver_grant(id uuid PRIMARY KEY,organization_id uuid,vehicle_id uuid,period_id uuid,
 recipient_id uuid,accepted_at timestamptz,ends_at timestamptz,closed_at timestamptz);
CREATE TABLE scc."DurableAndroidDevice"(id uuid PRIMARY KEY,"userId" uuid,"credentialDigest" text UNIQUE,
 "enrolledAt" timestamptz, "expiresAt" timestamptz, "revokedAt" timestamptz);
CREATE TABLE scc."DurableAndroidEnrollmentChallenge"(id uuid PRIMARY KEY);
CREATE TABLE scc."PersonalGuestAndroidChallenge"(id uuid PRIMARY KEY);
CREATE TABLE scc."PersonalLocationShare"("deviceId" uuid,"userId" uuid,"vehicleId" uuid,"periodId" uuid,
 "companyVehicleDriverGrantId" uuid,"startedAt" timestamptz,"endsAt" timestamptz,"stoppedAt" timestamptz);
CREATE TABLE scc.home_share_request(device_id uuid, issued_at timestamptz, consumed_at timestamptz);
CREATE TABLE scc.fixture_assignment(actor uuid,veh uuid,garage uuid,period uuid);
CREATE FUNCTION scc.b09_vehicle_drive_admission(a uuid,v uuid,g uuid) RETURNS TABLE(period_id uuid,scope_kind text,access_basis text)
LANGUAGE sql STABLE AS $f$ SELECT x.period,'COMPANY','ASSIGNED_DRIVER' FROM scc.fixture_assignment x WHERE (x.actor,x.veh,x.garage)=(a,v,g); $f$;
CREATE FUNCTION scc.b09_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) RETURNS boolean LANGUAGE sql AS $f$ SELECT false; $f$;
CREATE FUNCTION scc.b09_durable_android_claim_route(uuid,text,uuid,text) RETURNS uuid LANGUAGE sql AS $f$ SELECT NULL::uuid; $f$;
CREATE FUNCTION scc.b09_guest_aware_claim_route(uuid,text,uuid,text) RETURNS uuid LANGUAGE sql AS $f$ SELECT NULL::uuid; $f$;
CREATE FUNCTION scc.b09_durable_android_enrollment_status(uuid,uuid,uuid) RETURNS text LANGUAGE sql AS $f$ SELECT NULL::text; $f$;
CREATE FUNCTION scc.b09_guest_aware_enrollment_status(uuid,uuid,uuid) RETURNS text LANGUAGE sql AS $f$ SELECT NULL::text; $f$;
