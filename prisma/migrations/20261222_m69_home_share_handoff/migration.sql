-- M69: staged home-card handoff. Web and API opt-in separately; no change to GPS, existing shares or alerting.
CREATE TABLE scc.home_share_request (
 id uuid PRIMARY KEY,
 subject uuid NOT NULL,
 browser_session uuid NOT NULL,
 device_id uuid NOT NULL REFERENCES scc."DurableAndroidDevice"(id),
 kind text NOT NULL CHECK (kind IN ('PERSONAL','PERSONAL_GUEST','COMPANY')),
 vehicle_id uuid NOT NULL,
 period_id uuid NOT NULL,
 scope_id uuid NOT NULL,
 action text NOT NULL CHECK (action IN ('start','stop')),
 audience_owner_id uuid,
 issued_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL CHECK (expires_at>issued_at),
 consumed_at timestamptz,
 CHECK ((kind='PERSONAL_GUEST')=(audience_owner_id IS NOT NULL))
);
CREATE INDEX home_share_request_expiry ON scc.home_share_request(device_id,expires_at);
ALTER TABLE scc.home_share_request ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.home_share_request FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.home_share_allowed(subj uuid,sid uuid,k text,v uuid,p uuid,s uuid,audience uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT COALESCE(scc_auth_private.is_live_session(subj,sid),false) AND CASE k
  WHEN 'PERSONAL' THEN audience IS NULL AND EXISTS (
   SELECT FROM scc.b09_durable_gps_admission(subj,sid,v,s,p) a
   WHERE a.scope_kind='PERSONAL' AND a.access_basis='VEHICLE_OWNER' AND a.may_enroll IS TRUE
  )
  WHEN 'PERSONAL_GUEST' THEN audience IS NOT NULL
   AND EXISTS (SELECT FROM scc.b09_personal_drive_invitation i WHERE i.id=s AND i.vehicle_id=v AND i.period_id=p AND i.owner_id=audience)
   AND (scc.b09_personal_guest_status(subj,sid,v,p,s)->>'status')='ready'
  WHEN 'COMPANY' THEN audience IS NULL AND
   (scc.b09_company_driver_location_for_vehicle(subj,sid,v,p,s)->>'status')='ready' AND
   (scc.b09_company_driver_location_for_vehicle(subj,sid,v,p,s)->>'view')='driver'
  ELSE false END;
$$;

CREATE FUNCTION scc.home_share_issue(subj uuid,sid uuid,dev uuid,k text,v uuid,p uuid,s uuid,act text,audience uuid,consent boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t timestamptz; rid uuid;
BEGIN
 IF (act IS DISTINCT FROM 'start' AND act IS DISTINCT FROM 'stop')
  OR (act='start' AND consent IS DISTINCT FROM true) OR NOT COALESCE(scc.home_share_allowed(subj,sid,k,v,p,s,audience),false)
 THEN RETURN NULL; END IF;
 -- All issues for this device serialize. Site-internal references cannot select another account's handset.
 PERFORM FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
  WHERE d.id=dev AND u."authSubject"=subj AND u.status='ACTIVE' AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp()
  FOR UPDATE OF d;
 IF NOT FOUND THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 DELETE FROM scc.home_share_request q WHERE q.device_id=dev AND q.expires_at<=t;
 -- Only the latest pending gesture for this handset can be consumed.
 UPDATE scc.home_share_request q SET consumed_at=t
  WHERE q.device_id=dev AND q.consumed_at IS NULL;
 INSERT INTO scc.home_share_request VALUES(gen_random_uuid(),subj,sid,dev,k,v,p,s,act,audience,t,t+interval '90 seconds',NULL)
 RETURNING id INTO rid;
 RETURN rid;
END $$;

CREATE FUNCTION scc.home_share_claim(rid uuid,dev uuid,credential_digest text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE command scc.home_share_request%ROWTYPE; actor uuid; t timestamptz;
BEGIN
 IF credential_digest IS NULL OR credential_digest !~ '^[0-9a-f]{64}$' THEN RETURN NULL; END IF;
 -- Lock in the same device-first order as issue. Validate current credential, not a browser bearer.
 SELECT u."authSubject" INTO actor
 FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE d.id=dev AND d."credentialDigest"=credential_digest AND u.status='ACTIVE'
   AND d."revokedAt" IS NULL AND d."expiresAt">clock_timestamp()
 FOR UPDATE OF d;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT * INTO command FROM scc.home_share_request q
 WHERE q.id=rid AND q.device_id=dev AND q.subject=actor AND q.consumed_at IS NULL
 FOR UPDATE OF q;
 IF NOT FOUND OR NOT COALESCE(scc.home_share_allowed(command.subject,command.browser_session,command.kind,
     command.vehicle_id,command.period_id,command.scope_id,command.audience_owner_id),false)
 THEN RETURN NULL; END IF;
 t:=clock_timestamp();
 IF command.expires_at<=t THEN RETURN NULL; END IF;
 UPDATE scc.home_share_request q SET consumed_at=t WHERE q.id=rid AND q.consumed_at IS NULL;
 IF NOT FOUND THEN RETURN NULL; END IF;
 -- This authorizes only the handoff; the existing scoped service still issues/stops the lease.
 RETURN jsonb_build_object('kind',command.kind,'vehicleId',command.vehicle_id,'periodId',command.period_id,
  'scopeId',command.scope_id,'action',command.action,'audienceOwnerId',command.audience_owner_id);
END $$;

REVOKE ALL ON FUNCTION
 scc.home_share_allowed(uuid,uuid,text,uuid,uuid,uuid,uuid),
 scc.home_share_issue(uuid,uuid,uuid,text,uuid,uuid,uuid,text,uuid,boolean),
 scc.home_share_claim(uuid,uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Display-only data for the canonical card. No GPS points, leases or credentials are returned.
CREATE FUNCTION scc.home_share_context(subj uuid,sid uuid,k text,v uuid,p uuid,s uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid; owner_id uuid; owner_name text; live_device uuid; competing boolean; active_here boolean;
BEGIN
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=subj AND u.status='ACTIVE';
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF k='PERSONAL_GUEST' THEN
  SELECT i.owner_id,left(nullif(btrim(u."displayName"),''),120)
   INTO owner_id,owner_name FROM scc.b09_personal_drive_invitation i JOIN scc."AppUser" u ON u.id=i.owner_id AND u.status='ACTIVE'
   WHERE i.id=s AND i.vehicle_id=v AND i.period_id=p;
  IF owner_name IS NULL OR owner_name ~ '[[:cntrl:]]' THEN RETURN NULL; END IF;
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
REVOKE ALL ON FUNCTION scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Runtime receives only the three checked entry points; no table or policy helper grants.
GRANT EXECUTE ON FUNCTION
 scc.home_share_issue(uuid,uuid,uuid,text,uuid,uuid,uuid,text,uuid,boolean),
 scc.home_share_claim(uuid,uuid,text),
 scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid)
 TO scc_app_login;
