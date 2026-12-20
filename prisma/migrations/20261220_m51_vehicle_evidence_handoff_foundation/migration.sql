-- Candidate only. Private, vehicle/ownership-period scoped grants for handoff workflows.
-- Accountant invitations are separate from driving admission. The API login can only use the narrow management actions.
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
CREATE INDEX vehicle_collaborator_member_queue ON scc.vehicle_collaborator_grant(member_id,vehicle_id) WHERE revoked_at IS NULL;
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
   AND ((item.event_type='TAX' AND r.type IN ('ROAD_TAX','INSPECTION')) OR (item.event_type='INSURANCE' AND r.type IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')));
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
-- Separate accountant link intent; no writes to M49/M50 driving admission.
CREATE TABLE scc.vehicle_accountant_link (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), token_hash bytea NOT NULL UNIQUE,
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 owner_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 created_at timestamptz NOT NULL, expires_at timestamptz NOT NULL, closed_at timestamptz,
 FOREIGN KEY (period_id,vehicle_id,garage_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId"),
 CHECK (octet_length(token_hash)=32 AND expires_at>created_at AND expires_at<=created_at+interval '24 hours')
);
CREATE UNIQUE INDEX vehicle_accountant_link_open ON scc.vehicle_accountant_link(vehicle_id,period_id) WHERE closed_at IS NULL;
CREATE TABLE scc.vehicle_accountant_link_request (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), link_id uuid NOT NULL REFERENCES scc.vehicle_accountant_link(id),
 applicant_id uuid NOT NULL REFERENCES scc."AppUser"(id), requested_at timestamptz NOT NULL,
 grant_id uuid UNIQUE REFERENCES scc.vehicle_collaborator_grant(id),
 UNIQUE(link_id,applicant_id)
);
ALTER TABLE scc.vehicle_accountant_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.vehicle_accountant_link_request ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_accountant_link,scc.vehicle_accountant_link_request FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.vehicle_accountant_invite(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_period uuid,p_ref uuid,p_caps text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $invite$
DECLARE actor uuid; garage uuid; l scc.vehicle_accountant_link%ROWTYPE; r scc.vehicle_accountant_link_request%ROWTYPE;
 g scc.vehicle_collaborator_grant%ROWTYPE; t timestamptz; tok uuid; new_grant uuid;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('issue','close','list','preview','request','approve','revoke','access-set')
 OR (p_action IN ('preview','request') AND (p_vehicle IS NOT NULL OR p_period IS NOT NULL OR p_ref IS NULL))
 OR (p_action IN ('issue','close','list') AND p_ref IS NOT NULL)
 OR (p_action IN ('approve','revoke','access-set') AND p_ref IS NULL)
 OR (p_action<>'access-set' AND p_caps IS NOT NULL)
 OR (p_action='access-set' AND (p_caps IS NULL OR array_position(p_caps,NULL) IS NOT NULL
 OR NOT p_caps <@ ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND','CAPTURE_HISTORY_READ']
 OR cardinality(p_caps)<>(SELECT count(DISTINCT cap) FROM unnest(p_caps) AS cap)
 OR NOT p_caps @> ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action IN ('preview','request') THEN
  SELECT * INTO l FROM scc.vehicle_accountant_link WHERE token_hash=sha256(convert_to(p_ref::text,'UTF8')) FOR UPDATE;
  IF NOT FOUND OR l.owner_id=actor
   OR NOT scc.driver_invitation_link_owner(l.owner_id,l.vehicle_id,l.period_id,l.garage_id)
   OR scc.driver_invitation_link_owner(actor,l.vehicle_id,l.period_id,l.garage_id)
   OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
  SELECT * INTO r FROM scc.vehicle_accountant_link_request WHERE link_id=l.id AND applicant_id=actor;
  IF r.grant_id IS NOT NULL THEN
   IF NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant v WHERE v.id=r.grant_id AND v.member_id=actor
   AND v.vehicle_id=l.vehicle_id AND v.period_id=l.period_id AND v.garage_id=l.garage_id AND v.revoked_at IS NULL
   AND v.starts_at<=clock_timestamp() AND (v.ends_at IS NULL OR v.ends_at>clock_timestamp())
   AND 'ACCOUNTING_CONFIRM'=ANY(v.capabilities) AND scc.driver_invitation_link_owner(v.appointed_by,v.vehicle_id,v.period_id,v.garage_id))
    THEN RETURN '{"status":"denied"}'; END IF;
   RETURN '{"status":"ready","state":"approved"}';
  END IF;
  IF l.closed_at IS NOT NULL OR l.expires_at<=clock_timestamp() THEN RETURN '{"status":"denied"}'; END IF;
  IF r.id IS NULL AND p_action='request' THEN
   IF (SELECT count(*) FROM scc.vehicle_accountant_link_request WHERE link_id=l.id)>=10 THEN RETURN '{"status":"conflict"}'; END IF;
   INSERT INTO scc.vehicle_accountant_link_request(link_id,applicant_id,requested_at) VALUES(l.id,actor,clock_timestamp()) RETURNING * INTO r;
  END IF;
  RETURN jsonb_build_object('status','ready','state',CASE WHEN r.id IS NULL THEN 'new' ELSE 'pending' END);
 END IF;
 SELECT v."garageId" INTO garage FROM scc."Vehicle" v WHERE v.id=p_vehicle AND v.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 PERFORM 1 FROM scc."VehicleOwnershipPeriod" p WHERE p.id=p_period AND p."vehicleId"=p_vehicle
 AND p."garageId"=garage AND p."endedAt" IS NULL AND p."startedAt"<=clock_timestamp() FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc.driver_invitation_link_owner(actor,p_vehicle,p_period,garage),false)
 OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 t:=clock_timestamp();
 IF p_action='list' THEN
  RETURN jsonb_build_object('status','ready','open',EXISTS(SELECT 1 FROM scc.vehicle_accountant_link h
   WHERE h.vehicle_id=p_vehicle AND h.period_id=p_period AND h.closed_at IS NULL AND h.expires_at>t),
   'requests',coalesce((SELECT jsonb_agg(to_jsonb(z)) FROM (
    SELECT q.id AS "requestId",coalesce(nullif(left(btrim(u."displayName"),120),''),'SmartCarConnect') AS name,
    right(u.id::text,8) AS suffix, CASE WHEN cg.id IS NULL THEN 'pending' ELSE 'approved' END AS state,
    coalesce(cg.capabilities,'{}'::text[]) AS capabilities
    FROM scc.vehicle_accountant_link h JOIN scc.vehicle_accountant_link_request q ON q.link_id=h.id
    JOIN scc."AppUser" u ON u.id=q.applicant_id AND u.status='ACTIVE'
    LEFT JOIN scc.vehicle_collaborator_grant cg ON cg.id=q.grant_id
    WHERE h.vehicle_id=p_vehicle AND h.period_id=p_period AND h.garage_id=garage
     AND ((q.grant_id IS NULL AND h.closed_at IS NULL AND h.expires_at>t AND h.owner_id=actor)
      OR (cg.id IS NOT NULL AND cg.revoked_at IS NULL))
    ORDER BY q.requested_at DESC LIMIT 50
   ) z),'[]'::jsonb));
 END IF;
 IF p_action IN ('issue','close') THEN
  UPDATE scc.vehicle_accountant_link SET closed_at=t WHERE vehicle_id=p_vehicle AND period_id=p_period AND closed_at IS NULL;
  IF p_action='close' THEN RETURN '{"status":"ready"}'; END IF;
  tok:=gen_random_uuid();
  INSERT INTO scc.vehicle_accountant_link(token_hash,vehicle_id,period_id,garage_id,owner_id,created_at,expires_at)
  VALUES(sha256(convert_to(tok::text,'UTF8')),p_vehicle,p_period,garage,actor,t,t+interval '24 hours');
  RETURN jsonb_build_object('status','ready','token',tok);
 END IF;
 SELECT h.* INTO l FROM scc.vehicle_accountant_link h JOIN scc.vehicle_accountant_link_request q ON q.link_id=h.id
 WHERE q.id=p_ref AND h.vehicle_id=p_vehicle AND h.period_id=p_period AND h.garage_id=garage FOR UPDATE OF h;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO r FROM scc.vehicle_accountant_link_request WHERE id=p_ref FOR UPDATE;
 IF p_action='approve' AND r.grant_id IS NULL THEN
  IF l.owner_id<>actor OR l.closed_at IS NOT NULL OR l.expires_at<=clock_timestamp() OR r.applicant_id=actor
  OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=r.applicant_id AND status='ACTIVE')
  OR scc.driver_invitation_link_owner(r.applicant_id,p_vehicle,p_period,garage) THEN RETURN '{"status":"denied"}'; END IF;
  IF EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant cg WHERE cg.vehicle_id=p_vehicle AND cg.period_id=p_period
   AND cg.member_id=r.applicant_id AND cg.revoked_at IS NULL) THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.vehicle_collaborator_grant(vehicle_id,period_id,garage_id,member_id,appointed_by,starts_at,capabilities)
  VALUES(p_vehicle,p_period,garage,r.applicant_id,actor,t,ARRAY['CAPTURE_REVIEW','ACCOUNTING_CONFIRM']) RETURNING id INTO new_grant;
  UPDATE scc.vehicle_accountant_link_request SET grant_id=new_grant WHERE id=r.id;
  UPDATE scc.vehicle_accountant_link SET closed_at=t WHERE id=l.id;
  UPDATE scc.vehicle_evidence_handoff SET requires_accounting=true WHERE vehicle_id=p_vehicle AND period_id=p_period AND state='PENDING';
  RETURN '{"status":"ready"}';
 END IF;
 SELECT * INTO g FROM scc.vehicle_collaborator_grant WHERE id=r.grant_id AND member_id=r.applicant_id
 AND vehicle_id=p_vehicle AND period_id=p_period AND garage_id=garage AND source_drive_id IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='revoke' THEN
  UPDATE scc.vehicle_collaborator_grant SET revoked_at=coalesce(revoked_at,t) WHERE id=g.id;
  RETURN '{"status":"ready"}';
 END IF;
 IF g.revoked_at IS NOT NULL THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='access-set' THEN UPDATE scc.vehicle_collaborator_grant SET capabilities=p_caps WHERE id=g.id; END IF;
 RETURN '{"status":"ready"}';
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $invite$;
REVOKE ALL ON FUNCTION scc.vehicle_accountant_invite(uuid,uuid,text,uuid,uuid,uuid,text[]) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_accountant_invite(uuid,uuid,text,uuid,uuid,uuid,text[]) TO scc_app_login;
-- Work queue uses only active grants and the current ownership period. No file URLs,
-- storage identifiers, plates, GPS, users, expenses, or completed history are returned.
-- Discover only the existing writer privileges a sole driver may use directly.
CREATE FUNCTION scc.vehicle_handoff_direct_types(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_actor uuid)
RETURNS text[] LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $direct$
DECLARE types text[];
BEGIN
 IF NOT EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='SELF'
    AND scc.driver_invitation_link_owner(p.manager_id,p_vehicle,p_period,p.garage_id))
  OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period) OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,p_actor)
 THEN RETURN '{}'::text[]; END IF;
 SELECT coalesce(array_agg(x.ev ORDER BY x.n),'{}'::text[]) INTO types
 FROM (VALUES
  (1,'ODOMETER','ODOMETER_APPEND'),(2,'FUEL','ENERGY_APPEND'),(3,'CHARGING','ENERGY_APPEND'),(4,'EXPENSE','EXPENSE_APPEND'),
  (5,'OIL_CHANGE','SERVICE_APPEND'),(6,'TIMING_BELT','SERVICE_APPEND'),(7,'TIRES','SERVICE_APPEND'),(8,'BRAKES','SERVICE_APPEND'),
  (9,'SERVICE','SERVICE_APPEND'),(10,'TAX','DOCUMENT_APPEND'),(11,'INSURANCE','DOCUMENT_APPEND')
 ) AS x(n,ev,cap)
 WHERE EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,x.cap) g WHERE g.actor_id=p_actor);
 RETURN types;
