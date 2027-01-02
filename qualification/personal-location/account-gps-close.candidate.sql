-- Rehearsal only: install after #208 as the migration owner in an isolated transaction.
-- No app-callable purge, no automatic migration, no account deletion.
CREATE FUNCTION scc.closed_gps_fence_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fence$
DECLARE who uuid;
BEGIN
 IF TG_TABLE_NAME='PersonalLocationPoint' THEN
  SELECT "userId" INTO who FROM scc."PersonalLocationShare" WHERE id=NEW."shareId";
 ELSIF TG_TABLE_NAME='gps_mileage_endpoint_v1' THEN
  -- Exclude a stale background re-seed that started before account closure.
  PERFORM 1 FROM scc."PersonalLocationShare" h JOIN scc."AppUser" a ON a.id=h."userId"
   WHERE h.id=NEW.share_id AND a.status='ACTIVE' FOR SHARE OF a;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN NEW;
 ELSIF TG_TABLE_NAME='TelemetryObservation' THEN
  IF NEW."mobileSessionId" IS NULL THEN RETURN NEW; END IF;
  SELECT "userId" INTO who FROM scc."MobileTrackingSession" WHERE id=NEW."mobileSessionId";
 ELSIF TG_TABLE_NAME='b09_owner_sample' THEN
  SELECT t.user_id INTO who FROM scc.b09_owner_phone p JOIN scc.b09_owner_trial t ON t.id=p.trial_id WHERE p.id=NEW.phone_id;
 ELSE
  RAISE EXCEPTION 'unexpected GPS scope';
 END IF;
 -- Serialize even an in-flight request admitted just before revocation.
 PERFORM 1 FROM scc."AppUser" WHERE id=who AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'inactive GPS source' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $fence$;
REVOKE ALL ON FUNCTION scc.closed_gps_fence_v1() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER closed_gps_fence BEFORE INSERT OR UPDATE ON scc."PersonalLocationPoint"
 FOR EACH ROW EXECUTE FUNCTION scc.closed_gps_fence_v1();
CREATE TRIGGER closed_endpoint_fence BEFORE INSERT OR UPDATE ON scc.gps_mileage_endpoint_v1
 FOR EACH ROW EXECUTE FUNCTION scc.closed_gps_fence_v1();
CREATE TRIGGER closed_mobile_fence BEFORE INSERT ON scc."TelemetryObservation"
 FOR EACH ROW EXECUTE FUNCTION scc.closed_gps_fence_v1();
DO $legacy$
BEGIN
 IF to_regclass('scc.b09_owner_sample') IS NOT NULL THEN
  CREATE TRIGGER closed_trial_fence BEFORE INSERT OR UPDATE ON scc.b09_owner_sample
   FOR EACH ROW EXECUTE FUNCTION scc.closed_gps_fence_v1();
 END IF;
END $legacy$;

