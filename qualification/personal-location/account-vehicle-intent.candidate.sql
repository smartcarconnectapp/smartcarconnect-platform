-- Isolated candidate, never installed by the application. Store intent only.
CREATE TABLE scc.account_stop_confirmation (
 request_id uuid PRIMARY KEY REFERENCES scc."DeletionRequest"(id),
 actor_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 binding bytea NOT NULL,
 challenge uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 snapshot bytea NOT NULL,
 valid_until timestamptz NOT NULL,
 stopped_at timestamptz,
 vehicle_count integer NOT NULL,
 intake_count integer NOT NULL
);
ALTER TABLE scc.account_stop_confirmation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.account_stop_confirmation FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc.account_stop_confirmation OWNER TO scc_migration_login;

CREATE TABLE scc.account_vehicle_intent (
 request_id uuid NOT NULL REFERENCES scc."DeletionRequest"(id),
 account_id uuid NOT NULL REFERENCES scc."AppUser"(id),
 period_id uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id),
 decision text NOT NULL CHECK(decision IN ('transfer','stop_recording')),
 revision integer NOT NULL CHECK(revision>0),
 stopped_at timestamptz,
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(request_id,account_id,period_id)
);
ALTER TABLE scc.account_vehicle_intent ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc.account_vehicle_intent FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.account_vehicle_intent_v1(sub uuid,sid uuid,req uuid,period uuid,choice text,expected_revision integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $plan$
DECLARE actor uuid; held jsonb; result jsonb; current_revision integer; transferred integer; unresolved integer; review jsonb;
BEGIN
 IF scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}';END IF;
 SELECT a.id INTO actor FROM scc."AppUser" a JOIN scc."DeletionRequest" d ON d."userId"=a.id
 WHERE a."authSubject"=sub AND a.status='ACTIVE' AND d.id=req AND d.scope='ACCOUNT' AND d.state='PENDING'
 FOR UPDATE OF d;
 IF NOT FOUND OR scc_auth_private.is_live_session(sub,sid) IS DISTINCT FROM true THEN RETURN '{"status":"denied"}';END IF;
 IF period IS NOT NULL AND EXISTS(SELECT FROM scc.account_stop_confirmation c WHERE c.request_id=req AND c.stopped_at IS NOT NULL)
 THEN RETURN '{"status":"conflict"}'; END IF;
 IF period IS NULL AND (choice IS NOT NULL OR expected_revision IS NOT NULL) THEN RETURN '{"status":"invalid"}'; END IF;
 IF period IS NOT NULL AND (choice IS NULL OR choice NOT IN ('transfer','stop_recording') OR expected_revision IS NULL OR expected_revision<0) THEN RETURN '{"status":"invalid"}'; END IF;

 -- One active period per vehicle. Neither a provider nor a driver grant confers ownership.
 WITH owned AS MATERIALIZED (
  SELECT p.id AS pid, v.id AS vid, coalesce(nullif(btrim(v.nickname),''),nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),'รถ') AS label,g.kind::text AS kind
  FROM scc."VehicleOwnershipPeriod" p JOIN scc."Vehicle" v ON v.id=p."vehicleId" AND v."garageId"=p."garageId"
  JOIN scc."Garage" g ON g.id=p."garageId"
  WHERE p."endedAt" IS NULL AND p."startedAt"<=statement_timestamp() AND v.status='ACTIVE' AND
  ((g.kind='PERSONAL' AND g."createdById"=actor AND EXISTS(SELECT FROM scc."GarageMembership" m
    WHERE m."garageId"=g.id AND m."userId"=actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL))
   OR (g.kind='ORGANIZATION' AND EXISTS(SELECT FROM scc."FleetMembership" m JOIN scc."FleetOrganization" o ON o."garageId"=m."garageId"
    WHERE m."garageId"=g.id AND m."userId"=actor AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND o.status='ACTIVE')))
  ORDER BY p.id LIMIT 1001 FOR SHARE OF p,v
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('periodId',pid,'label',left(label,90),'kind',kind) ORDER BY pid),'[]'::jsonb) INTO held FROM owned;
 IF jsonb_array_length(held)>1000 THEN RETURN '{"status":"review_required"}';END IF;
 IF period IS NOT NULL THEN
  IF NOT (held @> jsonb_build_array(jsonb_build_object('periodId',period))) THEN RETURN '{"status":"conflict"}'; END IF;
  SELECT revision INTO current_revision FROM scc.account_vehicle_intent WHERE request_id=req AND account_id=actor AND period_id=period;
  IF coalesce(current_revision,0)<>expected_revision THEN RETURN '{"status":"conflict"}';END IF;
  INSERT INTO scc.account_vehicle_intent(request_id,account_id,period_id,decision,revision)
   VALUES(req,actor,period,choice,1) ON CONFLICT(request_id,account_id,period_id) DO UPDATE
   SET decision=excluded.decision,revision=scc.account_vehicle_intent.revision+1,changed_at=clock_timestamp();
 END IF;
 SELECT coalesce(jsonb_agg(h.row||jsonb_build_object('choice',i.decision,'revision',coalesce(i.revision,0),'awaitingAcceptance',EXISTS(SELECT FROM scc."VehicleTransfer" t WHERE t."periodId"=i.period_id AND i.decision='transfer' AND t."fromOwnerId"=actor AND t.state='PENDING' AND t."expiresAt">clock_timestamp())) ORDER BY h.row->>'periodId'),'[]'::jsonb) INTO result
 FROM jsonb_array_elements(held) h(row) LEFT JOIN scc.account_vehicle_intent i
 ON i.request_id=req AND i.account_id=actor AND i.period_id=(h.row->>'periodId')::uuid;
 -- Summarize past choices without revealing the new holder or their activity.
 WITH past AS (
   SELECT i.decision,i.changed_at,p.id,p."vehicleId",p."endedAt"
   FROM scc.account_vehicle_intent i JOIN scc."VehicleOwnershipPeriod" p ON p.id=i.period_id
   WHERE i.request_id=req AND i.account_id=actor AND i.stopped_at IS NULL AND NOT (held @> jsonb_build_array(jsonb_build_object('periodId',p.id)))
 ), proof AS (
  SELECT p.id, (p.decision='transfer' AND p."endedAt" IS NOT NULL AND EXISTS(
    SELECT FROM scc."VehicleTransfer" t
    JOIN scc."AuditEvent" ev ON ev.action='A15_TRANSFER_COMPLETED' AND ev."entityType"='VehicleTransfer'
      AND ev."entityRef"=t.id::text AND ev."actorId"=t."targetAccountId"
      AND ev."safeMetadata"->>'vehicleId'=p."vehicleId"::text AND ev."safeMetadata"->>'oldPeriodId'=p.id::text
    JOIN scc."VehicleOwnershipPeriod" np ON np.id::text=ev."safeMetadata"->>'newPeriodId'
      AND np."vehicleId"=p."vehicleId" AND np.id<>p.id AND np."startedAt"=p."endedAt"
    JOIN scc."Garage" ng ON ng.id=np."garageId" AND ng."createdById"=t."targetAccountId"
    WHERE t."vehicleId"=p."vehicleId" AND t."periodId"=p.id AND t."fromOwnerId"=actor
     AND t."targetAccountId"<>actor AND t.state='COMPLETED' AND t."approvedAt"=p."endedAt"
     AND t."approvedAt">=p.changed_at::timestamptz(3) AND t."approvedAt"<=clock_timestamp()
     AND t."disclosureSnapshot" IS NOT NULL
  )) AS verified FROM past p
 )
 SELECT count(*) FILTER(WHERE verified),count(*) FILTER(WHERE NOT verified) INTO transferred,unresolved FROM proof;
 review:=scc.a19_account_rights_prepare_review_v1(sub,sid,'delete',req);
 IF review->>'status' IS DISTINCT FROM 'prepared' OR review->>'executionAllowed' IS DISTINCT FROM 'false'
    OR review->>'completed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'removal review unavailable';END IF;
 RETURN jsonb_build_object('status','review','vehicles',result,'executionAllowed',false,'completed',false,
  'receipt',(SELECT jsonb_build_object('vehicles',c.vehicle_count,'drafts',c.intake_count)
   FROM scc.account_stop_confirmation c WHERE c.request_id=req AND c.actor_id=actor AND c.stopped_at IS NOT NULL),
  'transferred',transferred,'unresolved',unresolved,'retentionReviewRequired',true,
  'historyReview',coalesce((review#>>'{dependencies,canonicalHistory}')::boolean,true)
    OR coalesce((review#>>'{dependencies,evidence}')::boolean,true)
    OR coalesce((review#>>'{dependencies,transfer}')::boolean,true)
    OR coalesce((review#>>'{dependencies,serviceRelationships}')::boolean,true)
    OR coalesce((review#>>'{reviewScope,vehicleGps}')::boolean,true)
    OR coalesce((review#>>'{reviewScope,retainedEndpoint}')::boolean,true));
END $plan$;
REVOKE ALL ON FUNCTION scc.account_vehicle_intent_v1(uuid,uuid,uuid,uuid,text,integer) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc.account_vehicle_intent OWNER TO scc_migration_login;
ALTER FUNCTION scc.account_vehicle_intent_v1(uuid,uuid,uuid,uuid,text,integer) OWNER TO scc_migration_login;
