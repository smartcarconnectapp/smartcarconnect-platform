-- B09 owner-attended qualification transport; not a shared migration.
-- No pilot row is seeded. Existing fleet GPS writer and M42/M43 are unchanged.
BEGIN;
CREATE TABLE scc.b09_owner_trial (
 id uuid PRIMARY KEY,
 user_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 vehicle_id uuid NOT NULL,
 period_id uuid NOT NULL,
 ownership_id uuid NOT NULL,
 scope_id uuid NOT NULL REFERENCES scc."Garage"(id),
 opens_at timestamptz NOT NULL,
 closes_at timestamptz NOT NULL,
 cancelled_at timestamptz,
 FOREIGN KEY(period_id,vehicle_id,ownership_id)
  REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId"),
 CHECK(isfinite(opens_at) AND isfinite(closes_at) AND closes_at>opens_at AND closes_at<=opens_at+interval '45 minutes')
);
CREATE TABLE scc.b09_owner_phone (
 id uuid PRIMARY KEY,
 trial_id uuid NOT NULL REFERENCES scc.b09_owner_trial(id),
 subject_id uuid NOT NULL,
 browser_session uuid NOT NULL,
 grant_hash text NOT NULL,
 one_tap boolean NOT NULL DEFAULT false,
 verifier_hash text NOT NULL,
 grant_end timestamptz NOT NULL,
 device_hash text,
 work_id uuid,
 started_at timestamptz,
 stopped_at timestamptz,
 withdrawn_at timestamptz,
 control_rev bigint NOT NULL DEFAULT 0,
 CHECK(grant_hash ~ '^[a-f0-9]{64}$' AND verifier_hash ~ '^[a-f0-9]{64}$'),
 CHECK(device_hash IS NULL OR device_hash ~ '^[a-f0-9]{64}$')
);
CREATE UNIQUE INDEX b09_owner_one_enrolled ON scc.b09_owner_phone(trial_id) WHERE device_hash IS NOT NULL AND withdrawn_at IS NULL;
CREATE TABLE scc.b09_owner_sample (
 phone_id uuid NOT NULL REFERENCES scc.b09_owner_phone(id),
 work_id uuid NOT NULL,
 event_id uuid NOT NULL,
 occurred_at timestamptz NOT NULL,
 received_at timestamptz NOT NULL,
 latitude numeric NOT NULL CHECK(latitude BETWEEN -90 AND 90),
 longitude numeric NOT NULL CHECK(longitude BETWEEN -180 AND 180),
 accuracy numeric NOT NULL CHECK(accuracy BETWEEN 0 AND 10000),
 PRIMARY KEY(phone_id,event_id)
);
-- Short-lived commands are private, exact-device-bound and cascade with the existing pilot purge.
CREATE TABLE scc.b09_owner_switch_command(
 request_id uuid PRIMARY KEY,
 phone_id uuid NOT NULL REFERENCES scc.b09_owner_phone(id) ON DELETE CASCADE,
 browser_session uuid NOT NULL,
 desired_on boolean NOT NULL,
 base_revision bigint NOT NULL,
 created_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL,
 applied_work_id uuid,
 CHECK(expires_at>created_at AND expires_at<=created_at+interval '20 seconds')
);
CREATE INDEX b09_owner_switch_latest ON scc.b09_owner_switch_command(phone_id,created_at DESC,request_id DESC);

DO $acl$
DECLARE n text;
BEGIN
 FOREACH n IN ARRAY ARRAY['b09_owner_trial','b09_owner_phone','b09_owner_sample','b09_owner_switch_command'] LOOP
  EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',n);
  EXECUTE format('ALTER TABLE scc.%I ENABLE ROW LEVEL SECURITY',n);
  EXECUTE format('REVOKE ALL ON scc.%I FROM PUBLIC,anon,authenticated,service_role,scc_app_login',n);
 END LOOP;
END $acl$;

