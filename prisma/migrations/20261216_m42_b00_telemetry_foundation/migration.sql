-- B00 physical baseline candidate. Closed by default; no ingestion/read grants or production activation.
BEGIN;
SET LOCAL search_path = pg_catalog, extensions;
CREATE TYPE scc."TelemetrySourceKind" AS ENUM ('HARDWARE','COMPANY_PHONE','PERSONAL_PHONE');
CREATE TABLE scc."TelemetryHardwareApproval" (
  "id" uuid PRIMARY KEY,
  "manufacturer" varchar(100) NOT NULL,
  "modelCode" varchar(100) NOT NULL,
  "firmwareVersion" varchar(100) NOT NULL,
  "protocolVersion" varchar(100) NOT NULL,
  "approvedById" uuid NOT NULL,
  "approvedAt" timestamptz(3) NOT NULL,
  "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_telemetryhardwareapproval_u1 UNIQUE ("manufacturer","modelCode","firmwareVersion","protocolVersion"),
  CONSTRAINT b00_telemetryhardwareapproval_ck1 CHECK ("revokedAt" IS NULL OR "revokedAt">="approvedAt"),
  CONSTRAINT b00_telemetryhardwareapproval_approvedby_fk FOREIGN KEY ("approvedById") REFERENCES scc."AppUser" ("id") ON DELETE RESTRICT ON UPDATE RESTRICT
);

