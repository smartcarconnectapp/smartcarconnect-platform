-- Fixed aggregate counts only, no personal record projection.
BEGIN;
CREATE FUNCTION scc.platform_member_overview(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; op uuid; totals jsonb; n bigint; vehicle_n bigint; recorded_n bigint; saved_n bigint;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=statement_timestamp() FOR SHARE;
 IF NOT FOUND OR scc.a09_operator_role(op) IS DISTINCT FROM 'OWNER' OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 WITH admitted AS (SELECT id,status,"createdAt" FROM scc."AppUser" WHERE "authSubject" IS NOT NULL),
 counts AS (
 SELECT count(*) AS total,count(*) FILTER(WHERE status='ACTIVE') AS enabled,
 count(*) FILTER(WHERE ("createdAt" AT TIME ZONE 'Asia/Bangkok')::date=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date) AS today,
 count(*) FILTER(WHERE "createdAt">=statement_timestamp()-interval '7 days') AS last7,
 count(*) FILTER(WHERE "createdAt">=statement_timestamp()-interval '30 days') AS last30,
 count(*) FILTER(WHERE EXISTS(SELECT 1 FROM scc."Garage" g JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=a.id AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL JOIN scc."Vehicle" v ON v."garageId"=g.id AND v.status='ACTIVE' WHERE g.kind='PERSONAL' AND g."createdById"=a.id)) AS vehicle_members,
 count(*) FILTER(WHERE EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."recordedById"=a.id) OR EXISTS(SELECT 1 FROM scc."Expense" e WHERE e."recordedById"=a.id AND e.status='ACTIVE') OR EXISTS(SELECT 1 FROM scc."ServiceRecord" s WHERE s."recordedById"=a.id AND s.status='ACTIVE')) AS recorded_members,
 count(*) FILTER(WHERE EXISTS(SELECT 1 FROM scc."SavedProduct" s WHERE s."userId"=a.id)) AS saved_members
 FROM admitted a)
 SELECT total,vehicle_members,recorded_members,saved_members,
 jsonb_build_object('registered',total,'enabled',enabled,'newToday',today,'new7d',last7,'new30d',last30,'activeVehicles',(SELECT count(*) FROM scc."Vehicle" WHERE status='ACTIVE'))
 INTO n,vehicle_n,recorded_n,saved_n,totals FROM counts;
 RETURN jsonb_build_object('status','ready','counts',totals||jsonb_build_object(
 'withPersonalVehicle',CASE WHEN vehicle_n>=5 AND n-vehicle_n>=5 THEN vehicle_n ELSE NULL END,
 'withCareRecord',CASE WHEN recorded_n>=5 AND n-recorded_n>=5 THEN recorded_n ELSE NULL END,
 'withSavedProduct',CASE WHEN saved_n>=5 AND n-saved_n>=5 THEN saved_n ELSE NULL END),
 'asOf',statement_timestamp(),'minimumCohort',5);
END $fn$;
REVOKE ALL ON FUNCTION scc.platform_member_overview(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.platform_member_overview(uuid,uuid) TO scc_app_login;
COMMIT;
