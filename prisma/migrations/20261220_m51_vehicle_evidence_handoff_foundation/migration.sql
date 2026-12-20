-- Candidate only. Private, vehicle/ownership-period scoped grants for handoff workflows.
-- Does not create invitations or modify existing driving rights. Only the owner management action is granted to the API login.
BEGIN;
CREATE TABLE scc.vehicle_collaborator_grant (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 member_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 appointed_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 source_drive_id uuid REFERENCES scc.b09_personal_drive_invitation(id) ON DELETE RESTRICT,
 starts_at timestamptz NOT NULL, ends_at timestamptz, revoked_at timestamptz,
 capabilities text[] NOT NULL DEFAULT '{}' CHECK (
  array_position(capabilities,NULL) IS NULL AND cardinality(capabilities)>0 AND cardinality(capabilities)<=11
  AND capabilities <@ ARRAY['DRIVE','CAPTURE_SUBMIT','CAPTURE_REVIEW','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ','EXPENSE_APPEND','CAPTURE_HISTORY_READ','ACCOUNTING_CONFIRM','SERVICE_APPEND','DOCUMENT_APPEND']
 ),
 CHECK (member_id<>appointed_by AND isfinite(starts_at)
   AND (ends_at IS NULL OR (isfinite(ends_at) AND ends_at>starts_at))
   AND (revoked_at IS NULL OR isfinite(revoked_at))),
 FOREIGN KEY(period_id,vehicle_id,garage_id)
  REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId") ON DELETE RESTRICT
);
CREATE UNIQUE INDEX vehicle_collaborator_grant_current
 ON scc.vehicle_collaborator_grant(vehicle_id,period_id,member_id) WHERE revoked_at IS NULL;
ALTER TABLE scc.vehicle_collaborator_grant ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_collaborator_grant FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.vehicle_handoff_source_current(p_id uuid,p_member uuid,p_vehicle uuid,p_period uuid,p_garage uuid)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $source$
 SELECT p_id IS NULL OR EXISTS(SELECT 1 FROM scc.b09_personal_drive_invitation i
 WHERE i.id=p_id AND i.invitee_id=p_member AND i.vehicle_id=p_vehicle AND i.period_id=p_period AND i.garage_id=p_garage
 AND i.accepted_at IS NOT NULL AND i.revoked_at IS NULL AND i.starts_at<=clock_timestamp() AND i.ends_at>clock_timestamp()
 AND scc.driver_invitation_link_owner(i.owner_id,p_vehicle,p_period,p_garage) FOR SHARE OF i);
