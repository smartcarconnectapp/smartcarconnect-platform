-- Candidate only. Apply in the same transaction as the intent schema under
-- scc_migration_login. No application grants in this file.
CREATE FUNCTION scc.account_stop_v1(sub uuid,sid uuid,req uuid,op text,nonce uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $stop$
DECLARE actor uuid; info jsonb; entry record; one_id uuid; payload jsonb; issued uuid;
 ticket scc.account_stop_confirmation%ROWTYPE; fingerprint bytea; session_key bytea;
 cars uuid[]:='{}'; periods uuid[]:='{}'; drafts uuid[]:='{}'; labels jsonb:='[]'; draft_info jsonb:='[]';
BEGIN
 IF op IS NULL OR op NOT IN ('preview','confirm') OR (op='confirm')<>(nonce IS NOT NULL) THEN RETURN '{"status":"invalid"}';END IF;
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}';END IF;
 SELECT a.id INTO actor FROM scc."AppUser" a WHERE a."authSubject"=sub AND a.status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 PERFORM 1 FROM scc."DeletionRequest" d WHERE d.id=req AND d."userId"=actor AND d.scope='ACCOUNT'
  AND d.state='PENDING' AND d."completedAt" IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 session_key:=sha256(convert_to(sid::text||':'||req::text,'UTF8'));
 SELECT * INTO ticket FROM scc.account_stop_confirmation WHERE request_id=req AND actor_id=actor FOR UPDATE;
 IF ticket.stopped_at IS NOT NULL THEN
  IF op='confirm' AND (ticket.challenge IS DISTINCT FROM nonce OR ticket.binding IS DISTINCT FROM session_key) THEN RETURN '{"status":"conflict"}';END IF;
  RETURN jsonb_build_object('status','stopped','vehicles',ticket.vehicle_count,'drafts',ticket.intake_count,'completed',false);
 END IF;
 IF op='confirm' AND (ticket.challenge IS DISTINCT FROM nonce OR ticket.binding IS DISTINCT FROM session_key OR ticket.valid_until<=clock_timestamp())
 THEN RETURN '{"status":"conflict"}';END IF;
 IF EXISTS(SELECT FROM scc."FleetMembership" m WHERE m."userId"=actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL)
 THEN RETURN '{"status":"review_required"}';END IF;
 info:=scc.account_vehicle_intent_v1(sub,sid,req,NULL,NULL,NULL);
 IF info->>'status' IS DISTINCT FROM 'review' OR info->>'completed' IS DISTINCT FROM 'false'
  OR info->>'unresolved' IS DISTINCT FROM '0' OR jsonb_typeof(info->'vehicles') IS DISTINCT FROM 'array'
  OR EXISTS(SELECT FROM jsonb_array_elements(info->'vehicles') v WHERE v->>'choice' IS DISTINCT FROM 'stop_recording'
     OR v->>'kind' IS DISTINCT FROM 'PERSONAL' OR v->>'awaitingAcceptance' IS DISTINCT FROM 'false')
 THEN RETURN '{"status":"review_required"}'; END IF;
 FOR entry IN SELECT p.id AS pid,v.id AS vid,g.id AS gid FROM scc."VehicleOwnershipPeriod" p
 JOIN scc."Vehicle" v ON v.id=p."vehicleId" AND v."garageId"=p."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=p."garageId" AND g.kind='PERSONAL' AND g."createdById"=actor
 WHERE p."endedAt" IS NULL ORDER BY p.id FOR UPDATE OF p,v,g LOOP
  IF NOT (info->'vehicles' @> jsonb_build_array(jsonb_build_object('periodId',entry.pid)))
     OR NOT EXISTS(SELECT FROM scc."GarageMembership" m WHERE m."garageId"=entry.gid AND m."userId"=actor
       AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL FOR SHARE)
     OR EXISTS(SELECT FROM scc."VehicleTransfer" t WHERE t."vehicleId"=entry.vid AND t.state='PENDING')
     OR EXISTS(SELECT FROM scc."FleetVehicleUse" f WHERE f."vehicleId"=entry.vid AND f."periodId"=entry.pid
       AND f."revokedAt" IS NULL AND (f."endsAt" IS NULL OR f."endsAt">clock_timestamp()))
  THEN RETURN '{"status":"review_required"}'; END IF;
  cars:=array_append(cars,entry.vid);periods:=array_append(periods,entry.pid);
 END LOOP;
 IF cardinality(cars)<>jsonb_array_length(info->'vehicles') THEN RETURN '{"status":"conflict"}';END IF;
 FOR entry IN SELECT i.id,i.state,i."updatedAt" AS stamp,left(coalesce(nullif(btrim(i."vehicleName"),''),'รายการรถรอยืนยัน'),90) AS label
 FROM scc."ProviderVehicleIntake" i WHERE i."createdById"=actor AND i.state IN ('DRAFT','INVITED')
 ORDER BY i.id LIMIT 1001 FOR UPDATE LOOP
  drafts:=array_append(drafts,entry.id);
  draft_info:=draft_info||jsonb_build_array(to_jsonb(entry));
  labels:=labels||jsonb_build_array(entry.label);
 END LOOP;
 IF cardinality(drafts)>1000 OR cardinality(cars)+cardinality(drafts)=0 THEN RETURN '{"status":"review_required"}'; END IF;
 payload:=jsonb_build_array(info->'vehicles',draft_info,info->'transferred');
 fingerprint:=sha256(convert_to(payload::text,'UTF8'));
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}';END IF;
 IF op='preview' THEN
  INSERT INTO scc.account_stop_confirmation(request_id,actor_id,binding,snapshot,valid_until,vehicle_count,intake_count)
   VALUES(req,actor,session_key,fingerprint,clock_timestamp()+interval '5 minutes',cardinality(cars),cardinality(drafts))
   ON CONFLICT(request_id) DO UPDATE SET challenge=excluded.challenge,binding=excluded.binding,snapshot=excluded.snapshot,
      valid_until=excluded.valid_until,vehicle_count=excluded.vehicle_count,intake_count=excluded.intake_count
   WHERE account_stop_confirmation.actor_id=actor AND account_stop_confirmation.stopped_at IS NULL RETURNING challenge INTO issued;
  IF issued IS NULL THEN RETURN '{"status":"conflict"}'; END IF;
  RETURN jsonb_build_object('status','preview','challenge',issued,'vehicles',
   (SELECT coalesce(jsonb_agg(x->>'label' ORDER BY x->>'periodId'),'[]') FROM jsonb_array_elements(info->'vehicles') x),
   'drafts',labels,'completed',false);
 END IF;
 IF ticket.snapshot IS DISTINCT FROM fingerprint OR ticket.valid_until<=clock_timestamp() THEN RETURN '{"status":"conflict"}'; END IF;
 FOREACH one_id IN ARRAY drafts LOOP
  IF scc.a16_intake(sub,sid,jsonb_build_object('action','cancel','intakeId',one_id))->>'state' IS DISTINCT FROM 'CANCELLED'
  THEN RAISE EXCEPTION 'unable to cancel intake'; END IF;
  UPDATE scc."ProviderOwnerInviteLink" SET "revokedAt"=clock_timestamp()
    WHERE "intakeId"=one_id AND "revokedAt" IS NULL AND "consumedAt" IS NULL;
 END LOOP;
 FOREACH one_id IN ARRAY cars LOOP
  IF scc.personal_garage(sub,sid,'archive',one_id,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'archive failed';END IF;
  IF NOT EXISTS(SELECT FROM scc."Vehicle" WHERE id=one_id AND status='ARCHIVED')
   OR EXISTS(SELECT FROM scc."ProviderVehicleLink" WHERE "vehicleId"=one_id AND status IN ('PENDING','ACTIVE'))
   OR EXISTS(SELECT FROM scc."VehicleMembership" WHERE "vehicleId"=one_id AND status='ACTIVE' AND "sharePeriodId" IS NOT NULL)
  THEN RAISE EXCEPTION 'archive verification failed'; END IF;
  UPDATE scc.b09_personal_drive_invitation SET revoked_at=clock_timestamp()
   WHERE vehicle_id=one_id AND period_id=ANY(periods) AND revoked_at IS NULL;
  UPDATE scc.driver_invitation_link SET closed_at=clock_timestamp()
   WHERE vehicle_id=one_id AND period_id=ANY(periods) AND closed_at IS NULL;
  UPDATE scc."OwnerProviderShareLink" SET "revokedAt"=clock_timestamp()
   WHERE "vehicleId"=one_id AND "periodId"=ANY(periods) AND "revokedAt" IS NULL AND "claimedAt" IS NULL;
  UPDATE scc."PersonalLocationShare" SET "stoppedAt"=clock_timestamp()
    WHERE "vehicleId"=one_id AND "periodId"=ANY(periods) AND "stoppedAt" IS NULL AND "endsAt">clock_timestamp();
 END LOOP;
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RAISE EXCEPTION 'expired';END IF;
 UPDATE scc.account_vehicle_intent SET stopped_at=clock_timestamp()
  WHERE request_id=req AND account_id=actor AND period_id=ANY(periods) AND decision='stop_recording' AND stopped_at IS NULL;
 IF (SELECT count(*) FROM scc.account_vehicle_intent WHERE request_id=req AND account_id=actor AND period_id=ANY(periods) AND stopped_at IS NOT NULL)<>cardinality(cars)
 THEN RAISE EXCEPTION 'receipt mismatch';END IF;
 UPDATE scc.account_stop_confirmation SET stopped_at=clock_timestamp() WHERE request_id=req AND challenge=nonce AND stopped_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'confirmation conflict'; END IF;
 RETURN jsonb_build_object('status','stopped','vehicles',cardinality(cars),'drafts',cardinality(drafts),'completed',false);
END $stop$;
REVOKE ALL ON FUNCTION scc.account_stop_v1(uuid,uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER FUNCTION scc.account_stop_v1(uuid,uuid,uuid,text,uuid) OWNER TO scc_migration_login;
