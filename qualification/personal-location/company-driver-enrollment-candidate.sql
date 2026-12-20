-- Qualification only. One existing account handset vault; no separate device registration.
BEGIN;
CREATE FUNCTION scc.b09_company_driver_issue_scope(
 subj uuid,sid uuid,vehicle uuid,p_org uuid,period uuid,attempt uuid,proof text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $link$
BEGIN
 IF scc.b09_company_driver_location_for_vehicle(subj,sid,vehicle,period,p_org)->>'status' IS DISTINCT FROM 'ready' THEN RETURN false;END IF;
 RETURN scc.b09_durable_android_issue_scope(subj,sid,vehicle,'COMPANY',p_org,period,NULL,attempt,proof);
END $link$;
ALTER FUNCTION scc.b09_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
