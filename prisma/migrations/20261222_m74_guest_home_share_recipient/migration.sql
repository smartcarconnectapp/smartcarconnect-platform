-- M74: display a recognizable account fallback without altering exact sharing admission or command issuance.
BEGIN;
CREATE OR REPLACE FUNCTION scc.home_share_context(subj uuid,sid uuid,k text,v uuid,p uuid,s uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid; owner_id uuid; owner_name text; live_device uuid; competing boolean; active_here boolean;
BEGIN
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=subj AND u.status='ACTIVE';
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF k='PERSONAL_GUEST' THEN
  SELECT i.owner_id,left(nullif(btrim(u."displayName"),''),120)
   INTO owner_id,owner_name FROM scc.b09_personal_drive_invitation i JOIN scc."AppUser" u ON u.id=i.owner_id AND u.status='ACTIVE'
   WHERE i.id=s AND i.vehicle_id=v AND i.period_id=p;
  IF NOT FOUND OR owner_id IS NULL THEN RETURN NULL; END IF;
  IF owner_name IS NULL OR owner_name ~ '[[:cntrl:]]' OR owner_name ~ '^\?+$' THEN
   owner_name:='เจ้าของรถ · บัญชีลงท้าย '||right(owner_id::text,8);
  END IF;
 ELSIF k='COMPANY' THEN owner_name:='เจ้าของบริษัทที่มีสิทธิ์';
 ELSIF k='PERSONAL' THEN owner_name:='เจ้าของรถ';
 ELSE RETURN NULL;
 END IF;
 IF NOT COALESCE(scc.home_share_allowed(subj,sid,k,v,p,s,owner_id),false) THEN RETURN NULL; END IF;
 SELECT CASE WHEN count(*)=1 THEN (array_agg(d.id))[1] END INTO live_device FROM scc."DurableAndroidDevice" d
  WHERE d."userId"=actor AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp();
 IF live_device IS NULL THEN
   RETURN jsonb_build_object('status','ready','deviceId',null,'audienceOwnerId',owner_id,'recipient',owner_name,'sharingState','unavailable');
 END IF;
 SELECT COALESCE(bool_or(q."deviceId"=live_device AND q."userId"=actor AND q."vehicleId"=v AND q."periodId"=p AND
   CASE k WHEN 'PERSONAL_GUEST' THEN q."guestInvitationId"=s AND q."guestAudienceOwnerId"=owner_id
          WHEN 'COMPANY' THEN EXISTS (
            SELECT FROM scc."FleetDriverAssignment" a JOIN scc."FleetOrganization" o ON o."garageId"=a."garageId"
            WHERE a.id=q."companyDriverAssignmentId" AND o.id=s)
          ELSE q."garageId"=s AND q."companyDriverAssignmentId" IS NULL AND q."guestInvitationId" IS NULL END),false),
        count(*)>0
 INTO active_here,competing
 FROM scc."PersonalLocationShare" q
 WHERE (q."deviceId"=live_device OR q."vehicleId"=v)
   AND q."stoppedAt" IS NULL AND q."startedAt"<=statement_timestamp() AND q."endsAt">statement_timestamp();
 RETURN jsonb_build_object('status','ready','deviceId',live_device,'audienceOwnerId',owner_id,'recipient',owner_name,
     'sharingState',CASE WHEN active_here THEN 'sharing' WHEN competing THEN 'unavailable' ELSE 'stopped' END);
END $$;
REVOKE ALL ON FUNCTION scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid) TO scc_app_login;
COMMIT;
