\set ON_ERROR_STOP on
\ir driver-invitation-links.test.sql
-- The fixture above verifies compatibility before M50. Match the existing production constraint.
ALTER TABLE scc.b09_personal_drive_invitation ADD CONSTRAINT b09_personal_drive_invitation_check1
 CHECK(isfinite(issued_at) AND isfinite(starts_at) AND isfinite(ends_at) AND starts_at>=issued_at
 AND ends_at>starts_at AND ends_at<=issued_at+interval '30 days');
\ir ../../prisma/migrations/20261220_m50_driver_invitation_no_expiry/migration.sql
SET ROLE scc_app_login;
SELECT (scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'create',md5('personal')::uuid,md5('p-personal')::uuid,NULL,NULL,NULL,true)->>'token') AS tok \gset
SELECT scc.driver_invitation_link_action(md5('staff')::uuid,md5('live')::uuid,'request',NULL,NULL,:'tok'::uuid,NULL,NULL,true) AS requested \gset
SELECT (:'requested'::jsonb->'days'='null'::jsonb AND :'requested'::jsonb->>'state'='pending') AS ok \gset
\if :ok
\else
  \quit 1
\endif
DO $$ BEGIN
 IF jsonb_array_length(scc.android_download_invited_vehicles(md5('staff')::uuid,md5('live')::uuid))<>0 THEN
  RAISE EXCEPTION 'Unapproved request opened download';
 END IF;
END $$;
SELECT (scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'list',md5('personal')::uuid,md5('p-personal')::uuid,NULL,NULL,NULL,true)#>>'{requests,0,requestId}') AS req \gset
SELECT (scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'approve',md5('personal')::uuid,md5('p-personal')::uuid,NULL,:'req'::uuid,NULL,true)->>'status') AS approved \gset
SELECT scc.driver_invitation_link_action(md5('staff')::uuid,md5('live')::uuid,'preview',NULL,NULL,:'tok'::uuid,NULL,NULL,true) AS grant_response \gset
SELECT (:'approved'='ready' AND :'grant_response'::jsonb->'endsAt'='null'::jsonb AND :'grant_response'::jsonb->>'state'='approved'
 AND jsonb_array_length(scc.android_download_invited_vehicles(md5('staff')::uuid,md5('live')::uuid))=1) AS ok \gset
\if :ok
\else
  \quit 1
\endif
RESET ROLE;
-- Simulate a grant older than any finite-term choice without altering the system clock.
UPDATE scc.b09_personal_drive_invitation SET issued_at=now()-interval '45 days',starts_at=now()-interval '45 days',accepted_at=now()-interval '45 days' WHERE no_expiry;
DO $$DECLARE i scc.b09_personal_drive_invitation%ROWTYPE; BEGIN
 SELECT * INTO STRICT i FROM scc.b09_personal_drive_invitation WHERE no_expiry AND revoked_at IS NULL;
 IF i.ends_at<>'infinity'::timestamptz OR scc.b09_lock_active_personal_invitation(i.id,i.invitee_id,i.vehicle_id,i.garage_id,i.period_id) IS NOT NULL THEN
  RAISE EXCEPTION 'Standing driving right is missing or incorrectly enables GPS';
 END IF;
 IF (SELECT count(*) FROM scc.b09_personal_drive_invitation WHERE NOT no_expiry AND isfinite(ends_at))<>4 THEN
  RAISE EXCEPTION 'Existing fixed-term grants changed';
 END IF;
END$$;
SET ROLE scc_app_login;
DO $$BEGIN
 IF jsonb_array_length(scc.android_download_invited_vehicles(md5('staff')::uuid,md5('live')::uuid))<>1 THEN
  RAISE EXCEPTION 'Standing authorization expired after 30 days';
 END IF;
END$$;
SELECT scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'revoke',md5('personal')::uuid,md5('p-personal')::uuid,NULL,:'req'::uuid,NULL,true);
DO $$BEGIN
 IF jsonb_array_length(scc.android_download_invited_vehicles(md5('staff')::uuid,md5('live')::uuid))<>0 THEN
  RAISE EXCEPTION 'Revoked standing authorization remained active';
 END IF;
END$$;
SELECT (scc.driver_invitation_link_action(md5('owner')::uuid,md5('live')::uuid,'create',md5('personal')::uuid,md5('p-personal')::uuid,NULL,NULL,NULL,true)->>'token') AS expired_tok \gset
RESET ROLE;
UPDATE scc.driver_invitation_link SET created_at=now()-interval '48 hours',expires_at=now()-interval '24 hours'
 WHERE token_hash=sha256(convert_to(:'expired_tok','UTF8'));
SET ROLE scc_app_login;
SELECT (scc.driver_invitation_link_action(md5('staff')::uuid,md5('live')::uuid,'request',NULL,NULL,:'expired_tok'::uuid,NULL,NULL,true)->>'status'='denied') AS ok \gset
\if :ok
\else
  \quit 1
\endif
RESET ROLE;
SELECT 'M50_DRIVER_INVITATION_NO_EXPIRY_PASS';
