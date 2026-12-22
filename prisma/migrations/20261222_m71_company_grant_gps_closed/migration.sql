-- M71 closed company vehicle-grant GPS primitives; callers remain disabled.
BEGIN;
ALTER TABLE scc."PersonalLocationShare" ADD COLUMN "companyVehicleDriverGrantId" uuid REFERENCES scc.company_vehicle_driver_grant(id) ON DELETE RESTRICT,
 ADD CONSTRAINT company_grant_share_has_no_other_authority CHECK ("companyVehicleDriverGrantId" IS NULL OR num_nonnulls("companyDriverAssignmentId","companyOwnerMembershipId","guestInvitationId")=0);
CREATE FUNCTION scc.b09_company_grant_only(p_actor uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $grant$
 WITH grants AS (
  SELECT g.id FROM scc.company_vehicle_driver_grant g
  JOIN scc."FleetOrganization" f ON f.id=g.organization_id AND f."garageId"=p_garage AND f.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=g.vehicle_id AND v."garageId"=p_garage AND v.status='ACTIVE'
  JOIN scc."Garage" z ON z.id=p_garage AND z.kind='ORGANIZATION'
  JOIN scc."VehicleOwnershipPeriod" p ON p.id=g.period_id AND p."vehicleId"=v.id AND p."garageId"=p_garage AND p."endedAt" IS NULL AND p."startedAt"<=statement_timestamp()
  JOIN scc."AppUser" u ON u.id=g.recipient_id AND u.status='ACTIVE'
  WHERE g.recipient_id=p_actor AND g.vehicle_id=p_vehicle AND g.period_id=p_period
   AND g.accepted_at IS NOT NULL AND g.accepted_at<=statement_timestamp() AND g.closed_at IS NULL AND (g.ends_at IS NULL OR g.ends_at>statement_timestamp())
  LIMIT 2
 )
 SELECT g.id FROM grants g WHERE (SELECT count(*) FROM grants)=1 AND NOT EXISTS (
   SELECT 1 FROM scc.b09_vehicle_drive_admission(p_actor,p_vehicle,p_garage) x
   WHERE x.period_id=p_period AND x.scope_kind='COMPANY' AND x.access_basis IN ('ASSIGNED_DRIVER','COMPANY_OWNER')
 );
$grant$;
CREATE FUNCTION scc.b09_company_grant_phone_location(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_garage uuid,p_grant uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 t timestamptz(3); d scc."DurableAndroidDevice"%ROWTYPE; s scc."PersonalLocationShare"%ROWTYPE; old scc."PersonalLocationPoint"%ROWTYPE;
 evt uuid; occurred timestamptz; lat numeric(9,6); lng numeric(9,6); acc numeric(10,2); expiry timestamptz; scope_expiry timestamptz;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('start','stop','permit','ingest') OR p_device IS NULL OR p_share IS NULL OR p_vehicle IS NULL OR p_period IS NULL OR p_garage IS NULL OR p_grant IS NULL
 OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 THEN RETURN '{"status":"invalid"}'; END IF;
 -- Write/Stop order is serialized on the same handset. Registry revocation takes this row lock too.
 SELECT * INTO d FROM scc."DurableAndroidDevice" WHERE id=p_device AND "credentialDigest"=p_digest FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF d."revokedAt" IS NOT NULL OR t<d."enrolledAt" OR t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 t:=clock_timestamp();
 IF t>=d."expiresAt" THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO s FROM scc."PersonalLocationShare" WHERE id=p_share;
 IF FOUND AND (s."deviceId"<>p_device OR s."vehicleId"<>p_vehicle OR s."periodId"<>p_period OR s."garageId"<>p_garage OR s."userId"<>d."userId" OR s."companyVehicleDriverGrantId" IS DISTINCT FROM p_grant) THEN
   RETURN '{"status":"denied"}';
 END IF;
 IF p_action='stop' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   IF s.id IS NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=s.id AND "stoppedAt" IS NULL;
   RETURN '{"status":"ready","sharingState":"stopped"}';
 END IF;
 -- M55 revocation and M70 approval use the same organization-first order.
 PERFORM 1 FROM scc."FleetOrganization" f WHERE f."garageId"=p_garage AND f.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT g.ends_at INTO scope_expiry
 FROM scc.company_vehicle_driver_grant g
 JOIN scc."FleetOrganization" f ON f.id=g.organization_id AND f."garageId"=p_garage AND f.status='ACTIVE'
 JOIN scc."AppUser" u ON u.id=g.recipient_id AND u.status='ACTIVE'
 JOIN scc."Garage" z ON z.id=f."garageId" AND z.kind='ORGANIZATION'
 JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=z.id AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" p ON p.id=p_period AND p."vehicleId"=v.id AND p."garageId"=z.id
  AND p."endedAt" IS NULL AND p."startedAt"<=t
 WHERE g.id=p_grant AND g.recipient_id=d."userId" AND g.vehicle_id=p_vehicle AND g.period_id=p_period
   AND g.accepted_at IS NOT NULL AND g.accepted_at<=coalesce(s."startedAt",t)
   AND g.closed_at IS NULL AND (g.ends_at IS NULL OR t<g.ends_at)
 FOR SHARE OF g,f,u,z,v,p;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF scc.b09_company_grant_only(d."userId",p_vehicle,p_period,p_garage) IS DISTINCT FROM p_grant THEN RETURN '{"status":"denied"}'; END IF;
 IF t>=d."expiresAt" OR (scope_expiry IS NOT NULL AND t>=scope_expiry) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='start' THEN
   IF p_payload<> '{"consent":true,"permission":true}'::jsonb THEN RETURN '{"status":"denied"}'; END IF;
   IF s.id IS NOT NULL THEN
      IF s."stoppedAt" IS NOT NULL OR s."endsAt"<=t THEN RETURN '{"status":"denied"}'; END IF;
      expiry:=least(s."endsAt",scope_expiry);
   ELSE
      UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE "stoppedAt" IS NULL AND "endsAt"<=t
       AND ("vehicleId"=p_vehicle OR "deviceId"=p_device);
      expiry:=least(d."expiresAt",scope_expiry,t+interval '8 hours');
      INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","companyVehicleDriverGrantId")
      VALUES(p_share,p_vehicle,p_period,p_garage,d."userId",p_device,t,expiry,p_grant) ON CONFLICT DO NOTHING;
      IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
   END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing','endsAt',to_char(expiry AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF s.id IS NULL OR s."stoppedAt" IS NOT NULL OR t>=s."endsAt" THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='permit' THEN
   IF p_payload<>'{}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
   RETURN jsonb_build_object('status','ready','sharingState','sharing',
     'endsAt',to_char(least(s."endsAt",d."expiresAt",scope_expiry) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
     'serverNow',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_payload))<>5
 OR NOT p_payload ?& ARRAY['eventId','occurredAt','latitude','longitude','accuracyMeters']
 OR jsonb_typeof(p_payload->'eventId') IS DISTINCT FROM 'string' OR (p_payload->>'eventId') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
 OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
 OR jsonb_typeof(p_payload->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(p_payload->'longitude') IS DISTINCT FROM 'number'
 OR jsonb_typeof(p_payload->'accuracyMeters') IS DISTINCT FROM 'number'
 THEN RETURN '{"status":"invalid"}'; END IF;
 evt:=(p_payload->>'eventId')::uuid; occurred:=(p_payload->>'occurredAt')::timestamptz;
 IF occurred<s."startedAt" OR occurred>t OR t-occurred>interval '10 minutes' THEN RETURN '{"status":"denied"}'; END IF;
 IF (p_payload->>'latitude')::numeric NOT BETWEEN -90 AND 90 OR (p_payload->>'longitude')::numeric NOT BETWEEN -180 AND 180 OR (p_payload->>'accuracyMeters')::numeric NOT BETWEEN 0 AND 10000 THEN
   RETURN '{"status":"invalid"}'; END IF;
 lat:=(p_payload->>'latitude')::numeric; lng:=(p_payload->>'longitude')::numeric; acc:=(p_payload->>'accuracyMeters')::numeric;
 SELECT * INTO old FROM scc."PersonalLocationPoint" WHERE "shareId"=s.id AND "eventId"=evt;
 IF FOUND THEN
   IF (old."occurredAt",old.latitude,old.longitude,old."accuracyMeters") IS DISTINCT FROM (occurred,lat,lng,acc) THEN RETURN '{"status":"conflict"}'; END IF;
   RETURN jsonb_build_object('status','ready','replayed',true);
 END IF;
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" q WHERE q."shareId"=s.id AND q."occurredAt" BETWEEN occurred-interval '45 seconds' AND occurred+interval '45 seconds') THEN
   RETURN '{"status":"rate_limited"}'; END IF;
 INSERT INTO scc."PersonalLocationPoint" VALUES(s.id,evt,occurred,t,t+interval '24 hours',lat,lng,acc);
 RETURN jsonb_build_object('status','ready','replayed',false);
EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format OR invalid_text_representation OR numeric_value_out_of_range THEN
 RETURN '{"status":"invalid"}';
END $fn$;
REVOKE ALL ON FUNCTION scc.b09_company_grant_only(uuid,uuid,uuid,uuid),
 scc.b09_company_grant_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.b09_company_grant_present(p_user uuid,p_vehicle uuid,p_period uuid,p_org uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $present$
 SELECT EXISTS(SELECT FROM scc.company_vehicle_driver_grant g
 WHERE g.recipient_id=p_user AND g.vehicle_id=p_vehicle AND g.period_id=p_period AND g.organization_id=p_org
   AND g.accepted_at IS NOT NULL AND g.accepted_at<=statement_timestamp()
   AND g.closed_at IS NULL AND (g.ends_at IS NULL OR g.ends_at>statement_timestamp()));
$present$;
CREATE FUNCTION scc.b09_company_phone_location_grant_compatible(p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_org uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $route$
DECLARE actor uuid; garage uuid; prior_grant uuid; picked uuid;
BEGIN
 SELECT d."userId" INTO actor FROM scc."DurableAndroidDevice" d
 WHERE d.id=p_device AND d."credentialDigest"=p_digest AND d."revokedAt" IS NULL
   AND d."enrolledAt"<=clock_timestamp() AND d."expiresAt">clock_timestamp()
 FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_vehicle IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-personal-share:'||p_vehicle::text,0));
 SELECT f."garageId" INTO garage FROM scc."FleetOrganization" f WHERE f.id=p_org FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT x."companyVehicleDriverGrantId" INTO prior_grant FROM scc."PersonalLocationShare" x
  WHERE x.id=p_share AND x."deviceId"=p_device AND x."userId"=actor AND x."vehicleId"=p_vehicle AND x."periodId"=p_period AND x."garageId"=garage;
 IF FOUND THEN
  IF prior_grant IS NOT NULL THEN
   RETURN scc.b09_company_grant_phone_location(p_device,p_digest,p_action,p_share,p_vehicle,p_period,garage,prior_grant,p_payload);
  END IF;
  IF p_action IS DISTINCT FROM 'stop' AND scc.b09_company_grant_present(actor,p_vehicle,p_period,p_org) THEN RETURN '{"status":"denied"}'; END IF;
 ELSIF scc.b09_company_grant_present(actor,p_vehicle,p_period,p_org) THEN
  IF p_action IS DISTINCT FROM 'start' THEN RETURN '{"status":"denied"}'; END IF;
  picked:=scc.b09_company_grant_only(actor,p_vehicle,p_period,garage);
  IF picked IS NULL THEN RETURN '{"status":"denied"}'; END IF;
  RETURN scc.b09_company_grant_phone_location(p_device,p_digest,p_action,p_share,p_vehicle,p_period,garage,picked,p_payload);
 END IF;
 RETURN scc.b09_company_phone_location_for_vehicle(p_device,p_digest,p_action,p_share,p_vehicle,p_period,p_org,p_payload);
END $route$;
CREATE FUNCTION scc.b09_company_driver_status_grant_compatible(subj uuid,sid uuid,v uuid,p uuid,org uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $status$
DECLARE actor uuid; garage uuid; picked uuid;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(subj,sid),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO actor FROM scc."AppUser" WHERE "authSubject"=subj AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF NOT scc.b09_company_grant_present(actor,v,p,org) THEN RETURN scc.b09_company_driver_location_for_vehicle(subj,sid,v,p,org); END IF;
 SELECT f."garageId" INTO garage FROM scc."FleetOrganization" f WHERE f.id=org AND f.status='ACTIVE';
 picked:=scc.b09_company_grant_only(actor,v,p,garage);
 IF picked IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 RETURN jsonb_build_object('status','ready','view','driver','sharingState',CASE WHEN EXISTS (
    SELECT FROM scc."PersonalLocationShare" s JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
    WHERE s."companyVehicleDriverGrantId"=picked AND s."garageId"=garage AND s."userId"=actor AND s."vehicleId"=v AND s."periodId"=p
    AND s."stoppedAt" IS NULL AND s."startedAt"<=statement_timestamp() AND s."endsAt">statement_timestamp()
    AND d."revokedAt" IS NULL AND d."enrolledAt"<=statement_timestamp() AND d."expiresAt">statement_timestamp()
  ) THEN 'sharing' ELSE 'stopped' END);
END $status$;
CREATE FUNCTION scc.b09_company_owner_location_grant_compatible(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_company uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $map$
 WITH seconds AS MATERIALIZED (SELECT statement_timestamp() AS t),
 authorized AS MATERIALIZED (
  SELECT g.id garage_id
  FROM scc."AppUser" u
  JOIN scc."FleetMembership" m ON m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
  JOIN scc."FleetOrganization" f ON f.id=p_company AND f."garageId"=m."garageId" AND f.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=f."garageId" AND g.kind='ORGANIZATION'
  JOIN scc."Vehicle" v ON v.id=p_vehicle AND v."garageId"=g.id AND v.status='ACTIVE'
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=p_period AND o."vehicleId"=v.id AND o."garageId"=g.id
   AND o."endedAt" IS NULL AND o."startedAt"<=(SELECT t FROM seconds)
  WHERE u."authSubject"=p_subject AND u.status='ACTIVE'
    AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 ), live AS MATERIALIZED (
  SELECT s.id,s."startedAt",least(s."endsAt",d."expiresAt",a."endsAt",cg.ends_at) AS live_end
  FROM authorized z CROSS JOIN seconds t
  JOIN scc."PersonalLocationShare" s ON s."vehicleId"=p_vehicle AND s."periodId"=p_period
  JOIN scc."DurableAndroidDevice" d ON d.id=s."deviceId" AND d."userId"=s."userId"
   AND d."revokedAt" IS NULL AND d."enrolledAt"<=t.t AND t.t<d."expiresAt"
  LEFT JOIN scc."FleetDriverAssignment" a ON a.id=s."companyDriverAssignmentId" AND a."userId"=s."userId"
   AND a."vehicleId"=s."vehicleId" AND a."periodId"=s."periodId" AND a."garageId"=s."garageId"
   AND a."ownedPeriodGarageId"=s."garageId" AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
   AND a."startsAt"<=t.t AND (a."endsAt" IS NULL OR t.t<a."endsAt")
  LEFT JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=a."garageId" AND m."userId"=a."userId"
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND m."joinedAt"<=s."startedAt"
  LEFT JOIN scc."FleetMembership" om ON om.id=s."companyOwnerMembershipId" AND om."garageId"=s."garageId" AND om."userId"=s."userId"
   AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL AND om."joinedAt"<=s."startedAt"
  LEFT JOIN scc.company_vehicle_driver_grant cg ON cg.id=s."companyVehicleDriverGrantId"
   AND cg.id=scc.b09_company_grant_only(s."userId",s."vehicleId",s."periodId",s."garageId")
   AND cg.accepted_at<=s."startedAt"
  JOIN scc."AppUser" u ON u.id=s."userId" AND u.status='ACTIVE'
  WHERE num_nonnulls(m.id,om.id,cg.id)=1 AND s."garageId"=z.garage_id AND s."startedAt"<=t.t AND t.t<s."endsAt" AND s."stoppedAt" IS NULL
  LIMIT 2
 ), exact_live AS (SELECT * FROM live WHERE (SELECT count(*) FROM live)=1)
 SELECT CASE WHEN (SELECT count(*) FROM authorized)<>1 THEN '{"status":"denied"}'::jsonb
 ELSE jsonb_build_object('status','ready','view','owner','scope',jsonb_build_object(
  'kind','COMPANY','scopeId',p_company,'vehicleId',p_vehicle,'periodId',p_period),
  'sharingState',CASE (SELECT count(*) FROM live) WHEN 0 THEN 'stopped' WHEN 1 THEN 'sharing' ELSE 'unknown' END,
  'latest',(SELECT jsonb_build_object(
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters")
  FROM exact_live s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id
  CROSS JOIN seconds t WHERE p."expiresAt">t.t AND p."receivedAt"<=t.t
    AND p."occurredAt">=s."startedAt" AND p."occurredAt"<s.live_end
    AND p."occurredAt"<=p."receivedAt"
  ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" LIMIT 1))
 || coalesce((SELECT jsonb_build_object('startedAt',to_char(l."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
  'endsAt',to_char(l.live_end AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) FROM exact_live l),'{}'::jsonb)
 END;
$map$;
CREATE FUNCTION scc.owner_position_history_grant_compatible(p_subject uuid, p_session uuid, p_vehicle uuid, p_period uuid, p_scope uuid, p_kind text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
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
 SELECT h.id,h."startedAt",h."endsAt",h."stoppedAt",least(h."endsAt",h."stoppedAt",i.ends_at,a."endsAt",cg.ends_at,cg.closed_at,d."expiresAt",n.t) AS end_at,
  CASE WHEN cg.id IS NULL THEN n.t-interval '24 hours' ELSE n.t-interval '7 days' END AS lower_bound,
  least(cg.ends_at,cg.closed_at) AS company_grant_cutoff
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
 LEFT JOIN scc."FleetOrganization" co ON co.id=p_scope AND co."garageId"=s.garage_id AND co.status='ACTIVE' AND p_kind='COMPANY'
 LEFT JOIN scc.company_vehicle_driver_grant cg ON cg.id=h."companyVehicleDriverGrantId" AND cg.organization_id=co.id
  AND cg.recipient_id=h."userId" AND cg.vehicle_id=h."vehicleId" AND cg.period_id=h."periodId"
  AND cg.accepted_at IS NOT NULL AND cg.accepted_at<=h."startedAt"
  AND (cg.ends_at IS NULL OR h."startedAt"<cg.ends_at) AND (cg.closed_at IS NULL OR h."startedAt"<cg.closed_at)
 CROSS JOIN instant n
 WHERE h."startedAt"<=n.t AND least(h."endsAt",h."stoppedAt",cg.ends_at,cg.closed_at)>CASE WHEN cg.id IS NULL THEN n.t-interval '24 hours' ELSE n.t-interval '7 days' END
 AND ((p_kind='PERSONAL' AND h."companyDriverAssignmentId" IS NULL AND h."companyOwnerMembershipId" IS NULL AND h."companyVehicleDriverGrantId" IS NULL
   AND ((h."userId"=s.owner_id AND h."guestInvitationId" IS NULL) OR i.id IS NOT NULL))
  OR (p_kind='COMPANY' AND h."guestInvitationId" IS NULL AND num_nonnulls(m.id,om.id,cg.id)=1))
),
limited AS MATERIALIZED (
 SELECT p.* FROM authorized_shares s JOIN scc."PersonalLocationPoint" p ON p."shareId"=s.id CROSS JOIN instant n
 WHERE p."expiresAt">n.t AND p."occurredAt">=s.lower_bound
 AND (s.company_grant_cutoff IS NULL OR (p."occurredAt"<s.company_grant_cutoff AND p."receivedAt"<s.company_grant_cutoff))
 AND p."occurredAt">=s."startedAt" AND p."occurredAt"<=s.end_at
 AND p."occurredAt"<=p."receivedAt" AND p."receivedAt"<=n.t
 ORDER BY p."occurredAt" DESC,p."receivedAt" DESC,p."eventId" DESC LIMIT 1500
),
recent_shares AS MATERIALIZED (
 SELECT s.id FROM authorized_shares s ORDER BY s."startedAt" DESC,s.id DESC LIMIT 1500
),
round_catalog AS MATERIALIZED (
 SELECT s.*,row_number() OVER (ORDER BY s."startedAt",s.id)::integer AS ordinal
 FROM authorized_shares s
 WHERE s.id IN (SELECT id FROM recent_shares UNION SELECT "shareId" FROM limited)
),
ordered AS (
 SELECT p.*,c.ordinal,lag(p."shareId") OVER w AS prior_share,lag(p."occurredAt") OVER w AS prior_time
 FROM limited p JOIN round_catalog c ON c.id=p."shareId" WINDOW w AS (ORDER BY p."occurredAt",p."receivedAt",p."eventId")
)
SELECT CASE WHEN (SELECT count(*) FROM owner_scope)<>1 THEN '{"status":"denied"}'::jsonb ELSE
 jsonb_build_object('status','ready','scope',jsonb_build_object('kind',p_kind,'vehicleId',p_vehicle,'periodId',p_period,'scopeId',p_scope),
 'rounds',coalesce((SELECT jsonb_agg(jsonb_build_object(
   'number',c.ordinal,
   'startedAt',to_char(c."startedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'endedAt',CASE WHEN c."stoppedAt"=c.end_at OR c.end_at<n.t THEN to_char(c.end_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') ELSE NULL END,
   'state',CASE WHEN c."stoppedAt"=c.end_at AND c."stoppedAt"<c."endsAt" THEN 'stopped'
                WHEN c.end_at<n.t OR c."endsAt"<=n.t THEN 'ended_without_stop'
                ELSE 'active' END,
   'partial',c."startedAt"<c.lower_bound OR (SELECT count(*) FROM limited)=1500)
   ORDER BY c.ordinal) FROM round_catalog c CROSS JOIN instant n),'[]'::jsonb),
 'points',coalesce((SELECT jsonb_agg(jsonb_build_object(
   'latitude',p.latitude,'longitude',p.longitude,'accuracyMeters',p."accuracyMeters",
   'occurredAt',to_char(p."occurredAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'receivedAt',to_char(p."receivedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'round',p.ordinal,
   'segmentStart',p."shareId" IS DISTINCT FROM p.prior_share OR p."occurredAt"-p.prior_time>interval '7 minutes')
   ORDER BY p."occurredAt",p."receivedAt",p."eventId") FROM ordered p),'[]'::jsonb)) END;
$function$;
REVOKE ALL ON FUNCTION scc.b09_company_grant_present(uuid,uuid,uuid,uuid),
 scc.b09_company_phone_location_grant_compatible(uuid,text,text,uuid,uuid,uuid,uuid,jsonb),
 scc.b09_company_driver_status_grant_compatible(uuid,uuid,uuid,uuid,uuid),
 scc.b09_company_owner_location_grant_compatible(uuid,uuid,uuid,uuid,uuid),
 scc.owner_position_history_grant_compatible(uuid,uuid,uuid,uuid,uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
