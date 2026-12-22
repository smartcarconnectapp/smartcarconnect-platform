-- Per-account acknowledgement of existing GPS notices. No location or detection change.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE TABLE scc.location_notice_ack (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 user_id uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE,
 stationary_notice_id uuid REFERENCES scc.stationary_notice(id) ON DELETE CASCADE,
 gap_notice_id uuid REFERENCES scc.location_gap_notice(id) ON DELETE CASCADE,
 acknowledged_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((stationary_notice_id IS NOT NULL) <> (gap_notice_id IS NOT NULL)),
 UNIQUE(user_id,stationary_notice_id), UNIQUE(user_id,gap_notice_id)
);
CREATE INDEX location_notice_ack_stationary_idx ON scc.location_notice_ack(stationary_notice_id) WHERE stationary_notice_id IS NOT NULL;
CREATE INDEX location_notice_ack_gap_idx ON scc.location_notice_ack(gap_notice_id) WHERE gap_notice_id IS NOT NULL;
ALTER TABLE scc.location_notice_ack ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc.location_notice_ack OWNER TO scc_migration_login;
REVOKE ALL ON scc.location_notice_ack FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Reuse the exact existing authenticated owner inbox, including its current
-- ownership, guest audience, revocation, retention and 20-event boundary.
-- Account identity is derived from the verified server session, never the body.
CREATE FUNCTION scc.owner_location_notice_inbox(p_subject uuid,p_session uuid,p_notice uuid,p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $ack$
DECLARE inbox jsonb; u uuid; events jsonb; at_time timestamptz;
BEGIN
 IF (p_notice IS NULL) <> (p_kind IS NULL) OR (p_kind IS NOT NULL AND p_kind NOT IN ('stationary','signal_lost')) THEN
  RETURN '{"status":"invalid"}';
 END IF;
 inbox:=scc.owner_stationary_alerts(p_subject,p_session,NULL,NULL,NULL,NULL,'inbox',NULL,NULL);
 IF inbox->>'status' IS DISTINCT FROM 'ready' THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 IF p_notice IS NOT NULL THEN
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(inbox->'events') e WHERE e->>'id'=p_notice::text AND e->>'kind'=p_kind)
  THEN RETURN '{"status":"denied"}'; END IF;
  IF p_kind='stationary' THEN
   INSERT INTO scc.location_notice_ack(user_id,stationary_notice_id) VALUES(u,p_notice)
    ON CONFLICT(user_id,stationary_notice_id) DO NOTHING;
   SELECT acknowledged_at INTO at_time FROM scc.location_notice_ack WHERE user_id=u AND stationary_notice_id=p_notice;
  ELSE
   INSERT INTO scc.location_notice_ack(user_id,gap_notice_id) VALUES(u,p_notice)
    ON CONFLICT(user_id,gap_notice_id) DO NOTHING;
   SELECT acknowledged_at INTO at_time FROM scc.location_notice_ack WHERE user_id=u AND gap_notice_id=p_notice;
  END IF;
  RETURN jsonb_build_object('status','ready','noticeId',p_notice,'noticeKind',p_kind,
   'acknowledgedAt',to_char(at_time AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 END IF;
 SELECT coalesce(jsonb_agg(q.value||jsonb_build_object('acknowledgedAt',
  to_char(a.acknowledged_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY q.ord),'[]'::jsonb)
 INTO events
 FROM jsonb_array_elements(inbox->'events') WITH ORDINALITY q(value,ord)
 LEFT JOIN scc.location_notice_ack a ON a.user_id=u AND
 ((q.value->>'kind'='stationary' AND a.stationary_notice_id=(q.value->>'id')::uuid)
  OR (q.value->>'kind'='signal_lost' AND a.gap_notice_id=(q.value->>'id')::uuid));
 RETURN jsonb_build_object('status','ready','events',events);
END $ack$;
ALTER FUNCTION scc.owner_location_notice_inbox(uuid,uuid,uuid,text) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.owner_location_notice_inbox(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.owner_location_notice_inbox(uuid,uuid,uuid,text) TO scc_app_login;
COMMIT;