$source$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_source_current(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Internal resolver for the authenticated actor, not a lookup for a browser-supplied account.
-- Lock vehicle/period consistent with record writers, and lock the grant so a concurrent revoke cannot
-- interleave between permission check and a transactional write that consumes this result.
CREATE FUNCTION scc.vehicle_collaborator_scope(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_capability text)
RETURNS TABLE(actor_id uuid,grant_id uuid,garage_id uuid,period_id uuid) LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE actor uuid; selected scc.vehicle_collaborator_grant%ROWTYPE; t timestamptz;
BEGIN
 IF p_capability IS NULL OR p_capability NOT IN (
  'DRIVE','CAPTURE_SUBMIT','CAPTURE_REVIEW','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ','EXPENSE_APPEND','CAPTURE_HISTORY_READ','ACCOUNTING_CONFIRM','SERVICE_APPEND','DOCUMENT_APPEND')
  OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN; END IF;
 PERFORM 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p ON p."vehicleId"=v.id AND p."garageId"=v."garageId"
 WHERE v.id=p_vehicle AND v.status='ACTIVE' AND p.id=p_period AND p."endedAt" IS NULL AND p."startedAt"<=clock_timestamp()
 FOR SHARE OF v,p;
 IF NOT FOUND THEN RETURN; END IF;
 SELECT g.* INTO selected FROM scc.vehicle_collaborator_grant g
 WHERE g.member_id=actor AND g.vehicle_id=p_vehicle AND g.period_id=p_period AND g.revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RETURN; END IF;
 t:=clock_timestamp();
 IF selected.starts_at>t OR (selected.ends_at IS NOT NULL AND selected.ends_at<=t)
  OR NOT (p_capability=ANY(selected.capabilities))
  OR NOT scc.vehicle_handoff_source_current(selected.source_drive_id,actor,p_vehicle,p_period,selected.garage_id)
  OR NOT scc.driver_invitation_link_owner(selected.appointed_by,selected.vehicle_id,selected.period_id,selected.garage_id)
  OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN; END IF;
 RETURN QUERY SELECT actor,selected.id,selected.garage_id,selected.period_id;
END $$;
REVOKE ALL ON FUNCTION scc.vehicle_collaborator_scope(uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE TABLE scc.vehicle_handoff_policy (
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 manager_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 mode text NOT NULL CHECK(mode IN ('SELF','ACCOUNTING')),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(vehicle_id,period_id),
 FOREIGN KEY(period_id,vehicle_id,garage_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId")
);
ALTER TABLE scc.vehicle_handoff_policy ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_handoff_policy FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE TABLE scc.vehicle_evidence_handoff (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 submitted_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 event_type text NOT NULL CHECK(event_type IN ('ODOMETER','FUEL','CHARGING','EXPENSE','OIL_CHANGE','TIMING_BELT','TIRES','BRAKES','SERVICE','TAX','INSURANCE')),
 requires_accounting boolean NOT NULL,
 state text NOT NULL DEFAULT 'PENDING' CHECK(state IN ('PENDING','CONFIRMED_PENDING_DELETE','CLEARED')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), recorded_at timestamptz, cleared_at timestamptz,
 recorded_by uuid REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 odometer_id uuid, expense_id uuid, service_id uuid, document_id uuid,
 FOREIGN KEY(period_id,vehicle_id,garage_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId"),
 FOREIGN KEY(odometer_id,vehicle_id,period_id) REFERENCES scc."OdometerRecord"(id,"vehicleId","periodId"),
 FOREIGN KEY(expense_id,vehicle_id,period_id) REFERENCES scc."Expense"(id,"vehicleId","periodId"),
 FOREIGN KEY(service_id,vehicle_id,period_id) REFERENCES scc."ServiceRecord"(id,"vehicleId","periodId"),
 FOREIGN KEY(document_id,vehicle_id,period_id) REFERENCES scc."VehicleDocumentExpiry"(id,"vehicleId","periodId"),
 CHECK((state='PENDING' AND recorded_at IS NULL AND recorded_by IS NULL AND cleared_at IS NULL
  AND num_nonnulls(odometer_id,expense_id,service_id,document_id)=0)
 OR (state<>'PENDING' AND recorded_at IS NOT NULL AND recorded_by IS NOT NULL AND
  num_nonnulls(odometer_id,expense_id,service_id,document_id)=1 AND
  ((state='CLEARED')=(cleared_at IS NOT NULL))))
);
CREATE UNIQUE INDEX vehicle_evidence_open_by_type ON scc.vehicle_evidence_handoff(vehicle_id,period_id,event_type) WHERE state<>'CLEARED';
CREATE UNIQUE INDEX vehicle_evidence_odometer_once ON scc.vehicle_evidence_handoff(odometer_id) WHERE odometer_id IS NOT NULL;
CREATE UNIQUE INDEX vehicle_evidence_expense_once ON scc.vehicle_evidence_handoff(expense_id) WHERE expense_id IS NOT NULL;
CREATE UNIQUE INDEX vehicle_evidence_service_once ON scc.vehicle_evidence_handoff(service_id) WHERE service_id IS NOT NULL;
CREATE UNIQUE INDEX vehicle_evidence_document_once ON scc.vehicle_evidence_handoff(document_id) WHERE document_id IS NOT NULL;
ALTER TABLE scc.vehicle_evidence_handoff ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_evidence_handoff FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE TABLE scc.vehicle_evidence_photo (
 id uuid PRIMARY KEY, job_id uuid NOT NULL REFERENCES scc.vehicle_evidence_handoff(id),
 kind text NOT NULL CHECK(kind IN ('ODOMETER','BILL')),
 object_key text NOT NULL UNIQUE CHECK(object_key='vehicle-handoff/'||job_id::text||'/'||id::text||'.jpg'),
 size_bytes integer NOT NULL CHECK(size_bytes BETWEEN 16 AND 524288),
 checksum text NOT NULL CHECK(checksum~'^[0-9a-f]{64}$'),
 received_at timestamptz, deleted_at timestamptz, created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(job_id,checksum)
);
CREATE UNIQUE INDEX vehicle_evidence_single_odometer ON scc.vehicle_evidence_photo(job_id) WHERE kind='ODOMETER';
ALTER TABLE scc.vehicle_evidence_photo ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_evidence_photo FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Owner-managed per canonical car. The account confirmation policy cannot be silently
-- downgraded for an already-open item; escalation to ACCOUNTING applies immediately.
CREATE FUNCTION scc.vehicle_handoff_set_policy(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_mode text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE own uuid; garage uuid;
BEGIN
 IF p_mode IS NULL OR p_mode NOT IN ('SELF','ACCOUNTING') THEN RETURN 'invalid'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN 'denied'; END IF;
 SELECT u.id INTO own FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 SELECT v."garageId" INTO garage FROM scc."Vehicle" v WHERE v.id=p_vehicle FOR UPDATE;
 IF NOT scc.driver_invitation_link_owner(own,p_vehicle,p_period,garage) THEN RETURN 'denied'; END IF;
 INSERT INTO scc.vehicle_handoff_policy(vehicle_id,period_id,garage_id,manager_id,mode)
 VALUES(p_vehicle,p_period,garage,own,p_mode)
 ON CONFLICT (vehicle_id,period_id) DO UPDATE SET mode=excluded.mode,manager_id=excluded.manager_id,updated_at=clock_timestamp();
 IF p_mode='ACCOUNTING' THEN
  UPDATE scc.vehicle_evidence_handoff SET requires_accounting=true
  WHERE vehicle_id=p_vehicle AND period_id=p_period AND state='PENDING';
 END IF;
 RETURN 'ready';
END $$;

CREATE FUNCTION scc.vehicle_handoff_current_fleet_drivers(p_vehicle uuid,p_period uuid)
RETURNS TABLE(user_id uuid) LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT DISTINCT x."userId" FROM scc."FleetDriverAssignment" x
 JOIN scc."FleetMembership" m ON m.id=x."membershipId" AND m."garageId"=x."garageId" AND m."userId"=x."userId"
 JOIN scc."AppUser" u ON u.id=x."userId" AND u.status='ACTIVE'
 JOIN scc."FleetOrganization" f ON f."garageId"=x."garageId" AND f.status='ACTIVE'
 JOIN scc."Vehicle" v ON v.id=x."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" p ON p.id=x."periodId" AND p."vehicleId"=v.id AND p."garageId"=v."garageId" AND p."endedAt" IS NULL
 WHERE x."vehicleId"=p_vehicle AND x."periodId"=p_period AND x."revokedAt" IS NULL
 AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
 AND x."startsAt"<=clock_timestamp() AND (x."endsAt" IS NULL OR x."endsAt">clock_timestamp())
 AND ((x."fleetUseId" IS NULL AND x."garageId"=v."garageId") OR
 (x."fleetUseId" IS NOT NULL AND scc.a17_use_current(x."fleetUseId",x."garageId",v.id,p.id)));
$$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_current_fleet_drivers(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Count distinct current drivers across legacy M49/M50 invitations and the opted-in per-car grants.
CREATE FUNCTION scc.vehicle_handoff_sole_driver(p_vehicle uuid,p_period uuid,p_actor uuid)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT count(*)=1 AND coalesce(bool_and(k=p_actor),false) FROM (
  SELECT i.invitee_id k FROM scc.b09_personal_drive_invitation i JOIN scc."AppUser" u ON u.id=i.invitee_id AND u.status='ACTIVE'
  WHERE i.vehicle_id=p_vehicle AND i.period_id=p_period AND i.accepted_at IS NOT NULL
   AND i.revoked_at IS NULL AND i.starts_at<=clock_timestamp() AND i.ends_at>clock_timestamp()
   AND scc.driver_invitation_link_owner(i.owner_id,i.vehicle_id,i.period_id,i.garage_id)
  UNION
  SELECT g.member_id FROM scc.vehicle_collaborator_grant g JOIN scc."AppUser" u ON u.id=g.member_id AND u.status='ACTIVE'
  WHERE g.vehicle_id=p_vehicle AND g.period_id=p_period AND g.revoked_at IS NULL AND g.starts_at<=clock_timestamp()
   AND (g.ends_at IS NULL OR g.ends_at>clock_timestamp()) AND 'DRIVE'=ANY(g.capabilities)
   AND scc.driver_invitation_link_owner(g.appointed_by,g.vehicle_id,g.period_id,g.garage_id)
  UNION
  SELECT f.user_id FROM scc.vehicle_handoff_current_fleet_drivers(p_vehicle,p_period) f
 ) drivers(k);
$$;

CREATE FUNCTION scc.vehicle_handoff_has_accountant(p_vehicle uuid,p_period uuid)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $acct$
 SELECT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant g JOIN scc."AppUser" u ON u.id=g.member_id AND u.status='ACTIVE'
 WHERE g.vehicle_id=p_vehicle AND g.period_id=p_period AND g.revoked_at IS NULL AND g.starts_at<=clock_timestamp()
  AND (g.ends_at IS NULL OR g.ends_at>clock_timestamp()) AND 'ACCOUNTING_CONFIRM'=ANY(g.capabilities)
  AND 'CAPTURE_REVIEW'=ANY(g.capabilities) AND scc.vehicle_handoff_source_current(g.source_drive_id,g.member_id,g.vehicle_id,g.period_id,g.garage_id) AND scc.driver_invitation_link_owner(g.appointed_by,g.vehicle_id,g.period_id,g.garage_id));
$acct$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_has_accountant(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;


CREATE FUNCTION scc.vehicle_handoff_open(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_type text,p_with_photo boolean)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE g record; pol scc.vehicle_handoff_policy%ROWTYPE; existing scc.vehicle_evidence_handoff%ROWTYPE; cap text;
BEGIN
 IF p_job IS NULL OR p_type IS NULL OR p_type NOT IN ('ODOMETER','FUEL','CHARGING','EXPENSE','OIL_CHANGE','TIMING_BELT','TIRES','BRAKES','SERVICE','TAX','INSURANCE') OR p_with_photo IS NULL
 THEN RETURN 'invalid'; END IF;
 cap:=CASE WHEN p_with_photo THEN 'CAPTURE_SUBMIT'
  WHEN p_type='ODOMETER' THEN 'ODOMETER_APPEND' WHEN p_type IN ('FUEL','CHARGING') THEN 'ENERGY_APPEND'
  WHEN p_type='EXPENSE' THEN 'EXPENSE_APPEND' WHEN p_type IN ('TAX','INSURANCE') THEN 'DOCUMENT_APPEND' ELSE 'SERVICE_APPEND' END;
 SELECT * INTO g FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,cap);
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO pol FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.garage_id=g.garage_id FOR SHARE;
 IF NOT FOUND OR NOT scc.driver_invitation_link_owner(pol.manager_id,p_vehicle,p_period,pol.garage_id) THEN RETURN 'denied'; END IF;
 IF NOT p_with_photo AND (pol.mode<>'SELF' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period) OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,g.actor_id))
 THEN RETURN 'denied'; END IF;
 SELECT * INTO existing FROM scc.vehicle_evidence_handoff w WHERE w.id=p_job;
 IF FOUND THEN
  IF existing.vehicle_id=p_vehicle AND existing.period_id=p_period AND existing.submitted_by=g.actor_id AND existing.event_type=p_type THEN
   RETURN CASE WHEN existing.state='PENDING' THEN 'ready' ELSE 'conflict' END;
  END IF;
  RETURN 'conflict';
 END IF;
 INSERT INTO scc.vehicle_evidence_handoff(id,vehicle_id,period_id,garage_id,submitted_by,event_type,requires_accounting)
 VALUES(p_job,p_vehicle,p_period,g.garage_id,g.actor_id,p_type,pol.mode='ACCOUNTING' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period));
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;

CREATE FUNCTION scc.vehicle_handoff_reserve_photo(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_photo uuid,p_kind text,p_size integer,p_digest text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; photo scc.vehicle_evidence_photo%ROWTYPE;
BEGIN
 IF p_photo IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ODOMETER','BILL') OR p_size IS NULL OR p_size NOT BETWEEN 16 AND 524288 OR p_digest IS NULL OR p_digest!~'^[0-9a-f]{64}$'
 THEN RETURN 'invalid'; END IF;
 SELECT s.actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT') s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE id=p_job AND vehicle_id=p_vehicle AND period_id=p_period AND submitted_by=who FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.state<>'PENDING' THEN RETURN 'conflict'; END IF;
 SELECT * INTO photo FROM scc.vehicle_evidence_photo WHERE id=p_photo;
 IF FOUND THEN RETURN CASE WHEN photo.job_id=p_job AND photo.kind=p_kind AND photo.size_bytes=p_size AND photo.checksum=p_digest THEN 'ready' ELSE 'conflict' END; END IF;
 IF p_kind='BILL' AND (SELECT count(*) FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND kind='BILL')>=8 THEN RETURN 'limit'; END IF;
 INSERT INTO scc.vehicle_evidence_photo(id,job_id,kind,object_key,size_bytes,checksum)
 VALUES(p_photo,p_job,p_kind,'vehicle-handoff/'||p_job::text||'/'||p_photo::text||'.jpg',p_size,p_digest);
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;

-- This function is called after the appropriate canonical record writer has saved the real
-- odometer/expense/service/document, within the SAME transaction. Its caller must rollback
-- if the return is not ready; it is deliberately not granted as a browser or app RPC.
CREATE FUNCTION scc.vehicle_handoff_finish(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_record uuid)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; policy scc.vehicle_handoff_policy%ROWTYPE;
 needed text; target_kind text;
BEGIN
 SELECT * INTO policy FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 -- Resolve capabilities (locks the car and the grant) before locking the work item.
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE id=p_job AND vehicle_id=p_vehicle AND period_id=p_period;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 target_kind:=CASE item.event_type WHEN 'ODOMETER' THEN 'odometer' WHEN 'FUEL' THEN 'expense' WHEN 'CHARGING' THEN 'expense'
  WHEN 'EXPENSE' THEN 'expense' WHEN 'TAX' THEN 'document' WHEN 'INSURANCE' THEN 'document' ELSE 'service' END;
 needed:=CASE WHEN item.event_type IN ('FUEL','CHARGING') THEN 'ENERGY_APPEND' WHEN target_kind='odometer' THEN 'ODOMETER_APPEND'
  WHEN target_kind='service' THEN 'SERVICE_APPEND' WHEN target_kind='document' THEN 'DOCUMENT_APPEND' ELSE 'EXPENSE_APPEND' END;
 SELECT s.actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,needed) s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO policy FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period FOR SHARE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE id=p_job AND vehicle_id=p_vehicle AND period_id=p_period FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.requires_accounting OR policy.mode='ACCOUNTING' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period) THEN
  IF NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
   OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
  THEN RETURN 'denied'; END IF;
 ELSE
  IF who<>item.submitted_by OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,who) THEN RETURN 'denied'; END IF;
 END IF;
 IF item.state<>'PENDING' THEN
  RETURN CASE WHEN item.recorded_by=who AND p_record=coalesce(item.odometer_id,item.expense_id,item.service_id,item.document_id) THEN 'ready' ELSE 'conflict' END;
 END IF;
 IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND received_at IS NULL) THEN RETURN 'conflict'; END IF;
 IF (item.requires_accounting OR policy.mode='ACCOUNTING' OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period)) AND NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job)
 THEN RETURN 'conflict'; END IF;
 IF target_kind='odometer' THEN
  PERFORM 1 FROM scc."OdometerRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r."correctionOfId" IS NULL AND r."resetReason" IS NULL;
 ELSIF target_kind='expense' THEN
  PERFORM 1 FROM scc."Expense" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE'
   AND r.kind::text=CASE WHEN item.event_type='EXPENSE' THEN 'GENERAL' ELSE item.event_type END;
 ELSIF target_kind='service' THEN
  PERFORM 1 FROM scc."ServiceRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE';
 ELSE
  PERFORM 1 FROM scc."VehicleDocumentExpiry" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period AND r."recordedById"=who AND r.status='ACTIVE'
   AND ((item.event_type='TAX' AND r.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','INSPECTION')) OR (item.event_type='INSURANCE' AND r.type='VOLUNTARY_INSURANCE'));
 END IF;
 IF NOT FOUND THEN RETURN 'conflict'; END IF;
 UPDATE scc.vehicle_evidence_handoff SET
  state=CASE WHEN EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job) THEN 'CONFIRMED_PENDING_DELETE' ELSE 'CLEARED' END,
  recorded_at=clock_timestamp(),recorded_by=who,
  cleared_at=CASE WHEN NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job) THEN clock_timestamp() END,
  odometer_id=CASE WHEN target_kind='odometer' THEN p_record END,expense_id=CASE WHEN target_kind='expense' THEN p_record END,
  service_id=CASE WHEN target_kind='service' THEN p_record END,document_id=CASE WHEN target_kind='document' THEN p_record END
 WHERE id=p_job;
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;

