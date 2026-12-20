-- Qualification after the company phone location overlay. No runtime grants.
BEGIN;
CREATE FUNCTION scc.b09_company_phone_location_for_vehicle(
 p_device uuid,p_digest text,p_action text,p_share uuid,p_vehicle uuid,p_period uuid,p_org uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $r$
DECLARE driver_id uuid; company_garage uuid; assignment_id uuid; owner_membership_id uuid; eligible uuid[];
BEGIN
 SELECT d."userId" INTO driver_id FROM scc."DurableAndroidDevice" d
 WHERE d.id=p_device AND d."credentialDigest"=p_digest AND d."revokedAt" IS NULL
 AND d."enrolledAt"<=clock_timestamp() AND d."expiresAt">clock_timestamp();
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 SELECT f."garageId" INTO company_garage FROM scc."FleetOrganization" f WHERE f.id=p_org;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 -- An existing share keeps its immutable assignment even after revocation so only its own handset can stop it.
 SELECT s."companyDriverAssignmentId",s."companyOwnerMembershipId" INTO assignment_id,owner_membership_id FROM scc."PersonalLocationShare" s
 WHERE s.id=p_share AND s."deviceId"=p_device AND s."userId"=driver_id
 AND s."vehicleId"=p_vehicle AND s."periodId"=p_period AND s."garageId"=company_garage;
 IF NOT FOUND THEN
   IF p_action IS DISTINCT FROM 'start' THEN RETURN '{"status":"denied"}';END IF;
   SELECT array_agg(m.id) INTO eligible FROM scc."FleetMembership" m
   WHERE m."userId"=driver_id AND m."garageId"=company_garage AND m.role='OWNER' AND m.status='ACTIVE'
   AND m."revokedAt" IS NULL AND m."joinedAt"<=clock_timestamp();
   IF cardinality(eligible)>1 THEN RETURN '{"status":"denied"}';END IF;
   IF cardinality(eligible)=1 THEN owner_membership_id:=eligible[1];
   ELSE
   SELECT array_agg(a.id) INTO eligible FROM scc."FleetDriverAssignment" a
   JOIN scc."FleetMembership" m ON m.id=a."membershipId" AND m."userId"=a."userId" AND m."garageId"=a."garageId"
   WHERE a."userId"=driver_id AND a."vehicleId"=p_vehicle AND a."periodId"=p_period
   AND a."ownedPeriodGarageId"=company_garage AND a."garageId"=company_garage AND a."fleetUseId" IS NULL
   AND a."revokedAt" IS NULL AND a."startsAt"<=clock_timestamp() AND (a."endsAt" IS NULL OR a."endsAt">clock_timestamp())
   AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL;
   IF cardinality(eligible) IS DISTINCT FROM 1 THEN RETURN '{"status":"denied"}';END IF;
   assignment_id:=eligible[1];
   END IF;
 END IF;
 IF num_nonnulls(assignment_id,owner_membership_id)<>1 THEN RETURN '{"status":"denied"}';END IF;
 -- The core serializes the handset/vehicle and repeats all live authority and consent predicates before acting.
 RETURN scc.b09_company_phone_location_with_authority(p_device,p_digest,p_action,p_share,p_vehicle,p_period,company_garage,assignment_id,owner_membership_id,p_payload);
END $r$;
ALTER FUNCTION scc.b09_company_phone_location_for_vehicle(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_phone_location_for_vehicle(uuid,text,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