CREATE TABLE scc."TelemetrySource" (
  "id" uuid PRIMARY KEY,
  "garageId" uuid NOT NULL,
  "sourceKind" scc."TelemetrySourceKind" NOT NULL,
  "hardwareApprovalId" uuid,
  "enrolledById" uuid NOT NULL,
  "enrolledAt" timestamptz(3) NOT NULL,
  "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_telemetrysource_u1 UNIQUE ("id","garageId","sourceKind"),
  CONSTRAINT b00_telemetrysource_ck1 CHECK (("sourceKind"='HARDWARE')=("hardwareApprovalId" IS NOT NULL)),
  CONSTRAINT b00_telemetrysource_ck2 CHECK ("revokedAt" IS NULL OR "revokedAt">="enrolledAt"),
  CONSTRAINT b00_telemetrysource_organization_fk FOREIGN KEY ("garageId") REFERENCES scc."FleetOrganization" ("garageId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetrysource_hardwareapproval_fk FOREIGN KEY ("hardwareApprovalId") REFERENCES scc."TelemetryHardwareApproval" ("id") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetrysource_enrolledby_fk FOREIGN KEY ("enrolledById") REFERENCES scc."AppUser" ("id") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_telemetrysource_i1 ON scc."TelemetrySource" ("garageId","sourceKind");
CREATE TABLE scc."TelemetryCredential" (
  "id" uuid PRIMARY KEY,
  "sourceId" uuid NOT NULL,
  "garageId" uuid NOT NULL,
  "sourceKind" scc."TelemetrySourceKind" NOT NULL,
  "keyRef" varchar(160) NOT NULL,
  "validFrom" timestamptz(3) NOT NULL,
  "validUntil" timestamptz(3) NOT NULL,
  "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_telemetrycredential_u1 UNIQUE ("id","sourceId","garageId","sourceKind"),
  CONSTRAINT b00_telemetrycredential_u2 UNIQUE ("keyRef"),
  CONSTRAINT b00_telemetrycredential_ck1 CHECK (length(btrim("keyRef"))>0),
  CONSTRAINT b00_telemetrycredential_ck2 CHECK ("validUntil">"validFrom"),
  CONSTRAINT b00_telemetrycredential_ck3 CHECK ("revokedAt" IS NULL OR "revokedAt">="validFrom"),
  CONSTRAINT b00_telemetrycredential_source_fk FOREIGN KEY ("sourceId","garageId","sourceKind") REFERENCES scc."TelemetrySource" ("id","garageId","sourceKind") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_telemetrycredential_i1 ON scc."TelemetryCredential" ("sourceId","validUntil");
CREATE TABLE scc."TelemetryBinding" (
  "id" uuid PRIMARY KEY,
  "sourceId" uuid NOT NULL,
  "garageId" uuid NOT NULL,
  "sourceKind" scc."TelemetrySourceKind" NOT NULL,
  "vehicleId" uuid NOT NULL,
  "periodId" uuid NOT NULL,
  "ownershipGarageId" uuid NOT NULL,
  "fleetUseId" uuid,
  "boundById" uuid NOT NULL,
  "startsAt" timestamptz(3) NOT NULL,
  "endsAt" timestamptz(3),
  "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_telemetrybinding_u1 UNIQUE ("id","sourceId","garageId","sourceKind","vehicleId","periodId"),
  CONSTRAINT b00_telemetrybinding_ck1 CHECK (("fleetUseId" IS NULL)=("garageId"="ownershipGarageId")),
  CONSTRAINT b00_telemetrybinding_ck2 CHECK ("endsAt" IS NULL OR "endsAt">"startsAt"),
  CONSTRAINT b00_telemetrybinding_ck3 CHECK ("revokedAt" IS NULL OR "revokedAt">="startsAt"),
  CONSTRAINT b00_telemetrybinding_source_fk FOREIGN KEY ("sourceId","garageId","sourceKind") REFERENCES scc."TelemetrySource" ("id","garageId","sourceKind") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetrybinding_period_fk FOREIGN KEY ("periodId","vehicleId","ownershipGarageId") REFERENCES scc."VehicleOwnershipPeriod" ("id","vehicleId","garageId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetrybinding_fleetuse_fk FOREIGN KEY ("fleetUseId","garageId","vehicleId","periodId") REFERENCES scc."FleetVehicleUse" ("id","garageId","vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetrybinding_boundby_fk FOREIGN KEY ("boundById") REFERENCES scc."AppUser" ("id") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_telemetrybinding_i1 ON scc."TelemetryBinding" ("vehicleId","periodId","startsAt");
CREATE INDEX b00_telemetrybinding_i2 ON scc."TelemetryBinding" ("garageId","startsAt");
CREATE TABLE scc."TrackingPolicyRevision" (
  "id" uuid PRIMARY KEY,
  "garageId" uuid NOT NULL,
  "revision" integer NOT NULL,
  "timeZone" varchar(100) NOT NULL,
  "retentionSeconds" integer NOT NULL,
  "maxDelaySeconds" integer NOT NULL,
  "movingIntervalSeconds" integer NOT NULL,
  "stationaryIntervalSeconds" integer NOT NULL,
  "effectiveFrom" timestamptz(3) NOT NULL,
  "effectiveUntil" timestamptz(3),
  "revokedAt" timestamptz(3),
  "createdById" uuid NOT NULL,
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_trackingpolicyrevision_u1 UNIQUE ("id","garageId"),
  CONSTRAINT b00_trackingpolicyrevision_u2 UNIQUE ("garageId","revision"),
  CONSTRAINT b00_policy_sampling_ck CHECK ("maxDelaySeconds">=0 AND "maxDelaySeconds"<"retentionSeconds" AND "movingIntervalSeconds">0 AND "stationaryIntervalSeconds">="movingIntervalSeconds"),
  CONSTRAINT b00_trackingpolicyrevision_ck1 CHECK ("revision">0),
  CONSTRAINT b00_trackingpolicyrevision_ck2 CHECK ("retentionSeconds">0),
  CONSTRAINT b00_trackingpolicyrevision_ck3 CHECK ("effectiveUntil" IS NULL OR "effectiveUntil">"effectiveFrom"),
  CONSTRAINT b00_trackingpolicyrevision_ck4 CHECK ("revokedAt" IS NULL OR "revokedAt">="effectiveFrom"),
  CONSTRAINT b00_trackingpolicyrevision_organization_fk FOREIGN KEY ("garageId") REFERENCES scc."FleetOrganization" ("garageId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_trackingpolicyrevision_createdby_fk FOREIGN KEY ("createdById") REFERENCES scc."AppUser" ("id") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_trackingpolicyrevision_i1 ON scc."TrackingPolicyRevision" ("garageId","effectiveFrom");
CREATE TABLE scc."TrackingWorkWindow" (
  "id" uuid PRIMARY KEY,
  "policyId" uuid NOT NULL,
  "garageId" uuid NOT NULL,
  "driverAssignmentId" uuid NOT NULL,
  "vehicleId" uuid NOT NULL,
  "periodId" uuid NOT NULL,
  "userId" uuid NOT NULL,
  "startsAt" timestamptz(3) NOT NULL,
  "endsAt" timestamptz(3) NOT NULL,
  "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_trackingworkwindow_u1 UNIQUE ("id","garageId","driverAssignmentId","vehicleId","periodId","userId"),
  CONSTRAINT b00_trackingworkwindow_ck1 CHECK ("endsAt">"startsAt"),
  CONSTRAINT b00_trackingworkwindow_ck2 CHECK ("revokedAt" IS NULL OR "revokedAt">="startsAt"),
  CONSTRAINT b00_trackingworkwindow_policy_fk FOREIGN KEY ("policyId","garageId") REFERENCES scc."TrackingPolicyRevision" ("id","garageId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_trackingworkwindow_assignment_fk FOREIGN KEY ("driverAssignmentId","vehicleId","periodId","userId") REFERENCES scc."FleetDriverAssignment" ("id","vehicleId","periodId","userId") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_trackingworkwindow_i1 ON scc."TrackingWorkWindow" ("garageId","userId","startsAt");
CREATE TABLE scc."MobileTrackingSession" (
  "id" uuid PRIMARY KEY,
  "bindingId" uuid NOT NULL,
  "sourceId" uuid NOT NULL,
  "garageId" uuid NOT NULL,
  "sourceKind" scc."TelemetrySourceKind" NOT NULL,
  "vehicleId" uuid NOT NULL,
  "periodId" uuid NOT NULL,
  "windowId" uuid NOT NULL,
  "driverAssignmentId" uuid NOT NULL,
  "userId" uuid NOT NULL,
  "consentId" uuid,
  "permissionGrantedAt" timestamptz(3) NOT NULL,
  "startsAt" timestamptz(3) NOT NULL,
  "endsAt" timestamptz(3) NOT NULL,
  "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_mobiletrackingsession_u1 UNIQUE ("id","bindingId","sourceId","garageId","sourceKind","vehicleId","periodId"),
  CONSTRAINT b00_mobiletrackingsession_ck1 CHECK ("sourceKind"<>'HARDWARE'),
  CONSTRAINT b00_mobiletrackingsession_ck2 CHECK ("sourceKind"<>'PERSONAL_PHONE' OR "consentId" IS NOT NULL),
  CONSTRAINT b00_mobiletrackingsession_ck3 CHECK ("permissionGrantedAt"<="startsAt"),
  CONSTRAINT b00_mobiletrackingsession_ck4 CHECK ("endsAt">"startsAt"),
  CONSTRAINT b00_mobiletrackingsession_ck5 CHECK ("revokedAt" IS NULL OR "revokedAt">="startsAt"),
  CONSTRAINT b00_mobiletrackingsession_binding_fk FOREIGN KEY ("bindingId","sourceId","garageId","sourceKind","vehicleId","periodId") REFERENCES scc."TelemetryBinding" ("id","sourceId","garageId","sourceKind","vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_mobiletrackingsession_window_fk FOREIGN KEY ("windowId","garageId","driverAssignmentId","vehicleId","periodId","userId") REFERENCES scc."TrackingWorkWindow" ("id","garageId","driverAssignmentId","vehicleId","periodId","userId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_mobiletrackingsession_consent_fk FOREIGN KEY ("consentId","userId") REFERENCES scc."Consent" ("id","userId") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_mobiletrackingsession_i1 ON scc."MobileTrackingSession" ("userId","startsAt");
CREATE INDEX b00_mobiletrackingsession_i2 ON scc."MobileTrackingSession" ("sourceId","startsAt");
CREATE TABLE scc."HardwareTrackingWindow" (
  "id" uuid PRIMARY KEY,
  "bindingId" uuid NOT NULL, "sourceId" uuid NOT NULL, "garageId" uuid NOT NULL,
  "sourceKind" scc."TelemetrySourceKind" NOT NULL, "vehicleId" uuid NOT NULL, "periodId" uuid NOT NULL,
  "policyId" uuid NOT NULL, "authorizedById" uuid NOT NULL, purpose varchar(100) NOT NULL,
  "startsAt" timestamptz(3) NOT NULL, "endsAt" timestamptz(3) NOT NULL, "revokedAt" timestamptz(3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_hardwarewindow_scope_key UNIQUE ("id","bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","policyId"),
  CONSTRAINT b00_hardwarewindow_binding_fk FOREIGN KEY ("bindingId","sourceId","garageId","sourceKind","vehicleId","periodId") REFERENCES scc."TelemetryBinding" ("id","sourceId","garageId","sourceKind","vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_hardwarewindow_policy_fk FOREIGN KEY ("policyId","garageId") REFERENCES scc."TrackingPolicyRevision" ("id","garageId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_hardwarewindow_actor_fk FOREIGN KEY ("authorizedById") REFERENCES scc."AppUser" ("id") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_hardwarewindow_ck CHECK ("sourceKind"='HARDWARE' AND length(btrim(purpose))>0 AND "endsAt">"startsAt" AND ("revokedAt" IS NULL OR "revokedAt">="startsAt"))
);
CREATE INDEX b00_hardwarewindow_source_time_idx ON scc."HardwareTrackingWindow" ("sourceId","startsAt");
ALTER TABLE scc."HardwareTrackingWindow" ADD CONSTRAINT b00_hardwarewindow_no_overlap EXCLUDE USING gist ("sourceId" WITH =, tstzrange("startsAt",LEAST("endsAt","revokedAt"),'[)') WITH &&);
CREATE TABLE scc."TelemetryObservation" (
  "id" uuid PRIMARY KEY,
  "bindingId" uuid NOT NULL,
  "sourceId" uuid NOT NULL,
  "garageId" uuid NOT NULL,
  "sourceKind" scc."TelemetrySourceKind" NOT NULL,
  "vehicleId" uuid NOT NULL,
  "periodId" uuid NOT NULL,
  "credentialId" uuid NOT NULL,
  "mobileSessionId" uuid,
  "hardwareWindowId" uuid,
  "policyId" uuid NOT NULL,
  "producerEventId" varchar(128) NOT NULL,
  "occurredAt" timestamptz(3) NOT NULL,
  "receivedAt" timestamptz(3) NOT NULL,
  "expiresAt" timestamptz(3) NOT NULL,
  "latitude" numeric(9,6) NOT NULL,
  "longitude" numeric(9,6) NOT NULL,
  "accuracyMeters" numeric(10,2),
  "speedMps" numeric(10,3),
  "headingDegrees" numeric(6,3),
  "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT b00_telemetryobservation_u1 UNIQUE ("sourceId","producerEventId"),
  CONSTRAINT b00_telemetryobservation_ck1 CHECK (length(btrim("producerEventId"))>0),
  CONSTRAINT b00_telemetryobservation_ck2 CHECK ((("sourceKind"='HARDWARE') AND "mobileSessionId" IS NULL AND "hardwareWindowId" IS NOT NULL) OR ("sourceKind"<>'HARDWARE' AND "mobileSessionId" IS NOT NULL AND "hardwareWindowId" IS NULL)),
  CONSTRAINT b00_telemetryobservation_ck3 CHECK ("occurredAt"<="receivedAt" AND "expiresAt">"receivedAt"),
  CONSTRAINT b00_telemetryobservation_ck4 CHECK (latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180),
  CONSTRAINT b00_telemetryobservation_ck5 CHECK ("accuracyMeters" IS NULL OR "accuracyMeters">=0),
  CONSTRAINT b00_telemetryobservation_ck6 CHECK ("speedMps" IS NULL OR "speedMps">=0),
  CONSTRAINT b00_telemetryobservation_ck7 CHECK ("headingDegrees" IS NULL OR ("headingDegrees">=0 AND "headingDegrees"<360)),
  CONSTRAINT b00_telemetryobservation_binding_fk FOREIGN KEY ("bindingId","sourceId","garageId","sourceKind","vehicleId","periodId") REFERENCES scc."TelemetryBinding" ("id","sourceId","garageId","sourceKind","vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetryobservation_credential_fk FOREIGN KEY ("credentialId","sourceId","garageId","sourceKind") REFERENCES scc."TelemetryCredential" ("id","sourceId","garageId","sourceKind") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_observation_policy_fk FOREIGN KEY ("policyId","garageId") REFERENCES scc."TrackingPolicyRevision" ("id","garageId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_observation_hardwarewindow_fk FOREIGN KEY ("hardwareWindowId","bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","policyId") REFERENCES scc."HardwareTrackingWindow" ("id","bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","policyId") ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT b00_telemetryobservation_mobilesession_fk FOREIGN KEY ("mobileSessionId","bindingId","sourceId","garageId","sourceKind","vehicleId","periodId") REFERENCES scc."MobileTrackingSession" ("id","bindingId","sourceId","garageId","sourceKind","vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX b00_telemetryobservation_i1 ON scc."TelemetryObservation" ("garageId","vehicleId","periodId","occurredAt");
CREATE INDEX b00_telemetryobservation_i2 ON scc."TelemetryObservation" ("sourceId","occurredAt");
CREATE INDEX b00_telemetryobservation_i3 ON scc."TelemetryObservation" ("expiresAt");

-- One nonoverlapping effective vehicle binding per source; revoke truncates the effective interval.
ALTER TABLE scc."TelemetryBinding" ADD CONSTRAINT b00_binding_no_overlap
 EXCLUDE USING gist ("sourceId" WITH =, tstzrange("startsAt", LEAST("endsAt","revokedAt"), '[)') WITH &&);
ALTER TABLE scc."MobileTrackingSession" ADD CONSTRAINT b00_session_no_overlap
 EXCLUDE USING gist ("sourceId" WITH =, tstzrange("startsAt", LEAST("endsAt","revokedAt"), '[)') WITH &&);
ALTER TABLE scc."TrackingPolicyRevision" ADD CONSTRAINT b00_policy_no_overlap
 EXCLUDE USING gist ("garageId" WITH =, tstzrange("effectiveFrom",LEAST("effectiveUntil","revokedAt"),'[)') WITH &&);
-- Baseline relational/temporal checks supplement composite foreign keys. No API writer is activated.
CREATE FUNCTION scc.b00_check_tracking_window() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT EXISTS (
   SELECT 1 FROM scc."FleetDriverAssignment" a JOIN scc."TrackingPolicyRevision" p ON p.id=NEW."policyId" AND p."garageId"=NEW."garageId"
   WHERE a.id=NEW."driverAssignmentId" AND a."garageId"=NEW."garageId" AND a."vehicleId"=NEW."vehicleId" AND a."periodId"=NEW."periodId" AND a."userId"=NEW."userId"
   AND NEW."startsAt">=a."startsAt" AND (a."endsAt" IS NULL OR NEW."endsAt"<=a."endsAt")
   AND (a."revokedAt" IS NULL OR NEW."endsAt"<=a."revokedAt")
   AND NEW."startsAt">=p."effectiveFrom" AND (p."effectiveUntil" IS NULL OR NEW."endsAt"<=p."effectiveUntil")
   AND (p."revokedAt" IS NULL OR NEW."endsAt"<=p."revokedAt")
 ) THEN RAISE EXCEPTION 'invalid tracking work window scope' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER b00_window_scope BEFORE INSERT OR UPDATE OF "policyId","garageId","driverAssignmentId","vehicleId","periodId","userId","startsAt","endsAt" ON scc."TrackingWorkWindow"
 FOR EACH ROW EXECUTE FUNCTION scc.b00_check_tracking_window();
CREATE FUNCTION scc.b00_check_mobile_session() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT EXISTS (
 SELECT 1 FROM scc."TrackingWorkWindow" w
 JOIN scc."FleetDriverAssignment" a ON a.id=w."driverAssignmentId"
 JOIN scc."TelemetryBinding" b ON b.id=NEW."bindingId"
 WHERE w.id=NEW."windowId" AND a."garageId"=NEW."garageId"
 AND a."fleetUseId" IS NOT DISTINCT FROM b."fleetUseId"
 AND NEW."startsAt">=w."startsAt" AND NEW."endsAt"<=w."endsAt"
 AND (w."revokedAt" IS NULL OR NEW."endsAt"<=w."revokedAt")
 AND NEW."startsAt">=b."startsAt" AND (b."endsAt" IS NULL OR NEW."endsAt"<=b."endsAt")
 AND (b."revokedAt" IS NULL OR NEW."endsAt"<=b."revokedAt")
 AND (NEW."consentId" IS NULL OR EXISTS(SELECT 1 FROM scc."Consent" c WHERE c.id=NEW."consentId" AND c."userId"=NEW."userId" AND c.purpose='PHASE2_LOCATION_WORK_TIME' AND c."grantedAt"<=NEW."startsAt" AND (c."revokedAt" IS NULL OR NEW."endsAt"<=c."revokedAt")))
 ) THEN RAISE EXCEPTION 'invalid mobile tracking session scope' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER b00_session_scope BEFORE INSERT OR UPDATE OF "bindingId","windowId","garageId","driverAssignmentId","userId","consentId","startsAt","endsAt" ON scc."MobileTrackingSession"
 FOR EACH ROW EXECUTE FUNCTION scc.b00_check_mobile_session();
-- This is not the future authenticated ingress writer. Retention and temporal integrity are enforced on candidate inserts;
-- no role may call a public ingress or read raw coordinates. B01 must implement actual authentication, lock/revocation
-- fencing, server receipt time, permissions, approved lateness/retention policy and transactional idempotent handling.
CREATE FUNCTION scc.b00_check_observation_scope() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT EXISTS (
 SELECT 1 FROM scc."TelemetryBinding" b
 JOIN scc."TelemetrySource" s ON s.id=b."sourceId"
 JOIN scc."TelemetryCredential" c ON c.id=NEW."credentialId" AND c."sourceId"=s.id
 JOIN scc."VehicleOwnershipPeriod" p ON p.id=b."periodId" AND p."vehicleId"=b."vehicleId"
 JOIN scc."Vehicle" v ON v.id=b."vehicleId" AND v.status='ACTIVE' AND v."garageId"=p."garageId"
 JOIN scc."FleetOrganization" f ON f."garageId"=b."garageId" AND f.status='ACTIVE'
 JOIN scc."TrackingPolicyRevision" pol ON pol.id=NEW."policyId" AND pol."garageId"=b."garageId"
 WHERE b.id=NEW."bindingId" AND NEW."occurredAt">=b."startsAt" AND NEW."occurredAt">=p."startedAt"
 AND pol."revokedAt" IS NULL AND NEW."occurredAt">=pol."effectiveFrom"
 AND (pol."effectiveUntil" IS NULL OR NEW."receivedAt"<pol."effectiveUntil")
 AND NEW."receivedAt"<=NEW."occurredAt"+make_interval(secs=>pol."maxDelaySeconds")
 AND NEW."expiresAt"<=NEW."occurredAt"+make_interval(secs=>pol."retentionSeconds")
 AND p."endedAt" IS NULL AND b."revokedAt" IS NULL AND s."revokedAt" IS NULL AND c."revokedAt" IS NULL
 AND NEW."occurredAt">=s."enrolledAt" AND NEW."occurredAt">=c."validFrom" AND NEW."receivedAt"<c."validUntil"
 AND (b."endsAt" IS NULL OR NEW."receivedAt"<b."endsAt")
 AND (b."fleetUseId" IS NULL OR EXISTS(SELECT 1 FROM scc."FleetVehicleUse" u WHERE u.id=b."fleetUseId" AND u."revokedAt" IS NULL AND NEW."occurredAt">=u."startsAt" AND (u."endsAt" IS NULL OR NEW."receivedAt"<u."endsAt")))
 AND (s."sourceKind"<>'HARDWARE' OR EXISTS(SELECT 1 FROM scc."TelemetryHardwareApproval" h WHERE h.id=s."hardwareApprovalId" AND h."approvedAt"<=NEW."occurredAt" AND h."revokedAt" IS NULL))
 AND (s."sourceKind"<>'HARDWARE' OR EXISTS(
 SELECT 1 FROM scc."HardwareTrackingWindow" hw WHERE hw.id=NEW."hardwareWindowId" AND hw."policyId"=pol.id
 AND hw."revokedAt" IS NULL AND NEW."occurredAt">=hw."startsAt" AND NEW."receivedAt"<hw."endsAt"
 ))
 AND (s."sourceKind"='HARDWARE' OR EXISTS(
   SELECT 1 FROM scc."MobileTrackingSession" m
   JOIN scc."TrackingWorkWindow" w ON w.id=m."windowId"
   JOIN scc."TrackingPolicyRevision" r ON r.id=w."policyId"
   JOIN scc."FleetDriverAssignment" a ON a.id=m."driverAssignmentId" AND a."garageId"=b."garageId"
   JOIN scc."FleetMembership" fm ON fm.id=a."membershipId" AND fm."garageId"=a."garageId" AND fm."userId"=a."userId"
   JOIN scc."AppUser" au ON au.id=a."userId" AND au.status='ACTIVE'
   WHERE m.id=NEW."mobileSessionId" AND r.id=pol.id AND m."revokedAt" IS NULL AND w."revokedAt" IS NULL AND r."revokedAt" IS NULL
   AND a."revokedAt" IS NULL AND fm.status='ACTIVE' AND fm.role='DRIVER' AND fm."revokedAt" IS NULL
   AND NEW."occurredAt">=m."startsAt" AND NEW."receivedAt"<m."endsAt"
   AND NEW."occurredAt">=w."startsAt" AND NEW."receivedAt"<w."endsAt"
   AND NEW."occurredAt">=r."effectiveFrom" AND (r."effectiveUntil" IS NULL OR NEW."receivedAt"<r."effectiveUntil")
   AND NEW."occurredAt">=a."startsAt" AND (a."endsAt" IS NULL OR NEW."receivedAt"<a."endsAt")
   AND NEW."expiresAt"<=NEW."occurredAt"+make_interval(secs=>r."retentionSeconds")
   AND (m."consentId" IS NULL OR EXISTS(SELECT 1 FROM scc."Consent" co WHERE co.id=m."consentId" AND co."userId"=m."userId" AND co.purpose='PHASE2_LOCATION_WORK_TIME' AND co."revokedAt" IS NULL AND co."grantedAt"<=NEW."occurredAt"))
 ))
 ) THEN RAISE EXCEPTION 'invalid telemetry observation scope' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER b00_observation_scope BEFORE INSERT ON scc."TelemetryObservation"
 FOR EACH ROW EXECUTE FUNCTION scc.b00_check_observation_scope();
CREATE FUNCTION scc.b00_observation_immutable() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN RAISE EXCEPTION 'telemetry observation is immutable' USING ERRCODE='23514'; END $$;
CREATE TRIGGER b00_observation_no_update BEFORE UPDATE ON scc."TelemetryObservation" FOR EACH ROW EXECUTE FUNCTION scc.b00_observation_immutable();
ALTER TABLE scc."TelemetryHardwareApproval" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TelemetryHardwareApproval" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."TelemetrySource" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TelemetrySource" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."TelemetryCredential" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TelemetryCredential" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."TelemetryBinding" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TelemetryBinding" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."TrackingPolicyRevision" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TrackingPolicyRevision" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."TrackingWorkWindow" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TrackingWorkWindow" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."MobileTrackingSession" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."MobileTrackingSession" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."HardwareTrackingWindow" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."HardwareTrackingWindow" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."TelemetryObservation" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."TelemetryObservation" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
REVOKE ALL ON TYPE scc."TelemetrySourceKind" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
REVOKE ALL ON FUNCTION scc.b00_check_tracking_window() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
REVOKE ALL ON FUNCTION scc.b00_check_mobile_session() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
REVOKE ALL ON FUNCTION scc.b00_check_observation_scope() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
REVOKE ALL ON FUNCTION scc.b00_observation_immutable() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Optional local runtime role may not exist on hosted baseline. Do not modify roles or privileges outside B00.
DO $$ DECLARE t text; BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN
 FOREACH t IN ARRAY ARRAY['TelemetryHardwareApproval','TelemetrySource','TelemetryCredential','TelemetryBinding','TrackingPolicyRevision','TrackingWorkWindow','MobileTrackingSession','TelemetryObservation','HardwareTrackingWindow'] LOOP EXECUTE format('REVOKE ALL ON scc.%I FROM scc_runtime',t); END LOOP;
 REVOKE ALL ON TYPE scc."TelemetrySourceKind" FROM scc_runtime;
 REVOKE ALL ON FUNCTION scc.b00_check_tracking_window() FROM scc_runtime;
 REVOKE ALL ON FUNCTION scc.b00_check_mobile_session() FROM scc_runtime;
 REVOKE ALL ON FUNCTION scc.b00_check_observation_scope() FROM scc_runtime;
 REVOKE ALL ON FUNCTION scc.b00_observation_immutable() FROM scc_runtime;
 END IF;
END $$;
COMMIT;