-- Storage acknowledgement is checked through the private signed-storage adapter.
-- No object authority or deletion route is exposed by these native functions.
CREATE FUNCTION scc.vehicle_handoff_storage_ack(p_job uuid,p_photo uuid,p_step text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE item scc.vehicle_evidence_handoff%ROWTYPE; photo scc.vehicle_evidence_photo%ROWTYPE; state_at_storage text;
BEGIN
 IF p_step IS NULL OR p_step NOT IN ('received','deleted') THEN RETURN 'invalid'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE id=p_job FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF item.state='CLEARED' AND p_step='deleted' THEN RETURN 'ready'; END IF;
 SELECT * INTO photo FROM scc.vehicle_evidence_photo WHERE id=p_photo AND job_id=p_job FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF to_regprocedure('scc_auth_private.vehicle_handoff_object_state(text)') IS NULL THEN RETURN 'unavailable'; END IF;
 EXECUTE 'SELECT scc_auth_private.vehicle_handoff_object_state($1)' INTO state_at_storage USING photo.object_key;
 IF p_step='received' THEN
  IF item.state<>'PENDING' OR state_at_storage IS DISTINCT FROM 'PRESENT' THEN RETURN 'conflict'; END IF;
  UPDATE scc.vehicle_evidence_photo SET received_at=coalesce(received_at,clock_timestamp()) WHERE id=p_photo;
 ELSE
  IF item.state NOT IN ('CONFIRMED_PENDING_DELETE','CLEARED') OR state_at_storage IS DISTINCT FROM 'ABSENT' THEN RETURN 'conflict'; END IF;
  UPDATE scc.vehicle_evidence_photo SET deleted_at=coalesce(deleted_at,clock_timestamp()) WHERE id=p_photo;
  IF NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo WHERE job_id=p_job AND deleted_at IS NULL) THEN
   DELETE FROM scc.vehicle_evidence_photo WHERE job_id=p_job;
   UPDATE scc.vehicle_evidence_handoff SET state='CLEARED',cleared_at=coalesce(cleared_at,clock_timestamp()) WHERE id=p_job;
  END IF;
 END IF;
 RETURN 'ready';