CREATE FUNCTION scc.b09_trial_account(a text, sub uuid,sid uuid,trial uuid,phone uuid,grant_digest text,proof text,dev text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE tr scc.b09_owner_trial%ROWTYPE; h scc.b09_owner_phone%ROWTYPE; u uuid; t timestamptz; fresh_capture_at timestamptz; viewer_basis text; location_restricted boolean; cmd scc.b09_owner_switch_command%ROWTYPE;
BEGIN
 IF a IS NULL OR a NOT IN ('vehicles','issue','issue_one_tap','redeem','claim','status','latest','switch_on','switch_off') THEN RETURN '{"status":"invalid"}'; END IF;
 IF a IN ('redeem','claim') THEN
  SELECT * INTO h FROM scc.b09_owner_phone q WHERE q.id=phone AND q.trial_id=trial;
  IF NOT FOUND OR proof IS NULL OR h.verifier_hash<>proof
   OR (a='redeem' AND (grant_digest IS NULL OR h.grant_hash<>grant_digest OR h.one_tap))
   OR (a='claim' AND NOT h.one_tap)
   OR dev IS NULL OR dev !~ '^[a-f0-9]{64}$' THEN RETURN '{"status":"denied"}'; END IF;
  sub:=h.subject_id; sid:=h.browser_session;
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(sub,sid),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=sub AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF a='vehicles' THEN
  t:=clock_timestamp();
  RETURN jsonb_build_object('status','ready','vehicles',coalesce((
   SELECT jsonb_agg(jsonb_build_object('trialId',j.id,'vehicleId',v.id,
      'vehicle',coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถ'),
      'scope',g.name,'scopeKind',d.scope_kind,'scopeId',j.scope_id,'periodId',j.period_id,
      'viewerRole',CASE WHEN d.access_basis='ASSIGNED_DRIVER' THEN 'DRIVER' ELSE 'OWNER' END,
      'canControl',j.user_id=u,'organizationId',CASE WHEN d.scope_kind='COMPANY' THEN (
       SELECT f.id FROM scc."FleetOrganization" f WHERE f."garageId"=j.scope_id AND f.status='ACTIVE'
      ) ELSE NULL END,'fleetUseId',d.fleet_use_id,'endsAt',j.closes_at) ORDER BY g.name,v.id,j.id)
   FROM scc.b09_owner_trial j JOIN scc."Vehicle" v ON v.id=j.vehicle_id JOIN scc."Garage" g ON g.id=j.scope_id
   CROSS JOIN LATERAL scc.b09_vehicle_drive_admission(u,j.vehicle_id,j.scope_id) d
   WHERE j.closes_at>t AND j.opens_at<=t AND j.cancelled_at IS NULL AND d.period_id=j.period_id
    AND ((j.user_id=u AND d.access_basis IN ('VEHICLE_OWNER','COMPANY_OWNER','ASSIGNED_DRIVER')) OR
      (d.access_basis IN ('VEHICLE_OWNER','COMPANY_OWNER') AND EXISTS(
       SELECT FROM scc.b09_vehicle_drive_admission(j.user_id,j.vehicle_id,j.scope_id) reporter
       WHERE reporter.period_id=j.period_id AND reporter.access_basis='ASSIGNED_DRIVER')))), '[]'::jsonb));
 END IF;
 SELECT * INTO tr FROM scc.b09_owner_trial j WHERE j.id=trial FOR UPDATE;
 t:=clock_timestamp();
 IF NOT FOUND OR tr.cancelled_at IS NOT NULL OR t>=tr.closes_at OR t<tr.opens_at THEN RETURN '{"status":"denied"}'; END IF;
 SELECT d.access_basis INTO viewer_basis FROM scc.b09_vehicle_drive_admission(u,tr.vehicle_id,tr.scope_id) d
  WHERE d.period_id=tr.period_id AND d.access_basis IN ('VEHICLE_OWNER','COMPANY_OWNER','ASSIGNED_DRIVER');
 IF viewer_basis IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 -- Read-only owner view: a vehicle owner in the same current scope can see the reporting
 -- driver's location; that owner cannot enroll, start, or stop the driver's phone.
 IF u IS DISTINCT FROM tr.user_id AND (a NOT IN ('status','latest') OR viewer_basis='ASSIGNED_DRIVER' OR NOT EXISTS(
  SELECT FROM scc.b09_vehicle_drive_admission(tr.user_id,tr.vehicle_id,tr.scope_id) reporter
  WHERE reporter.period_id=tr.period_id AND reporter.access_basis='ASSIGNED_DRIVER')) THEN RETURN '{"status":"denied"}'; END IF;
 IF a='latest' AND viewer_basis='ASSIGNED_DRIVER' THEN RETURN '{"status":"denied"}'; END IF;
 -- Sharing a private car with a company is not a grant to read precise GPS.
 -- Allow the actual personal owner only, without admitting new cross-scope viewers.
 location_restricted:=a='latest' AND tr.scope_id IS DISTINCT FROM tr.ownership_id AND NOT EXISTS (
  SELECT FROM scc.b09_vehicle_drive_admission(u,tr.vehicle_id,tr.ownership_id) vehicle_owner
  WHERE vehicle_owner.period_id=tr.period_id AND vehicle_owner.scope_kind='PERSONAL'
    AND vehicle_owner.access_basis='VEHICLE_OWNER');
 IF a IN ('switch_on','switch_off') THEN
  -- phone is the web-generated correlation UUID only for these two actions.
  IF phone IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT * INTO h FROM scc.b09_owner_phone q WHERE q.trial_id=tr.id AND q.subject_id=sub
     AND q.browser_session=sid AND q.device_hash IS NOT NULL AND q.withdrawn_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  SELECT * INTO cmd FROM scc.b09_owner_switch_command q WHERE q.request_id=phone;
  IF FOUND THEN
   IF cmd.phone_id=h.id AND cmd.browser_session=sid AND cmd.desired_on=(a='switch_on') AND cmd.expires_at>t
    THEN RETURN '{"status":"ready"}'; ELSE RETURN '{"status":"conflict"}'; END IF;
  END IF;
  IF a='switch_on' AND h.started_at IS NOT NULL AND h.stopped_at IS NULL
   THEN RETURN '{"status":"conflict"}'; END IF;
  -- Limit writes in one testing window. Never replace a newer user command on HTTP replay.
  IF (SELECT count(*) FROM scc.b09_owner_switch_command q WHERE q.phone_id=h.id)>=60
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_owner_switch_command(request_id,phone_id,browser_session,desired_on,base_revision,created_at,expires_at)
  VALUES(phone,h.id,sid,a='switch_on',h.control_rev,t,least(t+interval '20 seconds',tr.closes_at));
  RETURN '{"status":"ready"}';
 END IF;
 IF a IN ('status','latest') THEN
  -- This is the last server-confirmed state of the approved handset, not proof
  -- that future points will arrive. A withdrawn handset is not exposed.
  SELECT * INTO h FROM scc.b09_owner_phone p
   WHERE p.trial_id=tr.id AND p.device_hash IS NOT NULL AND p.withdrawn_at IS NULL;
  -- Refresh health using the latest live capture, never when replay was accepted
  -- or an old queued sample was uploaded. Historical samples remain viewable.
  IF h.started_at IS NOT NULL AND h.stopped_at IS NULL THEN
   SELECT max(s.occurred_at) INTO fresh_capture_at FROM scc.b09_owner_sample s
    WHERE s.phone_id=h.id AND s.work_id=h.work_id AND s.occurred_at>=h.started_at
      AND s.occurred_at<=s.received_at AND s.received_at<=t
      AND s.received_at-s.occurred_at<=interval '30 seconds';
  END IF;
  RETURN jsonb_build_object('status','ready','phoneLinked',h.id IS NOT NULL,
   'viewerRole',CASE WHEN viewer_basis='ASSIGNED_DRIVER' THEN 'DRIVER' ELSE 'OWNER' END,'canControl',u=tr.user_id,
   'deliveryHealth',jsonb_build_object('state',CASE
     WHEN h.started_at IS NULL OR h.stopped_at IS NOT NULL THEN 'off'
     WHEN t>=coalesce(fresh_capture_at,h.started_at)+interval '5 minutes' THEN 'stale'
     WHEN fresh_capture_at IS NULL THEN 'waiting'
     ELSE 'receiving' END,'lastFreshAt',fresh_capture_at),
   'switchOffPending',h.started_at IS NOT NULL AND h.stopped_at IS NULL AND coalesce((
     SELECT NOT q.desired_on FROM scc.b09_owner_switch_command q WHERE q.phone_id=h.id
     ORDER BY q.created_at DESC,q.request_id DESC LIMIT 1),false),
   'sharingState',CASE
   WHEN h.started_at IS NULL THEN 'not_started'
   WHEN h.stopped_at IS NOT NULL THEN 'stopped'
   ELSE 'sharing' END,'latest',CASE WHEN a='latest' AND NOT location_restricted THEN (
   SELECT jsonb_build_object('occurredAt',s.occurred_at,'latitude',s.latitude,'longitude',s.longitude,'accuracyMeters',s.accuracy)
   FROM scc.b09_owner_sample s JOIN scc.b09_owner_phone p ON p.id=s.phone_id
   WHERE p.trial_id=tr.id AND p.withdrawn_at IS NULL AND s.work_id=p.work_id ORDER BY s.occurred_at DESC LIMIT 1) ELSE NULL END)
   ||CASE WHEN location_restricted THEN '{"locationRestricted":true}'::jsonb ELSE '{}'::jsonb END;
 END IF;
 IF a IN ('issue','issue_one_tap') THEN
  IF phone IS NULL OR grant_digest IS NULL OR grant_digest !~ '^[a-f0-9]{64}$' OR proof IS NULL OR proof !~ '^[a-f0-9]{64}$'
   THEN RETURN '{"status":"invalid"}'; END IF;
  IF a='issue_one_tap' THEN
   SELECT * INTO h FROM scc.b09_owner_phone WHERE id=phone AND trial_id=tr.id FOR UPDATE;
   IF FOUND THEN
    IF h.one_tap AND h.subject_id=sub AND h.browser_session=sid AND h.verifier_hash=proof
     AND h.withdrawn_at IS NULL AND h.grant_end>t THEN
     RETURN jsonb_build_object('status','ready','validUntil',h.grant_end);
    END IF;
    RETURN '{"status":"conflict"}';
   END IF;
   -- A retry can only invalidate this exact authenticated session's unclaimed requests.
   -- Never rotate an already linked phone or a different session's pending request.
   IF EXISTS(SELECT 1 FROM scc.b09_owner_phone WHERE trial_id=tr.id AND withdrawn_at IS NULL
      AND (device_hash IS NOT NULL OR (grant_end>t AND (subject_id<>sub OR browser_session<>sid))))
    THEN RETURN '{"status":"conflict"}'; END IF;
   UPDATE scc.b09_owner_phone SET withdrawn_at=t WHERE trial_id=tr.id AND subject_id=sub AND browser_session=sid
     AND device_hash IS NULL AND withdrawn_at IS NULL AND grant_end>t;
  ELSIF EXISTS(SELECT 1 FROM scc.b09_owner_phone WHERE trial_id=tr.id AND withdrawn_at IS NULL AND (device_hash IS NOT NULL OR grant_end>t))
   THEN RETURN '{"status":"conflict"}'; END IF;
  INSERT INTO scc.b09_owner_phone(id,trial_id,subject_id,browser_session,grant_hash,one_tap,verifier_hash,grant_end)
   VALUES(phone,tr.id,sub,sid,grant_digest,a='issue_one_tap',proof,least(t+interval '2 minutes',tr.closes_at));
  RETURN jsonb_build_object('status','ready','validUntil',least(t+interval '2 minutes',tr.closes_at));
 END IF;
 SELECT * INTO h FROM scc.b09_owner_phone WHERE id=phone AND trial_id=tr.id FOR UPDATE;
 IF NOT FOUND OR h.grant_end<=t OR h.withdrawn_at IS NOT NULL OR (h.device_hash IS NOT NULL AND h.device_hash<>dev)
  THEN RETURN '{"status":"denied"}'; END IF;
 UPDATE scc.b09_owner_phone SET device_hash=dev WHERE id=phone AND device_hash IS NULL;
 RETURN jsonb_build_object('status','ready','validUntil',tr.closes_at);
EXCEPTION WHEN unique_violation THEN RETURN '{"status":"conflict"}';
END $fn$;

CREATE FUNCTION scc.b09_trial_work(phone uuid,trial uuid,digest text,a text,body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE tr scc.b09_owner_trial%ROWTYPE; h scc.b09_owner_phone%ROWTYPE; s scc.b09_owner_sample%ROWTYPE;
 t timestamptz; tm timestamptz; wid uuid; eid uuid; rev bigint; la numeric; lo numeric; ac numeric; replay boolean:=false; cmd scc.b09_owner_switch_command%ROWTYPE; request_id uuid;
BEGIN
 IF digest IS NULL OR digest !~ '^[a-f0-9]{64}$' OR a IS NULL OR a NOT IN ('verify','start','stop','permit','ingest','withdraw','rotate','switch_check')
  THEN RETURN '{"status":"invalid"}'; END IF;
 SELECT * INTO tr FROM scc.b09_owner_trial WHERE id=trial FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 SELECT * INTO h FROM scc.b09_owner_phone WHERE id=phone AND trial_id=trial AND device_hash=digest FOR UPDATE;
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 IF a IN ('stop','withdraw') THEN
  rev:=(body->>'controlRevision')::bigint;
  wid:=(body->>'sessionId')::uuid;
  IF rev IS NULL OR rev<=0 OR rev>=1000000000000000 OR wid IS NULL OR rev<h.control_rev OR
   (a='stop' AND ((h.started_at IS NOT NULL AND h.stopped_at IS NULL AND wid IS DISTINCT FROM h.work_id)
    OR (rev=h.control_rev AND (h.stopped_at IS NULL OR wid IS DISTINCT FROM h.work_id))))
   OR (a='withdraw' AND rev=h.control_rev AND h.withdrawn_at IS NULL)
   THEN RETURN '{"status":"denied"}'; END IF;
  UPDATE scc.b09_owner_phone SET work_id=CASE WHEN a='stop' THEN wid ELSE work_id END,
   stopped_at=coalesce(stopped_at,t),control_rev=rev,
   withdrawn_at=CASE WHEN a='withdraw' THEN coalesce(withdrawn_at,t) ELSE withdrawn_at END WHERE id=h.id;
  IF a='withdraw' THEN DELETE FROM scc.b09_owner_sample WHERE phone_id=h.id; END IF;
  RETURN jsonb_build_object('status','ready','controlRevision',rev);
 END IF;
 IF h.withdrawn_at IS NOT NULL OR tr.cancelled_at IS NOT NULL THEN RETURN '{"status":"revoked"}'; END IF;
 IF t>=tr.closes_at OR t<tr.opens_at THEN RETURN '{"status":"expired"}'; END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(h.subject_id,h.browser_session),false)
  OR NOT EXISTS (SELECT 1 FROM scc.b09_vehicle_drive_admission(tr.user_id,tr.vehicle_id,tr.scope_id) d
    JOIN scc."AppUser" u ON u.id=tr.user_id AND u."authSubject"=h.subject_id
    WHERE d.period_id=tr.period_id AND d.access_basis IN ('VEHICLE_OWNER','COMPANY_OWNER','ASSIGNED_DRIVER'))
  THEN RETURN '{"status":"denied"}'; END IF;
 IF a='verify' THEN
  RETURN jsonb_build_object('status','ready','controlRevision',h.control_rev,'serverNow',t,'validUntil',tr.closes_at,
   'vehicleLabel',(SELECT nullif(left(regexp_replace(coalesce(nullif(btrim(v.nickname),''),
    nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),''),'[[:cntrl:]]','','g'),120),'')
    FROM scc."Vehicle" v WHERE v.id=tr.vehicle_id));
 END IF;
 IF a='rotate' THEN RETURN '{"status":"denied"}'; END IF;
 SELECT q.* INTO cmd FROM scc.b09_owner_switch_command q WHERE q.phone_id=h.id
  ORDER BY q.created_at DESC,q.request_id DESC LIMIT 1;
 IF a='switch_check' THEN
  request_id:=(body->>'requestId')::uuid;
  IF cmd.request_id IS NULL OR request_id IS DISTINCT FROM cmd.request_id
     OR cmd.browser_session IS DISTINCT FROM h.browser_session OR cmd.expires_at<=t
     OR cmd.applied_work_id IS NOT NULL OR cmd.base_revision<>h.control_rev THEN RETURN '{"status":"denied"}'; END IF;
  IF body->'enabled' IS DISTINCT FROM to_jsonb(cmd.desired_on) THEN RETURN '{"status":"denied"}'; END IF;
  RETURN '{"status":"ready"}';
 END IF;
 -- No new point can be stored after the server accepted OFF, even if the
 -- phone was offline or couldn't open the app. Native Stop still reconciles.
 IF a IN ('permit','ingest') AND cmd.desired_on IS FALSE THEN RETURN '{"status":"denied"}'; END IF;
 wid:=(body->>'sessionId')::uuid;
 IF wid IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
 IF a='start' THEN
  request_id:=(body->>'requestId')::uuid;
  IF request_id IS NULL OR request_id IS DISTINCT FROM cmd.request_id OR cmd.desired_on IS DISTINCT FROM true
    OR cmd.browser_session IS DISTINCT FROM h.browser_session
    OR (cmd.applied_work_id IS NULL AND (cmd.expires_at<=t OR cmd.base_revision<>h.control_rev))
    OR (cmd.applied_work_id IS NOT NULL AND cmd.applied_work_id IS DISTINCT FROM wid)
    THEN RETURN '{"status":"denied"}'; END IF;
  rev:=(body->>'controlRevision')::bigint;
  IF body->'permission' IS DISTINCT FROM 'true'::jsonb OR body->'consent' IS DISTINCT FROM 'true'::jsonb
   THEN RETURN '{"status":"consent_required"}'; END IF;
  IF rev IS NULL OR rev<=0 OR rev>=1000000000000000 OR rev<h.control_rev
    OR (rev=h.control_rev AND (wid IS DISTINCT FROM h.work_id OR h.stopped_at IS NOT NULL))
   THEN RETURN '{"status":"denied"}'; END IF;
  IF rev>h.control_rev THEN
   IF (h.started_at IS NOT NULL AND h.stopped_at IS NULL) OR wid IS NOT DISTINCT FROM h.work_id
     THEN RETURN '{"status":"conflict"}'; END IF;
   IF cmd.applied_work_id IS NOT NULL THEN RETURN '{"status":"denied"}'; END IF;
   UPDATE scc.b09_owner_switch_command SET applied_work_id=wid WHERE b09_owner_switch_command.request_id=cmd.request_id;
   UPDATE scc.b09_owner_phone SET work_id=wid,started_at=t,stopped_at=NULL,control_rev=rev WHERE id=h.id RETURNING * INTO h;
  END IF;
 ELSIF h.work_id IS DISTINCT FROM wid OR h.started_at IS NULL OR h.stopped_at IS NOT NULL
  THEN RETURN '{"status":"denied"}';
 END IF;
 IF a IN ('start','permit') THEN
  RETURN jsonb_build_object('status','ready','sessionId',wid,'controlRevision',h.control_rev,'serverNow',t,
   'startsAt',h.started_at,'validUntil',tr.closes_at,'intervalSeconds',300,'maxDelaySeconds',90);
 END IF;
 IF a='ingest' THEN
  eid:=(body->>'eventId')::uuid; tm:=(body->>'occurredAt')::timestamptz;
  IF jsonb_typeof(body->'latitude') IS DISTINCT FROM 'number' OR jsonb_typeof(body->'longitude') IS DISTINCT FROM 'number'
   OR jsonb_typeof(body->'accuracyMeters') IS DISTINCT FROM 'number' THEN RETURN '{"status":"invalid"}'; END IF;
  la:=(body->>'latitude')::numeric; lo:=(body->>'longitude')::numeric; ac:=(body->>'accuracyMeters')::numeric;
  IF eid IS NULL OR tm IS NULL OR NOT isfinite(tm) OR tm<h.started_at OR tm>t OR tm<t-interval '90 seconds'
     OR la NOT BETWEEN -90 AND 90 OR lo NOT BETWEEN -180 AND 180 OR ac NOT BETWEEN 0 AND 10000
   THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT * INTO s FROM scc.b09_owner_sample WHERE phone_id=phone AND event_id=eid;
  IF FOUND THEN
   IF (s.work_id,s.occurred_at,s.latitude,s.longitude,s.accuracy) IS DISTINCT FROM (wid,tm,la,lo,ac)
    THEN RETURN '{"status":"conflict"}'; END IF;
   replay:=true;
  ELSE
   IF EXISTS(SELECT 1 FROM scc.b09_owner_sample WHERE phone_id=phone AND abs(extract(epoch FROM occurred_at-tm))<270)
    THEN RETURN '{"status":"denied"}'; END IF;
   INSERT INTO scc.b09_owner_sample VALUES(phone,wid,eid,tm,t,la,lo,ac) RETURNING * INTO s;
  END IF;
  RETURN jsonb_build_object('status','ready','eventId',eid,'receivedAt',s.received_at,'replayed',replay);
 END IF;
 RETURN '{"status":"invalid"}';
