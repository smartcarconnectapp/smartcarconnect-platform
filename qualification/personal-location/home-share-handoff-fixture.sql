CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE scc_app_login;
CREATE SCHEMA scc; CREATE SCHEMA scc_auth_private;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid,status text,"displayName" text);
CREATE TABLE scc."DurableAndroidDevice"(id uuid PRIMARY KEY,"userId" uuid,"credentialDigest" text,"revokedAt" timestamptz,"expiresAt" timestamptz);
CREATE TABLE scc."FleetDriverAssignment"(id uuid PRIMARY KEY,"garageId" uuid);
CREATE TABLE scc."FleetOrganization"(id uuid PRIMARY KEY,"garageId" uuid);
CREATE TABLE scc.b09_personal_drive_invitation(id uuid PRIMARY KEY,vehicle_id uuid,period_id uuid,owner_id uuid);
CREATE TABLE scc."PersonalLocationShare"(
 "deviceId" uuid,"userId" uuid,"vehicleId" uuid,"periodId" uuid,"garageId" uuid,"guestInvitationId" uuid,
 "guestAudienceOwnerId" uuid,"companyDriverAssignmentId" uuid,"startedAt" timestamptz,"endsAt" timestamptz,"stoppedAt" timestamptz);
CREATE TABLE scc.fixture_session(id uuid PRIMARY KEY);
CREATE FUNCTION scc_auth_private.is_live_session(uuid,uuid) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT EXISTS(SELECT FROM scc.fixture_session WHERE id=$2)$$;
CREATE FUNCTION scc.b09_durable_gps_admission(uuid,uuid,uuid,uuid,uuid)
RETURNS TABLE(scope_kind text,access_basis text,may_enroll boolean) LANGUAGE sql AS $$SELECT 'PERSONAL','VEHICLE_OWNER',true WHERE $3='10000000-0000-4000-a000-000000000004'::uuid$$;
CREATE FUNCTION scc.b09_personal_guest_status(uuid,uuid,uuid,uuid,uuid) RETURNS jsonb LANGUAGE sql AS $$SELECT '{"status":"ready"}'::jsonb$$;
CREATE FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) RETURNS jsonb LANGUAGE sql AS $$
 SELECT CASE WHEN EXISTS(SELECT FROM scc."FleetOrganization" WHERE id=$5) THEN '{"status":"ready","view":"driver"}' ELSE '{"status":"denied"}' END::jsonb$$;
