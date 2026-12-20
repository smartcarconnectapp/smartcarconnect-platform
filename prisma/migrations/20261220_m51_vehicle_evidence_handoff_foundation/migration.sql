-- Candidate only. Private, vehicle/ownership-period scoped grants for handoff workflows.
-- Does not create invitations, expose a function to the app, or modify any existing rights.
BEGIN;
CREATE TABLE scc.vehicle_collaborator_grant (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 member_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 appointed_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 starts_at timestamptz NOT NULL, ends_at timestamptz, revoked_at timestamptz,
 capabilities text[] NOT NULL DEFAULT '{}' CHECK (
  array_position(capabilities,NULL) IS NULL AND cardinality(capabilities)>0 AND cardinality(capabilities)<=8
  AND capabilities <@ ARRAY['DRIVE','CAPTURE_SUBMIT','CAPTURE_REVIEW','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ','EXPENSE_APPEND','CAPTURE_HISTORY_READ']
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

-- Internal resolver for the authenticated actor, not a lookup for a browser-supplied account.
-- Lock vehicle/period consistent with record writers, and lock the grant so a concurrent revoke cannot
-- interleave between permission check and a transactional write that consumes this result.
CREATE FUNCTION scc.vehicle_collaborator_scope(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_capability text)
RETURNS TABLE(actor_id uuid,grant_id uuid,garage_id uuid,period_id uuid) LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE actor uuid; selected scc.vehicle_collaborator_grant%ROWTYPE; t timestamptz;
BEGIN
 IF p_capability IS NULL OR p_capability NOT IN (
  'DRIVE','CAPTURE_SUBMIT','CAPTURE_REVIEW','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ','EXPENSE_APPEND','CAPTURE_HISTORY_READ')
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
  OR NOT scc.driver_invitation_link_owner(selected.appointed_by,selected.vehicle_id,selected.period_id,selected.garage_id)
  OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN; END IF;
 RETURN QUERY SELECT actor,selected.id,selected.garage_id,selected.period_id;
END $$;
REVOKE ALL ON FUNCTION scc.vehicle_collaborator_scope(uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Metadata for retained evidence is separate from temporary A14 verification objects.
-- The asset remains private and is not created or read by an application through this migration.
CREATE TABLE scc.vehicle_evidence_handoff (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 vehicle_id uuid NOT NULL, period_id uuid NOT NULL, garage_id uuid NOT NULL,
 submitted_by uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 topic text NOT NULL CHECK(topic IN ('odometer','energy','expense')),
 object_key text NOT NULL UNIQUE CHECK (object_key='vehicle-handoff/'||garage_id::text||'/'||id::text||'.jpg'),
 size_bytes integer NOT NULL CHECK(size_bytes BETWEEN 16 AND 524288),
 checksum text NOT NULL CHECK(checksum ~ '^[0-9a-f]{64}$'),
 state text NOT NULL CHECK(state IN ('RESERVED','PENDING','RECORDED','REJECTED')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), recorded_at timestamptz,
 recorded_by uuid REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 odometer_id uuid, expense_id uuid,
 FOREIGN KEY(period_id,vehicle_id,garage_id) REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId") ON DELETE RESTRICT,
 FOREIGN KEY(odometer_id,vehicle_id,period_id) REFERENCES scc."OdometerRecord"(id,"vehicleId","periodId") ON DELETE RESTRICT,
 FOREIGN KEY(expense_id,vehicle_id,period_id) REFERENCES scc."Expense"(id,"vehicleId","periodId") ON DELETE RESTRICT,
 CHECK (isfinite(created_at) AND (
  (state='RECORDED' AND recorded_by IS NOT NULL AND recorded_at IS NOT NULL AND isfinite(recorded_at) AND recorded_at>=created_at
   AND ((topic='odometer' AND odometer_id IS NOT NULL AND expense_id IS NULL)
     OR (topic IN ('energy','expense') AND expense_id IS NOT NULL AND odometer_id IS NULL)))
  OR (state<>'RECORDED' AND recorded_by IS NULL AND recorded_at IS NULL AND odometer_id IS NULL AND expense_id IS NULL)
 ))
);
CREATE INDEX vehicle_evidence_handoff_inbox ON scc.vehicle_evidence_handoff(vehicle_id,period_id,created_at DESC,id) WHERE state='PENDING';
CREATE UNIQUE INDEX vehicle_evidence_handoff_odometer_once ON scc.vehicle_evidence_handoff(odometer_id) WHERE odometer_id IS NOT NULL;
CREATE UNIQUE INDEX vehicle_evidence_handoff_expense_once ON scc.vehicle_evidence_handoff(expense_id) WHERE expense_id IS NOT NULL;
ALTER TABLE scc.vehicle_evidence_handoff ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.vehicle_evidence_handoff FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Called from the canonical record transaction only, after the record writer has accepted the values.
-- It cannot write ledger amounts or instrument readings. A missing/pending image never changes totals.
CREATE FUNCTION scc.vehicle_evidence_finish(p_subject uuid,p_session uuid,p_vehicle uuid,p_period uuid,p_evidence uuid,p_record uuid)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE who uuid; item scc.vehicle_evidence_handoff%ROWTYPE; needed text;
BEGIN
 SELECT s.actor_id INTO who FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,'CAPTURE_REVIEW') s;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO item FROM scc.vehicle_evidence_handoff w WHERE w.id=p_evidence AND w.vehicle_id=p_vehicle AND w.period_id=p_period FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 needed:=CASE item.topic WHEN 'odometer' THEN 'ODOMETER_APPEND' WHEN 'energy' THEN 'ENERGY_APPEND' ELSE 'EXPENSE_APPEND' END;
 IF NOT EXISTS (SELECT 1 FROM scc.vehicle_collaborator_scope(p_subject,p_session,p_vehicle,p_period,needed))
 THEN RETURN 'denied'; END IF;
 IF item.state='RECORDED' THEN
  RETURN CASE WHEN item.recorded_by=who AND p_record=coalesce(item.odometer_id,item.expense_id) THEN 'ready' ELSE 'conflict' END;
 END IF;
 IF item.state<>'PENDING' THEN RETURN 'conflict'; END IF;
 IF item.topic='odometer' THEN
  PERFORM 1 FROM scc."OdometerRecord" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period
   AND r."recordedById"=who AND r."correctionOfId" IS NULL AND r."resetReason" IS NULL FOR SHARE;
 ELSE
  PERFORM 1 FROM scc."Expense" r WHERE r.id=p_record AND r."vehicleId"=p_vehicle AND r."periodId"=p_period
   AND r."recordedById"=who AND r.status='ACTIVE' AND
    ((item.topic='energy' AND r.kind IN ('FUEL','CHARGING')) OR (item.topic='expense' AND r.kind='GENERAL')) FOR SHARE;
 END IF;
 IF NOT FOUND THEN RETURN 'conflict'; END IF;
 UPDATE scc.vehicle_evidence_handoff SET state='RECORDED',recorded_at=clock_timestamp(),recorded_by=who,
  odometer_id=CASE WHEN item.topic='odometer' THEN p_record END,
  expense_id=CASE WHEN item.topic<>'odometer' THEN p_record END WHERE id=item.id;
 RETURN 'ready';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;
REVOKE ALL ON FUNCTION scc.vehicle_evidence_finish(uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

COMMIT;
