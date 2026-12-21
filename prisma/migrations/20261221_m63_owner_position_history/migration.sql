-- Owner-only read of measured fixes; no writer, detector, retention or runtime grant change.
BEGIN;
CREATE FUNCTION scc.owner_position_history(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $history$
WITH instant AS (SELECT statement_timestamp() AS t),
owner_scope AS MATERIALIZED (
 SELECT v.id vehicle_id,g.id garage_id,o.id period_id,u.id owner_id
 FROM scc."AppUser" u
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=v."garageId"
 JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
 CROSS JOIN instant n
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
 AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 AND o."endedAt" IS NULL AND o."startedAt"<=n.t
 AND ((p_kind='PERSONAL' AND g.kind='PERSONAL' AND g.id=p_scope AND EXISTS(
   SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id
     AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL))
  OR (p_kind='COMPANY' AND g.kind='ORGANIZATION' AND EXISTS(
   SELECT 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId"
   WHERE f.id=p_scope AND f."garageId"=g.id AND f.status='ACTIVE' AND m."userId"=u.id
     AND m.status='ACTIVE' AND m.role='OWNER' AND m."revokedAt" IS NULL)))
),
authorized_shares AS MATERIALIZED (
 SELECT h.id,h."startedAt",least(h."endsAt",h."stoppedAt",i.ends_at,a."endsAt",d."expiresAt",n.t) AS end_at
 FROM owner_scope s
 JOIN scc."PersonalLocationShare" h ON h."vehicleId"=s.vehicle_id AND h."periodId"=s.period_id AND h."garageId"=s.garage_id
 JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL AND d."enrolledAt"<=h."startedAt"
 JOIN scc."AppUser" reporter ON reporter.id=h."userId" AND reporter.status='ACTIVE'
 LEFT JOIN scc.b09_personal_drive_invitation i ON i.id=h."guestInvitationId" AND i.owner_id=s.owner_id
  AND i.invitee_id=h."userId" AND i.vehicle_id=s.vehicle_id AND i.period_id=s.period_id AND i.garage_id=s.garage_id
  AND i.revoked_at IS NULL AND i.accepted_at<=h."startedAt" AND i.starts_at<=h."startedAt"
  AND (i.ends_at IS NULL OR h."startedAt"<i.ends_at)
 LEFT JOIN scc."FleetDriverAssignment" a ON a.id=h."companyDriverAssignmentId" AND a."userId"=h."userId"
  AND a."vehicleId"=s.vehicle_id AND a."periodId"=s.period_id AND a."garageId"=s.garage_id
  AND a."ownedPeriodGarageId"=s.garage_id AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
  AND a."startsAt"<=h."startedAt" AND (a."endsAt" IS NULL OR h."startedAt"<a."endsAt")
 LEFT JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=s.garage_id AND m."userId"=h."userId"
  AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=h."startedAt"
 LEFT JOIN scc."FleetMembership" om ON om.id=h."companyOwnerMembershipId" AND om."garageId"=s.garage_id AND om."userId"=h."userId"
  AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL AND om."joinedAt"<=h."startedAt"
 CROSS JOIN instant n
 WHERE h."startedAt"<=n.t AND least(h."endsAt",h."stoppedAt")>n.t-interval '24 hours'
 AND ((p_kind='PERSONAL' AND h."companyDriverAssignmentId" IS NULL AND h."companyOwnerMembershipId" IS NULL
   AND ((h."userId"=s.owner_id AND h."guestInvitationId" IS NULL) OR i.id IS NOT NULL))
  OR (p_kind='COMPANY' AND h."guestInvitationId" IS NULL AND num_nonnulls(m.id,om.id)=1))
),
limited AS MATERIALIZED (
 SELECT p.* FROM authorized_shares s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id CROSS JOIN instant n
 WHERE p."expiresAt">n.t AND p."occurredAt">=n.t-interval '24 hours'
 AND p."occurredAt">=s."startedAt" AND p."occurredAt"<=s.end_at
 AND p."occurredAt"<=p."receivedAt" AND p."receivedAt"<=n.t
 ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" DESC LIMIT 100
),
ordered AS (
 SELECT p.*,lag(p."shareId") OVER w AS prior_share,lag(p."occurredAt") OVER w AS prior_time
 FROM limited p WINDOW w AS (ORDER BY p."occurredAt",p."receivedAt",p."eventId")
)
SELECT CASE WHEN (SELECT count(*) FROM owner_scope)<>1 THEN '{"status":"denied"}'::jsonb ELSE
 jsonb_build_object('status','ready','scope',jsonb_build_object('kind',p_kind,'vehicleId',p_vehicle,'periodId',p_period,'scopeId',p_scope),
 'points',coalesce((SELECT jsonb_agg(jsonb_build_object(
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters",
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'segmentStart',p."shareId" IS DISTINCT FROM p.prior_share OR p."occurredAt"-p.prior_time>interval '7 minutes')
   ORDER BY p."occurredAt",p."receivedAt",p."eventId") FROM ordered p),'[]'::jsonb)) END;
$history$;
ALTER FUNCTION scc.owner_position_history(uuid,uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.owner_position_history(uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
