-- B09 Staging Vigo owner live-location query (candidate only).
-- No grants, migration, writer, provisioning or GPS startup is in this file.
-- Bind $1/$2 from the verified web session, $3 from the server's approved phone work session.
-- Run only through a future, separately scoped Staging reader. Never accept $3 from the browser.
WITH permit AS MATERIALIZED (
 SELECT 1 FROM scc.b09_durable_gps_admission(
  $1::uuid,$2::uuid,'56e64323-fd12-4e67-b199-11825618b18c'::uuid,
  '48932c9c-9bce-448c-ad1a-5839ab0f8017'::uuid,'41226043-0ea4-4b0c-b740-9f8209b70a07'::uuid
 ) WHERE may_read_precise AND scope_kind='PERSONAL' AND access_basis='VEHICLE_OWNER'
), open_work AS MATERIALIZED (
 SELECT m.id,m."bindingId",m."sourceId",m."vehicleId",m."periodId",m."garageId",m."startsAt",m."endsAt",
   statement_timestamp() AS checked_at
 FROM permit
 JOIN scc."AppUser" u ON u."authSubject"=$1::uuid AND u.status='ACTIVE'
 JOIN scc."MobileTrackingSession" m ON m.id=$3::uuid AND m."userId"=u.id
 JOIN scc."Consent" c ON c.id=m."consentId" AND c."userId"=m."userId"
 JOIN scc."TelemetryBinding" b ON b.id=m."bindingId" AND b."sourceId"=m."sourceId"
   AND b."vehicleId"=m."vehicleId" AND b."periodId"=m."periodId" AND b."garageId"=m."garageId"
 JOIN scc."TelemetrySource" src ON src.id=m."sourceId" AND src."garageId"=m."garageId"
 WHERE m."vehicleId"='56e64323-fd12-4e67-b199-11825618b18c'::uuid
  AND m."periodId"='41226043-0ea4-4b0c-b740-9f8209b70a07'::uuid AND m."garageId"='48932c9c-9bce-448c-ad1a-5839ab0f8017'::uuid
  AND m."sourceKind"='PERSONAL_PHONE' AND src."sourceKind"=m."sourceKind" AND b."sourceKind"=m."sourceKind"
  AND m."revokedAt" IS NULL AND c."revokedAt" IS NULL AND c."grantedAt"<=m."startsAt"
  AND m."permissionGrantedAt"<=m."startsAt"
  AND b."revokedAt" IS NULL AND b."startsAt"<=statement_timestamp() AND (b."endsAt" IS NULL OR b."endsAt">statement_timestamp())
  AND src."revokedAt" IS NULL AND m."startsAt"<=statement_timestamp() AND statement_timestamp()<m."endsAt"
  AND m."endsAt"<=m."startsAt"+interval '20 minutes'
), latest AS MATERIALIZED (
 SELECT o."occurredAt",o."receivedAt",o.latitude,o.longitude,o."accuracyMeters",w.checked_at
 FROM open_work w
 JOIN scc."TelemetryObservation" o ON o."mobileSessionId"=w.id AND o."bindingId"=w."bindingId"
   AND o."sourceId"=w."sourceId" AND o."vehicleId"=w."vehicleId" AND o."periodId"=w."periodId"
   AND o."garageId"=w."garageId" AND o."sourceKind"='PERSONAL_PHONE'
 WHERE o."occurredAt">=w."startsAt" AND o."occurredAt"<w."endsAt" AND o."occurredAt"<=w.checked_at
   AND o."receivedAt">=w."startsAt" AND o."receivedAt"<=w.checked_at AND o."expiresAt">w.checked_at
   AND o.latitude BETWEEN -90 AND 90 AND o.longitude BETWEEN -180 AND 180 AND o."accuracyMeters" BETWEEN 0 AND 10000
 ORDER BY o."occurredAt" DESC,o."receivedAt" DESC,o.id DESC LIMIT 1
)
SELECT CASE
 WHEN NOT EXISTS(SELECT 1 FROM permit) THEN jsonb_build_object('status','denied')
 WHEN NOT EXISTS(SELECT 1 FROM open_work) THEN jsonb_build_object('status','closed')
 WHEN NOT EXISTS(SELECT 1 FROM latest) THEN jsonb_build_object('status','waiting')
 ELSE (SELECT jsonb_build_object(
  'status',CASE WHEN "occurredAt">=checked_at-interval '5 minutes' AND "receivedAt">=checked_at-interval '5 minutes' THEN 'receiving' ELSE 'stale' END,
  'latest',jsonb_build_object('occurredAt',"occurredAt",'receivedAt',"receivedAt",'latitude',latitude,'longitude',longitude,'accuracyMeters',"accuracyMeters")
 ) FROM latest) END AS result;
