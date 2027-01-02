-- Account suspension only. No deletion of identity, history or evidence.
CREATE TABLE scc.account_deactivation (
 actor uuid PRIMARY KEY REFERENCES scc."AppUser"(id),
 challenge uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 binding bytea NOT NULL, valid_until timestamptz NOT NULL,
 confirmed_at timestamptz
);
ALTER TABLE scc.account_deactivation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.account_deactivation FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc.account_deactivation OWNER TO scc_migration_login;

-- Provider verification is still mandatory. A new subject may enroll, but
-- a disabled user's very first request must not create a replacement account.
CREATE FUNCTION scc.session_account_enabled_v1(sub uuid,sid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $enabled$
 SELECT scc_auth_private.is_live_session(sub,sid) IS TRUE
  AND NOT EXISTS (SELECT FROM scc."AppUser" a WHERE a."authSubject"=sub AND a.status<>'ACTIVE');
$enabled$;
REVOKE ALL ON FUNCTION scc.session_account_enabled_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER FUNCTION scc.session_account_enabled_v1(uuid,uuid) OWNER TO scc_migration_login;

CREATE FUNCTION scc.account_deactivate_v1(sub uuid,sid uuid,op text,proof uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $deactivate$
DECLARE who uuid; secret_id uuid; bind bytea; changed_at timestamptz; t timestamptz;
BEGIN
 IF op IS NULL OR op NOT IN ('preview','confirm') OR (op='confirm')<>(proof IS NOT NULL)
  THEN RETURN '{"status":"invalid"}';END IF;
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}';END IF;
 SELECT a.id,a."updatedAt" INTO who,changed_at FROM scc."AppUser" a WHERE a."authSubject"=sub AND a.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 bind:=sha256(convert_to(jsonb_build_array(sub,sid,who,extract(epoch FROM changed_at))::text,'UTF8'));
 IF op='confirm' THEN
  PERFORM 1 FROM scc.account_deactivation d WHERE d.actor=who AND d.challenge=proof AND d.binding=bind
    AND d.confirmed_at IS NULL AND d.valid_until>clock_timestamp() FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"status":"conflict"}';END IF;
 END IF;
 -- Personal authority, company custody and operator continuity are separate.
 IF EXISTS(SELECT FROM scc."PlatformOperator" o WHERE o."userId"=who AND o.status='ACTIVE' AND o."revokedAt" IS NULL)
 OR EXISTS(SELECT FROM scc."FleetMembership" m WHERE m."userId"=who AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)
 OR EXISTS(SELECT FROM scc."Garage" g JOIN scc."GarageMembership" m ON m."garageId"=g.id
    WHERE m."userId"=who AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL AND g.kind<>'PERSONAL')
 OR EXISTS(SELECT FROM scc."FleetVehicleUse" f WHERE f."ownerUserId"=who AND f."revokedAt" IS NULL AND (f."endsAt" IS NULL OR f."endsAt">clock_timestamp()))
 THEN RETURN '{"status":"review","reason":"organization"}';END IF;
 IF EXISTS(SELECT FROM scc."VehicleTransfer" v WHERE v.state='PENDING' AND who IN(v."fromOwnerId",v."targetAccountId"))
 OR EXISTS(SELECT FROM scc."ProviderVehicleIntake" i WHERE i."createdById"=who AND i.state IN ('DRAFT','INVITED'))
 OR EXISTS(SELECT FROM scc."Vehicle" v JOIN scc."Garage" g ON g.id=v."garageId"
   WHERE v.status='ACTIVE' AND (g."createdById"=who OR EXISTS(SELECT FROM scc."GarageMembership" m
    WHERE m."garageId"=g.id AND m."userId"=who AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)) FOR SHARE OF v)
 THEN RETURN '{"status":"review","reason":"vehicles"}';END IF;
 IF EXISTS(SELECT FROM scc."DeletionRequest" d WHERE d."userId"=who AND d.state='PROCESSING')
 THEN RETURN '{"status":"review","reason":"processing"}'; END IF;
 IF op='preview' THEN
  INSERT INTO scc.account_deactivation(actor,binding,valid_until) VALUES(who,bind,clock_timestamp()+interval '5 minutes')
   ON CONFLICT(actor) DO UPDATE SET binding=excluded.binding,challenge=excluded.challenge,valid_until=excluded.valid_until
    WHERE account_deactivation.confirmed_at IS NULL RETURNING challenge INTO secret_id;
  IF secret_id IS NULL THEN RETURN '{"status":"conflict"}'; END IF;
  RETURN jsonb_build_object('status','preview','challenge',secret_id,'deleted',false);
 END IF;
 t:=clock_timestamp();
 UPDATE scc.account_deactivation SET confirmed_at=t WHERE actor=who AND challenge=proof AND valid_until>t AND confirmed_at IS NULL;
 IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
 UPDATE scc."DurableAndroidDevice" SET "revokedAt"=greatest(t,"enrolledAt") WHERE "userId"=who AND "revokedAt" IS NULL;
 UPDATE scc."PersonalLocationShare" SET "stoppedAt"=greatest(t,"startedAt") WHERE "userId"=who AND "stoppedAt" IS NULL;
 UPDATE scc."MobileTrackingSession" SET "revokedAt"=greatest(t,"startsAt") WHERE "userId"=who AND "revokedAt" IS NULL;
 UPDATE scc."VehicleMembership" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t
 WHERE "userId"=who AND "sharePeriodId" IS NOT NULL AND status<>'REVOKED';
 UPDATE scc.b09_personal_drive_invitation SET revoked_at=t WHERE who IN(owner_id,invitee_id) AND revoked_at IS NULL;
 UPDATE scc.driver_invitation_link SET closed_at=t WHERE owner_id=who AND closed_at IS NULL;
 UPDATE scc.company_vehicle_driver_grant SET closed_at=t WHERE recipient_id=who AND closed_at IS NULL;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=t WHERE member_id=who AND revoked_at IS NULL;
 UPDATE scc."FleetDriverAssignment" SET "revokedAt"=t,"updatedAt"=t WHERE "userId"=who AND "revokedAt" IS NULL;
 UPDATE scc."FleetMembership" SET status='REVOKED',"revokedAt"=t,"updatedAt"=t
 WHERE "userId"=who AND status IN ('ACTIVE','PENDING') AND role<>'OWNER';
 UPDATE scc."OwnerProviderShareLink" SET "revokedAt"=t WHERE "issuedById"=who AND "claimedAt" IS NULL AND "revokedAt" IS NULL;
 UPDATE scc."ProviderOwnerInviteLink" SET "revokedAt"=t WHERE "createdById"=who AND "consumedAt" IS NULL AND "revokedAt" IS NULL;
 UPDATE scc.gps_speed_push_sub SET revoked_at=t WHERE user_id=who AND revoked_at IS NULL;
 UPDATE scc.gps_stop_push_sub SET revoked_at=t WHERE user_id=who AND revoked_at IS NULL;
 UPDATE scc.gps_routine_push_sub SET revoked_at=t WHERE user_id=who AND revoked_at IS NULL;
 UPDATE scc.maintenance_mileage_push_sub_v1 SET revoked_at=t WHERE user_id=who AND revoked_at IS NULL;
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RAISE EXCEPTION 'session expired';END IF;
 UPDATE scc."AppUser" SET status='DISABLED',"updatedAt"=t WHERE id=who AND status='ACTIVE';
 IF NOT FOUND THEN RAISE EXCEPTION 'account changed';END IF;
 RETURN '{"status":"disabled","deleted":false}';
END $deactivate$;
REVOKE ALL ON FUNCTION scc.account_deactivate_v1(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER FUNCTION scc.account_deactivate_v1(uuid,uuid,text,uuid) OWNER TO scc_migration_login;
