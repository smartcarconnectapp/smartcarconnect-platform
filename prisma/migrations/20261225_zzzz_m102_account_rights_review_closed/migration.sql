BEGIN;
-- Closed additive wrapper: original A19 preparation remains canonical and unchanged.
-- Read-only inventory of additional data domains; never authorize or execute export/deletion.
CREATE FUNCTION scc.a19_account_rights_prepare_review_v1(p_subject uuid,p_session uuid,p_kind text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE base jsonb; u uuid; coverage jsonb;
BEGIN
 base:=scc.a19_account_rights_prepare(p_subject,p_session,p_kind,p_request);
 IF base->>'status' IS DISTINCT FROM 'prepared' THEN RETURN base; END IF;
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 -- A current owner can have vehicle-scoped data from other permitted drivers. For
 -- review only, classify existence without selecting coordinates, other user IDs or payloads.
 WITH owned AS MATERIALIZED (
  SELECT p.id period_id,p."vehicleId" vehicle_id
  FROM scc."VehicleOwnershipPeriod" p JOIN scc."Vehicle" v ON v.id=p."vehicleId" AND v."garageId"=p."garageId" AND v.status='ACTIVE'
  JOIN scc."Garage" g ON g.id=p."garageId"
  WHERE p."endedAt" IS NULL AND p."startedAt"<=statement_timestamp()
  AND ((g.kind='PERSONAL' AND EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=g.id AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
   OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetMembership" m JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId" AND o.status='ACTIVE' WHERE m."garageId"=g.id AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)))
 ), personal_shares AS MATERIALIZED (SELECT id,"vehicleId","periodId" FROM scc."PersonalLocationShare" WHERE "userId"=u)
 SELECT jsonb_build_object(
 'deviceLink',EXISTS(SELECT FROM scc."DurableAndroidDevice" WHERE "userId"=u) OR EXISTS(SELECT FROM scc."DurableAndroidEnrollmentChallenge" WHERE "authSubject"=p_subject),
 'personalGps',EXISTS(SELECT FROM personal_shares) OR EXISTS(SELECT FROM scc.gps_edge_archive_request WHERE owner_id=u OR subject=p_subject),
 'vehicleGps',EXISTS(SELECT FROM owned o JOIN scc."PersonalLocationShare" s ON s."periodId"=o.period_id AND s."vehicleId"=o.vehicle_id),
 'retainedEndpoint',EXISTS(SELECT FROM owned o JOIN scc.gps_mileage_endpoint_v1 e ON e.vehicle_id=o.vehicle_id AND e.period_id=o.period_id)
   OR EXISTS(SELECT FROM personal_shares s JOIN scc.gps_mileage_endpoint_v1 e ON e.vehicle_id=s."vehicleId" AND e.period_id=s."periodId" AND e.share_id=s.id),
 'gpsMileage',EXISTS(SELECT FROM owned o JOIN scc.gps_current_odometer_v2 g ON g.vehicle_id=o.vehicle_id AND g.period_id=o.period_id)
   OR EXISTS(SELECT FROM personal_shares s JOIN scc.gps_mileage_round_v1 r ON r.share_id=s.id)
   OR EXISTS(SELECT FROM owned o JOIN scc.gps_current_floor_v1 f ON f.vehicle_id=o.vehicle_id AND f.period_id=o.period_id),
 'vehiclePolicies',EXISTS(SELECT FROM owned o JOIN scc.gps_speed_pref p ON p.period_id=o.period_id)
   OR EXISTS(SELECT FROM owned o JOIN scc.gps_mission_policy p ON p.period_id=o.period_id)
   OR EXISTS(SELECT FROM owned o JOIN scc.owner_routine_route_draft d ON d.period_id=o.period_id AND d.vehicle_id=o.vehicle_id)
   OR EXISTS(SELECT FROM owned o JOIN scc.maintenance_mileage_notice_v1 n ON n.period_id=o.period_id AND n.vehicle_id=o.vehicle_id),
 'notifications',EXISTS(SELECT FROM scc."RenewalPushSubscription" WHERE "userId"=u)
   OR EXISTS(SELECT FROM scc."CommerceOwnerPushSubscription" WHERE "ownerId"=u)
   OR EXISTS(SELECT FROM scc.gps_speed_push_sub WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.gps_stop_push_sub WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.gps_routine_push_sub WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.maintenance_mileage_push_sub_v1 WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.location_notice_ack WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.gps_speed_notice_ack WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.gps_routine_notice_ack WHERE user_id=u)
   OR EXISTS(SELECT FROM scc.maintenance_mileage_ack_v1 WHERE user_id=u)
   OR EXISTS(SELECT FROM scc."ProviderRenewalNotice" WHERE "recipientId"=u OR "actorId"=u),
 'providerAndDriverLinks',EXISTS(SELECT FROM scc."ProviderOwnerInviteLink" WHERE "createdById"=u OR "consumedById"=u)
   OR EXISTS(SELECT FROM scc."ProviderOrganizationGrant" WHERE "invitedById"=u)
   OR EXISTS(SELECT FROM scc."ProviderVehicleIntake" WHERE "recipientId"=u OR "createdById"=u)
   OR EXISTS(SELECT FROM scc.driver_invitation_link WHERE owner_id=u)
   OR EXISTS(SELECT FROM scc.driver_invitation_link_request WHERE requester_id=u)
   OR EXISTS(SELECT FROM scc.company_vehicle_driver_grant WHERE recipient_id=u OR issued_by=u),
 'localDeviceReviewRequired',true,'operatorReviewRequired',true,'inventoryComplete',false
 ) INTO coverage;
 RETURN base||jsonb_build_object('reviewScope',coverage);
END $fn$;
ALTER FUNCTION scc.a19_account_rights_prepare_review_v1(uuid,uuid,text,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.a19_account_rights_prepare_review_v1(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