-- Preserve #208 ACL, act only on a version-bound preview and a second explicit confirmation.
-- Old clients must not be able to invoke a new destructive action.
CREATE OR REPLACE FUNCTION scc.account_deactivate_v1(sub uuid,sid uuid,op text,proof uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $deactivate$
DECLARE who uuid; secret_id uuid; bind bytea; changed_at timestamptz; t timestamptz;
BEGIN
 IF op IS NULL OR op NOT IN ('preview_gps','confirm_gps') OR (op='confirm_gps')<>(proof IS NOT NULL)
  THEN RETURN '{"status":"denied"}';END IF;
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}';END IF;
 SELECT a.id,a."updatedAt" INTO who,changed_at FROM scc."AppUser" a WHERE a."authSubject"=sub AND a.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 bind:=sha256(convert_to(jsonb_build_array('server-gps-v1',sub,sid,who,extract(epoch FROM changed_at))::text,'UTF8'));
 IF op='confirm_gps' THEN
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
 IF op='preview_gps' THEN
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
 -- Active cars of other people: preserve pending distance with M99's measurement rules.
 -- Archived cars do not need a final estimate. Never run a global batch on account closure.
 IF coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AND scc.gps_endpoint_policy_v1() THEN
 INSERT INTO scc.gps_intershare_distance_v1(previous_share_id,next_share_id,vehicle_id,period_id,from_at,until_at,meters)
 SELECT b.previous_share_id,c.id,c."vehicleId",c."periodId",b.from_at,b.until_at,b.meters
 FROM (SELECT h.id,h."vehicleId",h."periodId",h."startedAt"
 FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent cc ON cc.share_id=h.id
 WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",true)
 AND h."userId"=who AND EXISTS(SELECT FROM scc."Vehicle" car WHERE car.id=h."vehicleId" AND car.status='ACTIVE') AND least(h."endsAt",h."stoppedAt")<=clock_timestamp()
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
 ORDER BY h."startedAt",h.id) c
 CROSS JOIN LATERAL scc.gps_intershare_chord_v2(c.id) b ON CONFLICT DO NOTHING;
 ELSIF coalesce((SELECT cross_enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) THEN
 INSERT INTO scc.gps_intershare_distance_v1(previous_share_id,next_share_id,vehicle_id,period_id,from_at,until_at,meters)
 SELECT p.id,c.id,c."vehicleId",c."periodId",b.from_at,b.until_at,b.meters
 FROM (SELECT h.id,h."vehicleId",h."periodId",h."startedAt"
 FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent cc ON cc.share_id=h.id
 WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",true)
 AND h."userId"=who AND EXISTS(SELECT FROM scc."Vehicle" car WHERE car.id=h."vehicleId" AND car.status='ACTIVE') AND least(h."endsAt",h."stoppedAt")<=clock_timestamp()
 AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
 ORDER BY h."startedAt",h.id) c
 CROSS JOIN LATERAL (SELECT h.id,h."startedAt" FROM scc."PersonalLocationShare" h WHERE h."vehicleId"=c."vehicleId" AND h."periodId"=c."periodId"
 AND (h."startedAt",h.id)<(c."startedAt",c.id) ORDER BY h."startedAt" DESC,h.id DESC LIMIT 1) p
 CROSS JOIN LATERAL scc.gps_intershare_chord_v1(p.id,c.id) b
 WHERE scc.gps_raw_round_available_v1(p.id,p."startedAt",false)
 ON CONFLICT DO NOTHING;
 END IF;

 WITH policy AS MATERIALIZED (SELECT coalesce((SELECT enabled FROM scc.gps_gap_policy_v1 WHERE singleton),false) AS enabled), candidates AS MATERIALIZED (
   SELECT h.id,h."vehicleId",h."periodId",h."startedAt",least(h."endsAt",h."stoppedAt") end_at
   FROM scc."PersonalLocationShare" h JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
   WHERE scc.gps_raw_round_available_v1(h.id,h."startedAt",true)
     AND h."userId"=who AND EXISTS(SELECT FROM scc."Vehicle" car WHERE car.id=h."vehicleId" AND car.status='ACTIVE') AND least(h."endsAt",h."stoppedAt")<=clock_timestamp()
     AND NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 x WHERE x.share_id=h.id)
   ORDER BY h."startedAt",h.id
 )
 INSERT INTO scc.gps_mileage_round_v1(share_id,anchor_at,full_m,full_intervals,after_anchor_m,after_intervals,full_gap_m,full_gap_intervals,after_anchor_gap_m,after_anchor_gap_intervals,endpoint_checked,endpoint_present)
 SELECT c.id,a.at,f.meters,f.intervals,coalesce(p.meters,0),coalesce(p.intervals,0),
 CASE WHEN policy.enabled THEN coalesce(g.meters,0) END,CASE WHEN policy.enabled THEN coalesce(g.intervals,0) END,
 CASE WHEN policy.enabled THEN coalesce(gp.meters,0) END,CASE WHEN policy.enabled THEN coalesce(gp.intervals,0) END,scc.gps_endpoint_policy_v1(),scc.gps_endpoint_policy_v1() AND EXISTS(SELECT 1 FROM scc.gps_endpoint_raw_v1(c.id,false))
 FROM candidates c CROSS JOIN policy
 LEFT JOIN LATERAL scc.gps_current_anchor_v2(c."vehicleId",c."periodId",NULL) a ON true
 CROSS JOIN LATERAL scc.gps_mileage_measure_v1(c.id,c."startedAt",c.end_at) f
 LEFT JOIN LATERAL scc.gps_mileage_measure_v1(c.id,greatest(c."startedAt",a.at),c.end_at) p ON a.at IS NOT NULL AND a.at<c.end_at
 LEFT JOIN LATERAL scc.gps_mileage_recovery_policy_v1(CASE WHEN policy.enabled THEN c.id END,c."startedAt",c.end_at,scc.gps_endpoint_policy_v1()) g ON policy.enabled
 LEFT JOIN LATERAL scc.gps_mileage_recovery_policy_v1(CASE WHEN policy.enabled AND a.at IS NOT NULL AND a.at<c.end_at THEN c.id END,greatest(c."startedAt",a.at),c.end_at,scc.gps_endpoint_policy_v1()) gp ON policy.enabled AND a.at IS NOT NULL AND a.at<c.end_at
 ON CONFLICT (share_id) DO NOTHING;

 IF EXISTS (SELECT FROM scc."PersonalLocationShare" h
    JOIN scc."Vehicle" v ON v.id=h."vehicleId" AND v.status='ACTIVE'
    JOIN scc.gps_edge_share_consent c ON c.share_id=h.id
    WHERE h."userId"=who AND EXISTS(SELECT FROM scc."PersonalLocationPoint" p WHERE p."shareId"=h.id)
      AND NOT EXISTS(SELECT FROM scc.gps_mileage_round_v1 r WHERE r.share_id=h.id))
 THEN RAISE EXCEPTION 'active vehicle distance pending'; END IF;
 DELETE FROM scc.gps_mileage_endpoint_v1 e USING scc."PersonalLocationShare" h
  WHERE e.share_id=h.id AND h."userId"=who;
 DELETE FROM scc."PersonalLocationPoint" p USING scc."PersonalLocationShare" h
  WHERE p."shareId"=h.id AND h."userId"=who;
 DELETE FROM scc."TelemetryObservation" p USING scc."MobileTrackingSession" m
  WHERE p."mobileSessionId"=m.id AND m."userId"=who;
 IF to_regclass('scc.b09_owner_sample') IS NOT NULL THEN
  DELETE FROM scc.b09_owner_sample s USING scc.b09_owner_phone p,scc.b09_owner_trial t
   WHERE s.phone_id=p.id AND p.trial_id=t.id AND t.user_id=who;
 END IF;
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RAISE EXCEPTION 'session expired'; END IF;
 RETURN '{"status":"disabled","deleted":false}';
END $deactivate$;