END $direct$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_direct_types(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.vehicle_handoff_queue(p_subject uuid,p_session uuid,p_after uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $queue$
DECLARE actor uuid; vehicles jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO actor FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 WITH scoped AS MATERIALIZED (
  SELECT g.vehicle_id,g.period_id,g.garage_id,r.can_review,r.can_submit,r.direct_types
  FROM scc.vehicle_collaborator_grant g
  CROSS JOIN LATERAL (
   SELECT CASE WHEN 'CAPTURE_REVIEW'=ANY(g.capabilities) THEN EXISTS(
    SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,g.vehicle_id,g.period_id,'CAPTURE_REVIEW') s WHERE s.grant_id=g.id
   ) ELSE false END AS can_review,
   CASE WHEN 'CAPTURE_SUBMIT'=ANY(g.capabilities) THEN EXISTS(
    SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,g.vehicle_id,g.period_id,'CAPTURE_SUBMIT') s WHERE s.grant_id=g.id
   ) ELSE false END AS can_submit,
   CASE WHEN g.capabilities && ARRAY['ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_APPEND','SERVICE_APPEND','DOCUMENT_APPEND']
   THEN scc.vehicle_handoff_direct_types(p_subject,p_session,g.vehicle_id,g.period_id,actor) ELSE '{}'::text[] END AS direct_types
   OFFSET 0
  ) r
  WHERE g.member_id=actor AND g.revoked_at IS NULL AND (p_after IS NULL OR g.vehicle_id>p_after)
   AND (r.can_review OR r.can_submit OR cardinality(r.direct_types)>0)
  ORDER BY g.vehicle_id LIMIT 51
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'vehicleId',s.vehicle_id,'periodId',s.period_id,
  'label',left(coalesce(nullif(btrim(v.nickname),''),nullif(concat_ws(' ',
   coalesce(nullif(btrim(v."enteredMake"),''),mk.name),coalesce(nullif(btrim(v."enteredModel"),''),vm.name)),''),'รถ'),120),
  'canReview',s.can_review,'canSubmit',s.can_submit,'directTypes',s.direct_types,'jobs',q.jobs
 ) ORDER BY s.vehicle_id),'[]'::jsonb)
 INTO vehicles
 FROM scoped s
 JOIN scc."Vehicle" v ON v.id=s.vehicle_id
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId"
 LEFT JOIN scc."VehicleModel" vm ON vm.id=v."modelId"
 CROSS JOIN LATERAL (
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'jobId',w.id,'eventType',w.event_type,'state',w.state,'createdAt',w.created_at,
   'odometerPhotos',f.odometer,'billPhotos',f.bills
  ) ORDER BY w.created_at,w.id),'[]'::jsonb) AS jobs
  FROM scc.vehicle_evidence_handoff w
  CROSS JOIN LATERAL (
   SELECT count(*) FILTER (WHERE a.kind='ODOMETER') AS odometer,
          count(*) FILTER (WHERE a.kind='BILL') AS bills
   FROM scc.vehicle_evidence_photo a
   WHERE a.job_id=w.id AND w.state='PENDING' AND a.received_at IS NOT NULL AND a.deleted_at IS NULL
  ) f
  WHERE w.vehicle_id=s.vehicle_id AND w.period_id=s.period_id AND w.garage_id=s.garage_id AND w.state<>'CLEARED'
   AND ((s.can_submit AND w.submitted_by=actor)
    OR (s.can_review AND (w.state='CONFIRMED_PENDING_DELETE' OR f.odometer+f.bills>0)))
 ) q;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 RETURN jsonb_build_object('status','ready','vehicles',vehicles);
