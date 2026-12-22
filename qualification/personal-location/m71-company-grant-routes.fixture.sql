ALTER TABLE scc."FleetMembership" ADD COLUMN "joinedAt" timestamptz DEFAULT now()-interval '1 day';
CREATE TABLE scc."GarageMembership"("garageId" uuid,"userId" uuid,status text,role text,"revokedAt" timestamptz);
CREATE TABLE scc.b09_personal_drive_invitation (id uuid,owner_id uuid,invitee_id uuid,vehicle_id uuid,period_id uuid,garage_id uuid,revoked_at timestamptz,accepted_at timestamptz,starts_at timestamptz,ends_at timestamptz);
CREATE FUNCTION scc.b09_company_phone_location_for_vehicle(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"status":"legacy"}'::jsonb $$;
CREATE FUNCTION scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"status":"legacy"}'::jsonb $$;