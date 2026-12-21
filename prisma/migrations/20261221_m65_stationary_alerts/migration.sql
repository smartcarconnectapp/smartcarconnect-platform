-- Stationary alerts: separate from route detection, off at deploy by default.
BEGIN;
CREATE TABLE scc.stationary_pref (
 period_id uuid PRIMARY KEY REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE CASCADE,
 threshold_minutes smallint NOT NULL CHECK (threshold_minutes BETWEEN 5 AND 120),
 enabled boolean NOT NULL, changed_at timestamptz NOT NULL
);
CREATE TABLE scc.stationary_episode (
 share_id uuid PRIMARY KEY REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 anchor_event_id uuid NOT NULL, last_at timestamptz NOT NULL, last_received timestamptz NOT NULL,
 alerted boolean NOT NULL DEFAULT false,
 FOREIGN KEY(share_id,anchor_event_id) REFERENCES scc."PersonalLocationPoint"("shareId","eventId") ON DELETE CASCADE
);
CREATE TABLE scc.stationary_notice (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 share_id uuid NOT NULL, anchor_event_id uuid NOT NULL,
 observed_minutes integer NOT NULL CHECK (observed_minutes BETWEEN 5 AND 480),
 observed_at timestamptz NOT NULL,
 UNIQUE(share_id,anchor_event_id),
 FOREIGN KEY(share_id,anchor_event_id) REFERENCES scc."PersonalLocationPoint"("shareId","eventId") ON DELETE CASCADE
);
CREATE INDEX stationary_notice_time_idx ON scc.stationary_notice(observed_at DESC);
ALTER TABLE scc.stationary_pref ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.stationary_episode ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.stationary_notice ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.stationary_pref OWNER TO scc_migration_login;
ALTER TABLE scc.stationary_episode OWNER TO scc_migration_login;
ALTER TABLE scc.stationary_notice OWNER TO scc_migration_login;
REVOKE ALL ON scc.stationary_pref,scc.stationary_episode,scc.stationary_notice FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.stationary_owner_scope(p_user uuid,p_vehicle uuid,p_period uuid,p_scope uuid,p_kind text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $owns$
 SELECT EXISTS(
  SELECT 1 FROM scc."VehicleOwnershipPeriod" o JOIN scc."Vehicle" v ON v.id=o."vehicleId" AND v."garageId"=o."garageId" AND v.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=o."garageId"
  WHERE o.id=p_period AND o."vehicleId"=p_vehicle AND o."endedAt" IS NULL AND o."startedAt"<=statement_timestamp()
  AND ((p_kind='PERSONAL' AND g.kind='PERSONAL' AND g.id=p_scope AND EXISTS(
   SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=p_user
    AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
  OR (p_kind='COMPANY' AND g.kind='ORGANIZATION' AND EXISTS(
   SELECT 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" m ON m."garageId"=f."garageId"
    WHERE f.id=p_scope AND f."garageId"=g.id AND f.status='ACTIVE' AND m."userId"=p_user
    AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))));
$owns$;

CREATE FUNCTION scc.stationary_after_fix() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $detect$
DECLARE h scc."PersonalLocationShare"%ROWTYPE; e scc.stationary_episode%ROWTYPE;
 a scc."PersonalLocationPoint"%ROWTYPE; pref scc.stationary_pref%ROWTYPE;
 dist double precision; minutes integer; t timestamptz:=NEW."receivedAt"; reset_episode boolean:=false;
BEGIN
 SELECT * INTO h FROM scc."PersonalLocationShare" WHERE id=NEW."shareId";
 IF NOT FOUND OR h."stoppedAt" IS NOT NULL OR h."endsAt"<=t OR NEW."occurredAt"<h."startedAt" OR NEW."occurredAt">t THEN RETURN NEW; END IF;
 -- Serialize preference changes against accepted fixes without affecting other vehicles.
 PERFORM pg_advisory_xact_lock(hashtextextended('scc-stationary:'||h."periodId"::text,0));
 SELECT * INTO pref FROM scc.stationary_pref WHERE period_id=h."periodId";
 IF pref.enabled IS FALSE THEN RETURN NEW; END IF;
 SELECT * INTO e FROM scc.stationary_episode WHERE share_id=h.id FOR UPDATE;
 IF e.share_id IS NOT NULL AND NEW."occurredAt"<=e.last_at THEN RETURN NEW; END IF;
 -- An old replay or low-accuracy fix must never accumulate evidence of a stop.
 IF NEW."accuracyMeters" NOT BETWEEN 1 AND 125 OR NEW."receivedAt"-NEW."occurredAt" NOT BETWEEN interval '0 seconds' AND interval '90 seconds' THEN
  DELETE FROM scc.stationary_episode WHERE share_id=h.id AND NOT alerted;
  RETURN NEW;
 END IF;
 IF pref.changed_at IS NOT NULL AND NEW."occurredAt"<pref.changed_at THEN RETURN NEW; END IF;
 IF e.share_id IS NULL OR (NOT e.alerted AND (NEW."occurredAt"-e.last_at>interval '7 minutes'
 OR NEW."receivedAt"-e.last_received>interval '7 minutes')) THEN reset_episode:=true;
 ELSE
  SELECT * INTO a FROM scc."PersonalLocationPoint" WHERE "shareId"=e.share_id AND "eventId"=e.anchor_event_id;
  IF NOT FOUND OR (pref.changed_at IS NOT NULL AND a."occurredAt"<pref.changed_at AND NOT e.alerted) THEN reset_episode:=true;
  ELSE
   dist:=12742000*asin(sqrt(least(1.0,
    power(sin(radians((NEW.latitude-a.latitude)::double precision)/2),2)
    +cos(radians(a.latitude::double precision))*cos(radians(NEW.latitude::double precision))
     *power(sin(radians((NEW.longitude-a.longitude)::double precision)/2),2))));
   reset_episode:=dist>greatest(35,least(125,(a."accuracyMeters"+NEW."accuracyMeters")/2));
  END IF;
 END IF;
 IF reset_episode THEN
  INSERT INTO scc.stationary_episode(share_id,anchor_event_id,last_at,last_received,alerted)
  VALUES(h.id,NEW."eventId",NEW."occurredAt",NEW."receivedAt",false)
  ON CONFLICT(share_id) DO UPDATE SET anchor_event_id=excluded.anchor_event_id,last_at=excluded.last_at,last_received=excluded.last_received,alerted=false;
  RETURN NEW;
 END IF;
 UPDATE scc.stationary_episode SET last_at=NEW."occurredAt",last_received=NEW."receivedAt" WHERE share_id=h.id;
 IF e.alerted THEN RETURN NEW; END IF;
 minutes:=floor(extract(epoch FROM NEW."occurredAt"-a."occurredAt")/60)::integer;
 IF minutes>=coalesce(pref.threshold_minutes,20) THEN
  INSERT INTO scc.stationary_notice(share_id,anchor_event_id,observed_at,observed_minutes)
   VALUES(h.id,a."eventId",NEW."occurredAt",minutes) ON CONFLICT(share_id,anchor_event_id) DO NOTHING;
  UPDATE scc.stationary_episode SET alerted=true WHERE share_id=h.id;
 END IF;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 -- An alert-processing failure must not reject an otherwise authorized GPS fix.
 RAISE LOG 'Stationary alert processing unavailable';
 RETURN NEW;
END $detect$;

CREATE TABLE scc.location_gap_notice (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 share_id uuid NOT NULL REFERENCES scc."PersonalLocationShare"(id) ON DELETE CASCADE,
 silence_from timestamptz NOT NULL,
 observed_at timestamptz NOT NULL,
 observed_minutes integer NOT NULL CHECK (observed_minutes BETWEEN 20 AND 480),
 UNIQUE(share_id,silence_from)
);
CREATE INDEX location_gap_notice_time_idx ON scc.location_gap_notice(observed_at DESC);
ALTER TABLE scc.location_gap_notice OWNER TO scc_migration_login;
ALTER TABLE scc.location_gap_notice ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.location_gap_notice FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Schedule separately from the insert-trigger. No writes or job installation during migration.
CREATE FUNCTION scc.stationary_scan_signal_gaps() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $scan$
DECLARE n integer; t timestamptz:=statement_timestamp();
BEGIN
 WITH active AS MATERIALIZED (
  SELECT h.id,h."startedAt" FROM scc."PersonalLocationShare" h
  JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."userId"=h."userId" AND d."revokedAt" IS NULL AND t<d."expiresAt"
  JOIN scc."AppUser" u ON u.id=h."userId" AND u.status='ACTIVE'
  JOIN scc."Vehicle" v ON v.id=h."vehicleId" AND v.status='ACTIVE' AND v."garageId"=h."garageId"
  JOIN scc."VehicleOwnershipPeriod" o ON o.id=h."periodId" AND o."vehicleId"=v.id AND o."garageId"=v."garageId" AND o."endedAt" IS NULL
  JOIN scc."Garage" g ON g.id=h."garageId"
  WHERE h."stoppedAt" IS NULL AND h."startedAt"<=t-interval '20 minutes' AND t<h."endsAt"
  AND ((g.kind='PERSONAL' AND
    ((h."guestInvitationId" IS NULL AND EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u.id AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
     OR (h."guestInvitationId" IS NOT NULL AND EXISTS(SELECT FROM scc.b09_personal_drive_invitation i
      JOIN scc."GarageMembership" m ON m."garageId"=i.garage_id AND m."userId"=i.owner_id
       AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
      WHERE i.id=h."guestInvitationId" AND i.owner_id=h."guestAudienceOwnerId" AND i.invitee_id=u.id
       AND i.vehicle_id=v.id AND i.period_id=o.id AND i.garage_id=g.id AND i.revoked_at IS NULL
       AND i.accepted_at<=t AND i.starts_at<=t AND (i.ends_at IS NULL OR i.ends_at>t)))))
   OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetOrganization" f WHERE f."garageId"=g.id AND f.status='ACTIVE')
    AND ((h."companyOwnerMembershipId" IS NOT NULL AND EXISTS(SELECT FROM scc."FleetMembership" om
     WHERE om.id=h."companyOwnerMembershipId" AND om."garageId"=g.id AND om."userId"=u.id
       AND om.role='OWNER' AND om.status='ACTIVE' AND om."revokedAt" IS NULL))
    OR (h."companyDriverAssignmentId" IS NOT NULL AND EXISTS(SELECT FROM scc."FleetDriverAssignment" a
     JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."garageId"=g.id AND m."userId"=u.id
       AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
     WHERE a.id=h."companyDriverAssignmentId" AND a."userId"=u.id AND a."vehicleId"=v.id AND a."periodId"=o.id
       AND a."ownedPeriodGarageId"=g.id AND a."garageId"=g.id AND a."fleetUseId" IS NULL AND a."revokedAt" IS NULL
       AND a."startsAt"<=t AND (a."endsAt" IS NULL OR a."endsAt">t))))))
  -- Stop/expiry are checked on the authoritative share, not inferred from the last marker.
  FOR SHARE OF h SKIP LOCKED
 ), silent AS MATERIALIZED (
  SELECT a.id,greatest(a."startedAt",(SELECT max("receivedAt") FROM scc."PersonalLocationPoint" p WHERE p."shareId"=a.id)) AS last_signal
  FROM active a
 )
 INSERT INTO scc.location_gap_notice(share_id,silence_from,observed_at,observed_minutes)
 SELECT s.id,s.last_signal,t,least(480,floor(extract(epoch FROM t-s.last_signal)/60)::integer)
 FROM silent s WHERE s.last_signal<=t-interval '20 minutes'
 ON CONFLICT(share_id,silence_from) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;
 DELETE FROM scc.location_gap_notice g WHERE g.id IN (
  SELECT id FROM scc.location_gap_notice WHERE observed_at<t-interval '720 hours' ORDER BY observed_at LIMIT 1000
 );
 RETURN n;
END $scan$;
ALTER FUNCTION scc.stationary_scan_signal_gaps() OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.stationary_scan_signal_gaps() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.owner_stationary_alerts(p_subject uuid,p_session uuid,p_kind text,p_vehicle uuid,p_period uuid,p_scope uuid,p_action text,p_threshold integer,p_enabled boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $owner$
DECLARE u uuid; opt scc.stationary_pref%ROWTYPE; events jsonb;
BEGIN
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='inbox' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'label',q.label,'kind',q.kind,'observedMinutes',q.observed_minutes,'observedAt',to_char(q.observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY q.observed_at DESC),'[]'::jsonb) INTO events
  FROM (
   SELECT n.id,n.kind,n.observed_at,n.observed_minutes,
    left(coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถของคุณ'),100) label
   FROM (
    SELECT id,share_id,observed_at,observed_minutes,'stationary'::text kind FROM scc.stationary_notice
    UNION ALL
    SELECT id,share_id,observed_at,observed_minutes,'signal_lost'::text kind FROM scc.location_gap_notice
   ) n JOIN scc."PersonalLocationShare" h ON h.id=n.share_id
   JOIN scc."Vehicle" v ON v.id=h."vehicleId"
   JOIN scc."Garage" g ON g.id=h."garageId"
   LEFT JOIN scc."FleetOrganization" f ON f."garageId"=g.id AND f.status='ACTIVE'
   JOIN scc."DurableAndroidDevice" d ON d.id=h."deviceId" AND d."revokedAt" IS NULL
   WHERE n.observed_at>=statement_timestamp()-interval '24 hours'
    AND ((g.kind='PERSONAL' AND (h."guestInvitationId" IS NULL OR h."guestAudienceOwnerId"=u) AND scc.stationary_owner_scope(u,h."vehicleId",h."periodId",g.id,'PERSONAL'))
     OR (g.kind='ORGANIZATION' AND scc.stationary_owner_scope(u,h."vehicleId",h."periodId",f.id,'COMPANY')))
   ORDER BY n.observed_at DESC,n.id LIMIT 20
  ) q;
  RETURN jsonb_build_object('status','ready','events',events);
 END IF;
 IF p_action IS NULL OR p_action NOT IN ('get','set') THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='set' THEN
  IF p_threshold IS NULL OR p_threshold NOT BETWEEN 5 AND 120 OR p_enabled IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-stationary:'||p_period::text,0));
  IF NOT scc.stationary_owner_scope(u,p_vehicle,p_period,p_scope,p_kind) THEN RETURN '{"status":"denied"}'; END IF;
  INSERT INTO scc.stationary_pref AS old(period_id,threshold_minutes,enabled,changed_at) VALUES(p_period,p_threshold,p_enabled,clock_timestamp())
   ON CONFLICT(period_id) DO UPDATE SET threshold_minutes=excluded.threshold_minutes,enabled=excluded.enabled,changed_at=excluded.changed_at
   WHERE (old.threshold_minutes,old.enabled) IS DISTINCT FROM (excluded.threshold_minutes,excluded.enabled);
 END IF;
 SELECT * INTO opt FROM scc.stationary_pref WHERE period_id=p_period;
 RETURN jsonb_build_object('status','ready','thresholdMinutes',coalesce(opt.threshold_minutes,20),'enabled',coalesce(opt.enabled,true));
END $owner$;

ALTER FUNCTION scc.stationary_owner_scope(uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.stationary_after_fix() OWNER TO scc_migration_login;
ALTER FUNCTION scc.owner_stationary_alerts(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.stationary_owner_scope(uuid,uuid,uuid,uuid,text),scc.stationary_after_fix(),scc.owner_stationary_alerts(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER scc_stationary_after_accepted_fix AFTER INSERT ON scc."PersonalLocationPoint"
 FOR EACH ROW EXECUTE FUNCTION scc.stationary_after_fix();
ALTER TABLE scc."PersonalLocationPoint" DISABLE TRIGGER scc_stationary_after_accepted_fix;
COMMIT;