END $queue$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_queue(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_handoff_queue(uuid,uuid,uuid) TO scc_app_login;
-- Temporary bytes travel only through the API. Keep them in the same transaction as
-- the reservation so a failed upload cannot leave a reserved slot or late write.
CREATE TABLE scc.vehicle_evidence_blob (
 photo_id uuid PRIMARY KEY REFERENCES scc.vehicle_evidence_photo(id) ON DELETE RESTRICT,
 content bytea NOT NULL CHECK(octet_length(content) BETWEEN 16 AND 524288)
);
ALTER TABLE scc.vehicle_evidence_blob ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_evidence_blob FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc_auth_private.vehicle_handoff_blob_state(p_key text)
RETURNS text LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $blob$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p
 JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE p.object_key=p_key)
 THEN 'PRESENT' ELSE 'ABSENT' END
$blob$;
REVOKE ALL ON FUNCTION scc_auth_private.vehicle_handoff_blob_state(text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.vehicle_handoff_photo_action(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,
 p_action text,p_event text,p_photo uuid,p_kind text,p_bytes bytea)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $photos$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; dig text; sz integer; result text; response jsonb; added boolean;
BEGIN
 IF p_vehicle IS NULL OR p_period IS NULL OR p_job IS NULL OR p_action IS NULL
  OR p_action NOT IN ('upload','list','view')
  OR (p_action='upload' AND (p_event IS NULL OR p_photo IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ODOMETER','BILL') OR p_bytes IS NULL))
  OR (p_action<>'upload' AND (p_event IS NOT NULL OR p_kind IS NOT NULL OR p_bytes IS NOT NULL))
  OR (p_action='list' AND p_photo IS NOT NULL) OR (p_action='view' AND p_photo IS NULL)
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='upload' THEN
  SELECT actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT');
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  sz:=octet_length(p_bytes);
  IF sz NOT BETWEEN 16 AND 524288 THEN RETURN '{"status":"invalid"}'; END IF;
  IF substring(p_bytes FROM 1 FOR 2)<>decode('ffd8','hex') OR substring(p_bytes FROM sz-1 FOR 2)<>decode('ffd9','hex')
  THEN RETURN '{"status":"invalid"}'; END IF;
  dig:=encode(sha256(p_bytes),'hex');
  PERFORM pg_advisory_xact_lock(hashtextextended('scc-vehicle-evidence-photo:'||p_vehicle::text,0));
  SELECT * INTO item FROM scc.vehicle_evidence_handoff WHERE id=p_job;
  IF FOUND THEN
   IF item.vehicle_id<>p_vehicle OR item.period_id<>p_period OR item.submitted_by<>who THEN RETURN '{"status":"denied"}'; END IF;
   IF item.event_type<>p_event OR item.state<>'PENDING' THEN RETURN '{"status":"conflict"}'; END IF;
   IF EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
    WHERE p.id=p_photo AND p.job_id=p_job AND p.kind=p_kind AND p.checksum=dig AND p.received_at IS NOT NULL)
   THEN RETURN '{"status":"ready"}'; END IF;
  END IF;
  IF (SELECT coalesce(sum(p.size_bytes),0) FROM scc.vehicle_evidence_handoff w JOIN scc.vehicle_evidence_photo p ON p.job_id=w.id
      JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE w.vehicle_id=p_vehicle)+sz>8388608
  THEN RETURN '{"status":"limit"}'; END IF;
  result:=scc.vehicle_handoff_open(p_subject,p_session,p_vehicle,p_period,p_job,p_event,true);
  IF result<>'ready' THEN RETURN jsonb_build_object('status',result); END IF;
  -- If this is a new job, never keep the draft when reservation fails.
  added:=item.id IS NULL;
  result:=scc.vehicle_handoff_reserve_photo(p_subject,p_session,p_vehicle,p_period,p_job,p_photo,p_kind,sz,dig);
  IF result<>'ready' THEN
   IF added THEN DELETE FROM scc.vehicle_evidence_handoff WHERE id=p_job; END IF;
   RETURN jsonb_build_object('status',result);
  END IF;
  INSERT INTO scc.vehicle_evidence_blob(photo_id,content) VALUES(p_photo,p_bytes) ON CONFLICT DO NOTHING;
  IF NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_blob WHERE photo_id=p_photo AND content=p_bytes) THEN RAISE EXCEPTION 'photo consistency'; END IF;
  UPDATE scc.vehicle_evidence_photo SET received_at=coalesce(received_at,clock_timestamp()) WHERE id=p_photo AND job_id=p_job;
  RETURN '{"status":"ready"}';
 END IF;
 SELECT actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW');
 IF NOT FOUND THEN
  SELECT actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_SUBMIT');
  IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.vehicle_evidence_handoff w WHERE w.id=p_job AND w.vehicle_id=p_vehicle
   AND w.period_id=p_period AND w.submitted_by=who) THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.id=p_job AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR SHARE;
 IF NOT FOUND OR item.state<>'PENDING' OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
 THEN RETURN '{"status":"denied"}'; END IF;
 IF p_action='list' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('photoId',p.id,'kind',p.kind) ORDER BY p.kind DESC,p.created_at,p.id),'[]'::jsonb) INTO response
   FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
   WHERE p.job_id=p_job AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
  RETURN jsonb_build_object('status','ready','photos',response,
   'canOdometer',EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ODOMETER_APPEND')),
   'canConfirm', EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,
   CASE item.event_type WHEN 'ODOMETER' THEN 'ODOMETER_APPEND' WHEN 'FUEL' THEN 'ENERGY_APPEND' WHEN 'CHARGING' THEN 'ENERGY_APPEND'
    WHEN 'EXPENSE' THEN 'EXPENSE_APPEND' WHEN 'TAX' THEN 'DOCUMENT_APPEND' WHEN 'INSURANCE' THEN 'DOCUMENT_APPEND' ELSE 'SERVICE_APPEND' END))
   AND CASE WHEN item.requires_accounting OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period)
    OR EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='ACCOUNTING')
    THEN EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
     AND EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
    ELSE item.submitted_by=who AND scc.vehicle_handoff_sole_driver(p_vehicle,p_period,who) END);

 END IF;
 SELECT jsonb_build_object('status','ready','image',replace(encode(b.content,'base64'),chr(10),''))
 INTO response FROM scc.vehicle_evidence_photo p JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id
 WHERE p.job_id=p_job AND p.id=p_photo AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
 RETURN coalesce(response,'{"status":"denied"}'::jsonb);