EXCEPTION WHEN data_exception THEN RETURN '{"status":"invalid"}';
END $fn$;


-- Invoke from a trusted operator with the API gates closed; no runtime credentials can purge.
CREATE FUNCTION scc.b09_trial_purge(p_trial uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $purge$
BEGIN
 UPDATE scc.b09_owner_trial SET cancelled_at=coalesce(cancelled_at,clock_timestamp()) WHERE id=p_trial;
 DELETE FROM scc.b09_owner_sample WHERE phone_id IN (SELECT id FROM scc.b09_owner_phone WHERE trial_id=p_trial);
 DELETE FROM scc.b09_owner_phone WHERE trial_id=p_trial;
 DELETE FROM scc.b09_owner_trial WHERE id=p_trial;
END $purge$;
ALTER FUNCTION scc.b09_trial_purge(uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_trial_purge(uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER FUNCTION scc.b09_trial_account(text,uuid,uuid,uuid,uuid,text,text,text) OWNER TO scc_migration_login;
ALTER FUNCTION scc.b09_trial_work(uuid,uuid,text,text,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_trial_account(text,uuid,uuid,uuid,uuid,text,text,text),scc.b09_trial_work(uuid,uuid,text,text,jsonb)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.b09_trial_account(text,uuid,uuid,uuid,uuid,text,text,text),scc.b09_trial_work(uuid,uuid,text,text,jsonb)
 TO scc_app_login;
COMMIT;