END $$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_set_policy(uuid,uuid,uuid,uuid,text),
 scc.vehicle_handoff_sole_driver(uuid,uuid,uuid),
 scc.vehicle_handoff_open(uuid,uuid,uuid,uuid,uuid,text,boolean),
 scc.vehicle_handoff_reserve_photo(uuid,uuid,uuid,uuid,uuid,uuid,text,integer,text),
 scc.vehicle_handoff_finish(uuid,uuid,uuid,uuid,uuid,uuid),
 scc.vehicle_handoff_storage_ack(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Scope amendments for an already approved driver, using the invitation request as the authority.
-- This narrow owner API cannot create driving, GPS, or organization permissions.
CREATE FUNCTION scc.vehicle_handoff_owner_action(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_action text,p_request uuid,p_caps text[],p_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $manage$
DECLARE own uuid; garage uuid; driving scc.b09_personal_drive_invitation%ROWTYPE; t timestamptz; result_mode text; caps text[];
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('policy-read','policy-set','member-read','member-set')
  OR (p_action LIKE 'policy-%' AND (p_request IS NOT NULL OR p_caps IS NOT NULL))
  OR (p_action<>'policy-set' AND p_mode IS NOT NULL)
  OR (p_action='policy-set' AND (p_mode IS NULL OR p_mode NOT IN ('SELF','ACCOUNTING')))
  OR (p_action LIKE 'member-%' AND p_request IS NULL)
  OR (p_action='member-read' AND p_caps IS NOT NULL)
  OR (p_action='member-set' AND (p_caps IS NULL OR array_position(p_caps,NULL) IS NOT NULL OR cardinality(p_caps)>10 OR
    NOT p_caps <@ ARRAY['CAPTURE_SUBMIT','CAPTURE_REVIEW','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ',
    'EXPENSE_APPEND','CAPTURE_HISTORY_READ','ACCOUNTING_CONFIRM','SERVICE_APPEND','DOCUMENT_APPEND'] OR
    cardinality(p_caps)<>(SELECT count(DISTINCT cap) FROM unnest(p_caps) AS cap) OR
    ('ACCOUNTING_CONFIRM'=ANY(p_caps) AND NOT ('CAPTURE_REVIEW'=ANY(p_caps)))))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO own FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT v."garageId" INTO garage FROM scc."Vehicle" v WHERE v.id=p_vehicle AND v.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM 1 FROM scc."VehicleOwnershipPeriod" p WHERE p.id=p_period AND p."vehicleId"=p_vehicle
   AND p."garageId"=garage AND p."endedAt" IS NULL AND p."startedAt"<=clock_timestamp() FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc.driver_invitation_link_owner(own,p_vehicle,p_period,garage),false)
  OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='policy-set' THEN
  RETURN jsonb_build_object('status',scc.vehicle_handoff_set_policy(p_subject,p_session,p_vehicle,p_period,p_mode));
 ELSIF p_action='policy-read' THEN
  SELECT p.mode INTO result_mode FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period;
  RETURN jsonb_build_object('status','ready','mode',result_mode,'accountantAssigned',scc.vehicle_handoff_has_accountant(p_vehicle,p_period));
 END IF;
 t:=clock_timestamp();
 SELECT i.* INTO driving FROM scc.driver_invitation_link_request q
 JOIN scc.driver_invitation_link l ON l.id=q.link_id
 JOIN scc.b09_personal_drive_invitation i ON i.id=q.invitation_id AND i.invitee_id=q.requester_id AND i.owner_id=l.owner_id
 JOIN scc."AppUser" u ON u.id=i.invitee_id AND u.status='ACTIVE'
 WHERE q.id=p_request AND l.vehicle_id=p_vehicle AND l.period_id=p_period AND l.garage_id=garage
  AND i.vehicle_id=p_vehicle AND i.period_id=p_period AND i.garage_id=garage AND i.invitee_id<>own
  AND i.revoked_at IS NULL AND i.accepted_at IS NOT NULL AND i.starts_at<=t AND i.ends_at>t
  AND scc.driver_invitation_link_owner(i.owner_id,p_vehicle,p_period,garage) FOR SHARE OF i;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='member-read' THEN
  SELECT g.capabilities INTO caps FROM scc.vehicle_collaborator_grant g WHERE g.vehicle_id=p_vehicle AND g.period_id=p_period
   AND g.member_id=driving.invitee_id AND g.revoked_at IS NULL AND g.source_drive_id=driving.id AND
   g.starts_at<=t AND (g.ends_at IS NULL OR g.ends_at>t);
  RETURN jsonb_build_object('status','ready','capabilities',coalesce(caps,'{}'::text[]));
 END IF;
 -- Preserve an older independent grant rather than silently overwriting a different grant source.
 IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant g WHERE g.vehicle_id=p_vehicle AND g.period_id=p_period
  AND g.member_id=driving.invitee_id AND g.revoked_at IS NULL AND g.source_drive_id IS NULL)
 THEN RETURN '{"status":"conflict"}'; END IF;
 UPDATE scc.vehicle_collaborator_grant SET revoked_at=t WHERE vehicle_id=p_vehicle AND period_id=p_period
  AND member_id=driving.invitee_id AND revoked_at IS NULL AND source_drive_id IS NOT NULL;
 IF cardinality(p_caps)>0 THEN
  INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,ends_at,capabilities,source_drive_id)
  VALUES(p_vehicle,p_period,garage,driving.invitee_id,own,t,CASE WHEN isfinite(driving.ends_at) THEN driving.ends_at ELSE NULL END,p_caps,driving.id);
  IF 'ACCOUNTING_CONFIRM'=ANY(p_caps) THEN
   UPDATE scc.vehicle_evidence_handoff SET requires_accounting=true
   WHERE vehicle_id=p_vehicle AND period_id=p_period AND state='PENDING';
  END IF;
 END IF;
 RETURN '{"status":"ready"}';
END $manage$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_owner_action(uuid,uuid,uuid,uuid,text,uuid,text[],text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_handoff_owner_action(uuid,uuid,uuid,uuid,text,uuid,text[],text) TO scc_app_login;
COMMIT;