END $photos$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_photo_action(uuid,uuid,uuid,uuid,uuid,text,text,uuid,text,bytea) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_handoff_photo_action(uuid,uuid,uuid,uuid,uuid,text,text,uuid,text,bytea) TO scc_app_login;
-- One write transaction per event: canonical rows first, then close the exact
-- reviewed photo set. If any step fails, the canonical rows and photos are unchanged.
ALTER TABLE scc.vehicle_evidence_handoff ADD COLUMN confirmation_digest text CHECK(confirmation_digest~'^[0-9a-f]{64}$');

CREATE FUNCTION scc.vehicle_handoff_confirm(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_job uuid,p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $confirm$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; cap text; ev text; dig text; supplied uuid[]; actual uuid[];
 when_at timestamptz; started timestamptz; km integer; odo uuid; writer record; category uuid;
 money numeric; qty numeric; exp_kind scc."ExpenseKind"; note text; work_label text; prior_km integer; following_km integer;
 answer text; direct boolean; doc_type scc."VehicleComplianceType"; effective date; expiry date; event_day date;
 previous uuid; previous_expiry date; previous_effective date; active_docs integer;
BEGIN
 IF p_vehicle IS NULL OR p_period IS NULL OR p_job IS NULL OR p_data IS NULL OR jsonb_typeof(p_data)<>'object'
  OR pg_column_size(p_data)>6144 THEN RETURN '{"status":"invalid"}'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_data) AS j(key,value)
   WHERE (key='photos' AND jsonb_typeof(value)<>'array') OR (key<>'photos' AND
    (key NOT IN ('occurredAt','odometerKm','amount','quantity','note','category','directEvent','documentType','effectiveFrom','expiresOn','renewCurrent') OR jsonb_typeof(value)<>'string'
      OR length(value#>>'{}')>300 OR (value#>>'{}')~'[[:cntrl:]]')))
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF coalesce(p_data->>'occurredAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$'
  OR NOT (p_data ? 'photos') OR jsonb_array_length(p_data->'photos')>9
  OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_data->'photos') AS j(value)
    WHERE jsonb_typeof(value)<>'string' OR (value#>>'{}')!~'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
 THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT coalesce(array_agg(v::uuid ORDER BY v::uuid),'{}'::uuid[]) INTO supplied FROM jsonb_array_elements_text(p_data->'photos') v;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT u.id INTO who FROM scc."AppUser" u WHERE u."authSubject"=p_subject AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_grant g
   WHERE g.member_id=who AND g.vehicle_id=p_vehicle AND g.period_id=p_period AND g.revoked_at IS NULL)
 THEN RETURN '{"status":"denied"}'; END IF;
 -- Serialize with the existing personal/fleet canonical writers (vehicle lock first).
 SELECT p."startedAt" INTO started FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p
   ON p."vehicleId"=v.id AND p."garageId"=v."garageId"
   WHERE v.id=p_vehicle AND v.status='ACTIVE' AND p.id=p_period AND p."endedAt" IS NULL
   FOR UPDATE OF v FOR SHARE OF p;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.id=p_job AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR UPDATE;
 direct:=p_data ? 'directEvent';
 IF item.id IS NULL AND NOT direct THEN RETURN '{"status":"denied"}'; END IF;
 ev:=coalesce(item.event_type,p_data->>'directEvent');
 IF direct AND (ev IS DISTINCT FROM p_data->>'directEvent' OR cardinality(supplied)<>0) THEN RETURN '{"status":"invalid"}'; END IF;
 cap:=CASE ev WHEN 'ODOMETER' THEN 'ODOMETER_APPEND' WHEN 'FUEL' THEN 'ENERGY_APPEND' WHEN 'CHARGING' THEN 'ENERGY_APPEND'
  WHEN 'EXPENSE' THEN 'EXPENSE_APPEND' WHEN 'TAX' THEN 'DOCUMENT_APPEND' WHEN 'INSURANCE' THEN 'DOCUMENT_APPEND' WHEN 'OIL_CHANGE' THEN 'SERVICE_APPEND' WHEN 'TIMING_BELT' THEN 'SERVICE_APPEND'
  WHEN 'TIRES' THEN 'SERVICE_APPEND' WHEN 'BRAKES' THEN 'SERVICE_APPEND' WHEN 'SERVICE' THEN 'SERVICE_APPEND' END;
 IF cap IS NULL THEN RETURN '{"status":"unsupported"}'; END IF;
 SELECT * INTO writer FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,cap);
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF item.id IS NOT NULL AND (item.requires_accounting OR scc.vehicle_handoff_has_accountant(p_vehicle,p_period)
  OR EXISTS(SELECT 1 FROM scc.vehicle_handoff_policy p WHERE p.vehicle_id=p_vehicle AND p.period_id=p_period AND p.mode='ACCOUNTING')) THEN
  IF direct OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW'))
   OR NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ACCOUNTING_CONFIRM'))
  THEN RETURN '{"status":"denied"}'; END IF;
 ELSE
  IF (item.id IS NOT NULL AND item.submitted_by<>who) OR NOT scc.vehicle_handoff_sole_driver(p_vehicle,p_period,who)
  THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 dig:=encode(sha256(convert_to(((p_data-'photos')||jsonb_build_object('photos',supplied))::text,'UTF8')),'hex');
 IF item.id IS NOT NULL AND item.state<>'PENDING' THEN
  IF item.state='CLEARED' AND item.recorded_by=who AND item.confirmation_digest=dig THEN
   RETURN jsonb_build_object('status','ready','recordId',coalesce(item.odometer_id,item.expense_id,item.service_id,item.document_id),'replayed',true);
  END IF;
  RETURN '{"status":"conflict"}';
 END IF;
 IF item.id IS NOT NULL AND direct THEN RETURN '{"status":"conflict"}'; END IF;
 SELECT coalesce(array_agg(p.id ORDER BY p.id),'{}'::uuid[]) INTO actual FROM scc.vehicle_evidence_photo p
  JOIN scc.vehicle_evidence_blob b ON b.photo_id=p.id WHERE p.job_id=p_job AND p.received_at IS NOT NULL AND p.deleted_at IS NULL;
 IF actual IS DISTINCT FROM supplied OR (NOT direct AND cardinality(actual)=0)
  OR (SELECT count(*) FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job)<>cardinality(actual)
 THEN RETURN '{"status":"conflict"}'; END IF;
 when_at:=(p_data->>'occurredAt')::timestamptz;
 IF when_at<started OR when_at>clock_timestamp()+interval '1 minute' THEN RETURN '{"status":"invalid"}'; END IF;
 IF p_data ? 'odometerKm' THEN
  IF (p_data->>'odometerKm')!~'^[0-9]{1,9}$' THEN RETURN '{"status":"invalid"}'; END IF;
  IF cap<>'ODOMETER_APPEND' AND NOT EXISTS(SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'ODOMETER_APPEND'))
  THEN RETURN '{"status":"denied"}'; END IF;
  km:=(p_data->>'odometerKm')::integer;
  -- Respect the actual chronology, including meter resets and approved corrections.
  SELECT o."valueKm" INTO prior_km FROM scc."OdometerRecord" o
   WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt"<=when_at
    AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
   ORDER BY o."occurredAt" DESC,o.id DESC LIMIT 1;
  SELECT CASE WHEN o."resetReason" IS NULL THEN o."valueKm" END INTO following_km FROM scc."OdometerRecord" o
   WHERE o."vehicleId"=p_vehicle AND o."periodId"=p_period AND o."occurredAt">=when_at
    AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
    AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
   ORDER BY o."occurredAt",o.id LIMIT 1;
  IF km<prior_km OR km>following_km THEN RETURN '{"status":"odometer_conflict"}'; END IF;
 ELSIF ev='ODOMETER' OR EXISTS(SELECT 1 FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job AND p.kind='ODOMETER')
 THEN RETURN '{"status":"invalid"}'; END IF;
 IF cap='DOCUMENT_APPEND' THEN
  IF coalesce(p_data->>'documentType','') NOT IN (CASE WHEN ev='TAX' THEN 'ROAD_TAX' ELSE 'COMPULSORY_INSURANCE' END,
     CASE WHEN ev='TAX' THEN 'INSPECTION' ELSE 'VOLUNTARY_INSURANCE' END)
   OR coalesce(p_data->>'effectiveFrom','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR coalesce(p_data->>'expiresOn','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR p_data->>'renewCurrent' IS DISTINCT FROM 'yes' THEN RETURN '{"status":"invalid"}'; END IF;
  doc_type:=(p_data->>'documentType')::scc."VehicleComplianceType";
  effective:=(p_data->>'effectiveFrom')::date; expiry:=(p_data->>'expiresOn')::date;
  event_day:=(when_at AT TIME ZONE 'Asia/Bangkok')::date;
  IF effective<(started AT TIME ZONE 'Asia/Bangkok')::date OR expiry<effective OR expiry>date '2200-01-01' THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT count(*) INTO active_docs FROM scc."VehicleDocumentExpiry" d
   WHERE d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d.type=doc_type AND d.status='ACTIVE'
   AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id);
  IF active_docs>1 THEN RETURN '{"status":"document_conflict"}'; END IF;
  SELECT d.id,d."expiresOn",d."effectiveFrom" INTO previous,previous_expiry,previous_effective FROM scc."VehicleDocumentExpiry" d
   WHERE d."vehicleId"=p_vehicle AND d."periodId"=p_period AND d.type=doc_type AND d.status='ACTIVE'
   AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id)
   FOR UPDATE;
  IF previous IS NOT NULL AND ((previous_expiry IS NOT NULL AND expiry<=previous_expiry)
    OR (previous_effective IS NOT NULL AND effective<previous_effective)) THEN RETURN '{"status":"document_conflict"}'; END IF;
 ELSIF p_data ?| ARRAY['documentType','effectiveFrom','expiresOn','renewCurrent'] THEN RETURN '{"status":"invalid"}'; END IF;
 note:=nullif(btrim(p_data->>'note'),'');
 IF cap IN ('ENERGY_APPEND','EXPENSE_APPEND') THEN
  IF coalesce(p_data->>'amount','')!~'^[0-9]{1,10}([.][0-9]{1,2})?$' THEN RETURN '{"status":"invalid"}'; END IF;
  money:=(p_data->>'amount')::numeric;
  IF money<=0 OR (cap<>'ENERGY_APPEND' AND p_data ? 'quantity') OR (cap='ENERGY_APPEND' AND p_data ? 'category')
  THEN RETURN '{"status":"invalid"}'; END IF;
  IF p_data ? 'quantity' THEN
   IF (p_data->>'quantity')!~'^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN '{"status":"invalid"}'; END IF;
   qty:=(p_data->>'quantity')::numeric; IF qty<=0 THEN RETURN '{"status":"invalid"}'; END IF;
  END IF;
  IF cap='EXPENSE_APPEND' AND coalesce(p_data->>'category','') NOT IN
   ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','CAR_WASH','ACCESSORIES','OTHER')
  THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT id INTO category FROM scc."ExpenseCategory" WHERE code=CASE WHEN ev='EXPENSE' THEN p_data->>'category' ELSE ev END AND status='ACTIVE';
  IF NOT FOUND THEN RETURN '{"status":"unavailable"}'; END IF;
  exp_kind:=(CASE WHEN ev='EXPENSE' THEN 'GENERAL' ELSE ev END)::scc."ExpenseKind";
 ELSIF p_data ?| ARRAY['amount','quantity','category'] OR (ev='ODOMETER' AND note IS NOT NULL) THEN RETURN '{"status":"invalid"}'; END IF;
 IF direct THEN
  answer:=scc.vehicle_handoff_open(p_subject,p_session,p_vehicle,p_period,p_job,ev,false);
  IF answer<>'ready' THEN RETURN jsonb_build_object('status',answer); END IF;
 END IF;
 IF km IS NOT NULL THEN
  odo:=p_job;
  INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","idempotencyKey","updatedAt")
   VALUES(odo,p_vehicle,p_period,when_at,km,'MANUAL',who,'m51:'||p_job::text,clock_timestamp());
 END IF;
 IF cap='SERVICE_APPEND' THEN
  work_label:=CASE ev WHEN 'OIL_CHANGE' THEN 'เปลี่ยนถ่ายน้ำมันเครื่อง' WHEN 'TIMING_BELT' THEN 'เปลี่ยนสายพานไทม์มิง'
   WHEN 'TIRES' THEN 'เปลี่ยนยาง' WHEN 'BRAKES' THEN 'งานเบรก' ELSE 'ซ่อมบำรุง' END;
  INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","odometerRecordId",summary,"recordedById","idempotencyKey","updatedAt")
   VALUES(p_job,p_vehicle,p_period,when_at,work_label,odo,note,who,'m51:'||p_job::text,clock_timestamp());
 ELSIF cap='DOCUMENT_APPEND' THEN
  INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","effectiveFrom","recordedById","supersedesId",
    note,"requestDigest","odometerRecordId","updatedAt")
   VALUES(p_job,p_vehicle,p_period,doc_type,expiry,effective,who,previous,note,dig,odo,clock_timestamp());
  IF doc_type='ROAD_TAX' THEN
   INSERT INTO scc."VehicleTaxRecord"(id,"vehicleId","periodId","expiryId","paidOn","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,event_day,clock_timestamp());
  ELSIF doc_type='INSPECTION' THEN
   INSERT INTO scc."VehicleInspectionRecord"(id,"vehicleId","periodId","expiryId","inspectedOn","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,event_day,clock_timestamp());
  ELSE
   INSERT INTO scc."VehicleInsurancePolicy"(id,"vehicleId","periodId","expiryId",type,"updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,doc_type,clock_timestamp());
  END IF;
 ELSIF cap IN ('EXPENSE_APPEND','ENERGY_APPEND') THEN
  INSERT INTO scc."Expense"(id,"vehicleId","periodId","occurredAt","categoryId",amount,currency,kind,note,"recordedById","odometerRecordId","idempotencyKey","updatedAt")
   VALUES(p_job,p_vehicle,p_period,when_at,category,money,'THB',exp_kind,note,who,odo,'m51:'||p_job::text,clock_timestamp());
  IF ev='FUEL' THEN INSERT INTO scc."FuelRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId",litres,"quantitySource","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,odo,qty,CASE WHEN qty IS NOT NULL THEN 'MANUAL'::scc."ObservationSource" END,clock_timestamp());
  ELSIF ev='CHARGING' THEN INSERT INTO scc."ChargingRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","kWh","quantitySource","updatedAt")
    VALUES(gen_random_uuid(),p_vehicle,p_period,p_job,odo,qty,CASE WHEN qty IS NOT NULL THEN 'MANUAL'::scc."ObservationSource" END,clock_timestamp());
  END IF;
  SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
  SET CONSTRAINTS scc.expense_detail_required DEFERRED;
 END IF;
 answer:=scc.vehicle_handoff_finish(p_subject,p_session,p_vehicle,p_period,p_job,p_job);
 IF answer IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'handoff write rejected' USING ERRCODE='P5101'; END IF;
 DELETE FROM scc.vehicle_evidence_blob b WHERE b.photo_id=ANY(actual);
 DELETE FROM scc.vehicle_evidence_photo p WHERE p.job_id=p_job;
 UPDATE scc.vehicle_evidence_handoff SET state='CLEARED',cleared_at=coalesce(cleared_at,clock_timestamp()),confirmation_digest=dig
  WHERE id=p_job AND state IN ('CONFIRMED_PENDING_DELETE','CLEARED');
 IF NOT FOUND THEN RAISE EXCEPTION 'handoff close rejected' USING ERRCODE='P5101'; END IF;
 RETURN jsonb_build_object('status','ready','recordId',p_job,'replayed',false);
EXCEPTION
 WHEN SQLSTATE 'P5101' OR unique_violation THEN RETURN '{"status":"conflict"}';
 WHEN invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range OR check_violation OR foreign_key_violation THEN RETURN '{"status":"invalid"}';
END $confirm$;
REVOKE ALL ON FUNCTION scc.vehicle_handoff_confirm(uuid,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.vehicle_handoff_confirm(uuid,uuid,uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
