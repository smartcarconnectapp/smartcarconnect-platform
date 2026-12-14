-- A19 private DEV: own request status, pending cancellation and partial preflight only.
-- No export delivery, erasure, table change or internal vehicle history activation.
BEGIN;
CREATE FUNCTION scc.a19_account_request_status(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; exports jsonb; deletions jsonb; more_exports boolean; more_deletions boolean;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'requestedAt',"requestedAt",'completedAt',"completedAt") ORDER BY "requestedAt" DESC,id DESC),'[]'::jsonb)
 INTO exports FROM (SELECT id,state,"requestedAt","completedAt" FROM scc."ExportRequest" WHERE "userId"=u AND scope='ACCOUNT' ORDER BY "requestedAt" DESC,id DESC LIMIT 20) q;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'requestedAt',"requestedAt",'completedAt',"completedAt") ORDER BY "requestedAt" DESC,id DESC),'[]'::jsonb)
 INTO deletions FROM (SELECT id,state,"requestedAt","completedAt" FROM scc."DeletionRequest" WHERE "userId"=u AND scope='ACCOUNT' ORDER BY "requestedAt" DESC,id DESC LIMIT 20) q;
 SELECT EXISTS(SELECT 1 FROM scc."ExportRequest" WHERE "userId"=u AND scope='ACCOUNT' OFFSET 20) INTO more_exports;
 SELECT EXISTS(SELECT 1 FROM scc."DeletionRequest" WHERE "userId"=u AND scope='ACCOUNT' OFFSET 20) INTO more_deletions;
 RETURN jsonb_build_object('status','ready','exports',exports,'deletions',deletions,'moreExports',more_exports,'moreDeletions',more_deletions);
END $fn$;
REVOKE ALL ON FUNCTION scc.a19_account_request_status(uuid,uuid) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a19_account_request_status(uuid,uuid) FROM %I',r);
 END IF;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a19_account_request_status(uuid,uuid) TO scc_app_login;
CREATE FUNCTION scc.a19_account_request_cancel(p_subject uuid,p_session uuid,p_kind text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; st scc."RequestState"; at_now timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('export','delete') OR p_request IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
 -- Same account lock order as M06 request admission; processor must use it too.
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind='export' THEN
  SELECT state INTO st FROM scc."ExportRequest" WHERE id=p_request AND "userId"=u AND scope='ACCOUNT' FOR UPDATE;
 ELSE
  SELECT state INTO st FROM scc."DeletionRequest" WHERE id=p_request AND "userId"=u AND scope='ACCOUNT' FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF st='CANCELLED' THEN RETURN jsonb_build_object('status','cancelled','requestId',p_request); END IF;
 IF st<>'PENDING' THEN RETURN jsonb_build_object('status','conflict'); END IF;
 IF p_kind='export' THEN
  UPDATE scc."ExportRequest" SET state='CANCELLED',"updatedAt"=at_now WHERE id=p_request AND "userId"=u AND state='PENDING';
 ELSE
  UPDATE scc."DeletionRequest" SET state='CANCELLED',"updatedAt"=at_now WHERE id=p_request AND "userId"=u AND state='PENDING';
 END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","requestId","updatedAt")
 VALUES(gen_random_uuid(),u,'ACCOUNT_REQUEST_CANCEL',CASE p_kind WHEN 'export' THEN 'ExportRequest' ELSE 'DeletionRequest' END,p_request::text,at_now,p_request::text,at_now);
 RETURN jsonb_build_object('status','cancelled','requestId',p_request);
END $fn$;
REVOKE ALL ON FUNCTION scc.a19_account_request_cancel(uuid,uuid,text,uuid) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a19_account_request_cancel(uuid,uuid,text,uuid) FROM %I',r);
 END IF;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a19_account_request_cancel(uuid,uuid,text,uuid) TO scc_app_login;
CREATE FUNCTION scc.a19_account_rights_prepare(p_subject uuid,p_session uuid,p_kind text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; st scc."RequestState"; profile jsonb; result jsonb;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('export','delete') OR p_request IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
 SELECT id,jsonb_build_object('displayName',"displayName",'locale',locale,'createdAt',"createdAt") INTO u,profile
 FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_kind='export' THEN
  SELECT state INTO st FROM scc."ExportRequest" WHERE id=p_request AND "userId"=u AND scope='ACCOUNT' FOR SHARE;
 ELSE
  SELECT state INTO st FROM scc."DeletionRequest" WHERE id=p_request AND "userId"=u AND scope='ACCOUNT' FOR SHARE;
 END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF st<>'PENDING' THEN RETURN jsonb_build_object('status','conflict'); END IF;
 IF p_kind='export' THEN
  -- Only explicitly projected own account metadata; no raw URL, identity token, attachment key or other account.
  SELECT jsonb_build_object(
   'profile',profile,
   'preferences', (SELECT coalesce(jsonb_agg(q),'[]'::jsonb) FROM (SELECT timezone,locale FROM scc."UserPreference" WHERE "userId"=u LIMIT 1) q),
   'notifications',(SELECT coalesce(jsonb_agg(q ORDER BY q.category,q.channel),'[]'::jsonb) FROM (SELECT category,channel,enabled,"quietStart","quietEnd" FROM scc."NotificationPreference" WHERE "userId"=u ORDER BY category,channel LIMIT 100) q),
   'consents',(SELECT coalesce(jsonb_agg(q ORDER BY q."grantedAt" DESC,q.id),'[]'::jsonb) FROM (SELECT id,purpose,"policyVersion","grantedAt","revokedAt" FROM scc."Consent" WHERE "userId"=u ORDER BY "grantedAt" DESC,id LIMIT 100) q),
   'savedCategories',(SELECT coalesce(jsonb_agg(q ORDER BY q.name,q.id),'[]'::jsonb) FROM (SELECT id,name,"iconKey" FROM scc."SavedProductCategory" WHERE "userId"=u ORDER BY name,id LIMIT 100) q),
   'savedItems',(SELECT coalesce(jsonb_agg(q ORDER BY q."createdAt" DESC,q.id),'[]'::jsonb) FROM (SELECT id,title,scope,"categoryId","createdAt" FROM scc."SavedProduct" WHERE "userId"=u ORDER BY "createdAt" DESC,id LIMIT 100) q),
   'exportRequests',(SELECT coalesce(jsonb_agg(q ORDER BY q."requestedAt" DESC,q.id),'[]'::jsonb) FROM (SELECT id,state,"requestedAt","completedAt" FROM scc."ExportRequest" WHERE "userId"=u AND scope='ACCOUNT' ORDER BY "requestedAt" DESC,id LIMIT 100) q),
   'deletionRequests',(SELECT coalesce(jsonb_agg(q ORDER BY q."requestedAt" DESC,q.id),'[]'::jsonb) FROM (SELECT id,state,"requestedAt","completedAt" FROM scc."DeletionRequest" WHERE "userId"=u AND scope='ACCOUNT' ORDER BY "requestedAt" DESC,id LIMIT 100) q)
  ) INTO result;
  RETURN jsonb_build_object('status','prepared','kind','export','requestId',p_request,'completeness','PARTIAL','data',result,
   'truncated',jsonb_build_object(
    'notifications',EXISTS(SELECT 1 FROM scc."NotificationPreference" WHERE "userId"=u OFFSET 100),
    'consents',EXISTS(SELECT 1 FROM scc."Consent" WHERE "userId"=u OFFSET 100),
    'savedCategories',EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u OFFSET 100),
    'savedItems',EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u OFFSET 100),
    'exportRequests',EXISTS(SELECT 1 FROM scc."ExportRequest" WHERE "userId"=u AND scope='ACCOUNT' OFFSET 100),
    'deletionRequests',EXISTS(SELECT 1 FROM scc."DeletionRequest" WHERE "userId"=u AND scope='ACCOUNT' OFFSET 100)),
    'released',false,'completed',false);
 END IF;
 -- Conservative review only: existence of dependencies, not eligibility for removal.
 SELECT jsonb_build_object(
  'ownership',EXISTS(SELECT 1 FROM scc."Garage" WHERE "createdById"=u) OR EXISTS(SELECT 1 FROM scc."GarageMembership" WHERE "userId"=u),
  'sharedAccess',EXISTS(SELECT 1 FROM scc."VehicleMembership" WHERE "userId"=u OR "shareInvitedById"=u) OR EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE "invitedById"=u),
  'fleet',EXISTS(SELECT 1 FROM scc."FleetMembership" WHERE "userId"=u OR "grantedById"=u) OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" WHERE "userId"=u OR "assignedById"=u) OR EXISTS(SELECT 1 FROM scc."FleetVehicleUse" WHERE "ownerUserId"=u OR "acceptedById"=u OR "revokedById"=u),
  'canonicalHistory',EXISTS(SELECT 1 FROM scc."Expense" WHERE "recordedById"=u) OR EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE "recordedById"=u) OR EXISTS(SELECT 1 FROM scc."ServiceRecord" WHERE "recordedById"=u) OR EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" WHERE "recordedById"=u),
  'transfer',EXISTS(SELECT 1 FROM scc."VehicleTransfer" WHERE "fromOwnerId"=u OR "targetAccountId"=u),
  'evidence',EXISTS(SELECT 1 FROM scc."Attachment" WHERE "ownerUserId"=u OR "evidenceReviewerId"=u) OR EXISTS(SELECT 1 FROM scc."ExtractionResult" WHERE "reviewedById"=u),
  'operatorSupport',EXISTS(SELECT 1 FROM scc."PlatformOperator" WHERE "userId"=u) OR EXISTS(SELECT 1 FROM scc."SupportCase" WHERE "requesterId"=u) OR EXISTS(SELECT 1 FROM scc."SupportAccessGrant" WHERE "requesterId"=u OR "approvedByUserId"=u),
  'serviceRelationships',EXISTS(SELECT 1 FROM scc."ProviderVehicleIntake" WHERE "createdById"=u OR "recipientId"=u) OR EXISTS(SELECT 1 FROM scc."ServiceBooking" WHERE "requestedById"=u) OR EXISTS(SELECT 1 FROM scc."BookingStatusEvent" WHERE "actorId"=u) OR EXISTS(SELECT 1 FROM scc."InsuranceQuoteRequest" WHERE "requesterId"=u) OR EXISTS(SELECT 1 FROM scc."InsuranceReferral" WHERE "requesterId"=u),
  'consentAudit',EXISTS(SELECT 1 FROM scc."Consent" WHERE "userId"=u) OR EXISTS(SELECT 1 FROM scc."AuditEvent" WHERE "actorId"=u),
  'privateSettings',EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u) OR EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u) OR EXISTS(SELECT 1 FROM scc."UserPreference" WHERE "userId"=u) OR EXISTS(SELECT 1 FROM scc."NotificationPreference" WHERE "userId"=u) OR EXISTS(SELECT 1 FROM scc."Reminder" WHERE "recipientId"=u) OR EXISTS(SELECT 1 FROM scc."CommerceOwnerPushSubscription" WHERE "ownerId"=u)
 ) INTO result;
 RETURN jsonb_build_object('status','prepared','kind','delete','requestId',p_request,'dependencies',result,'reviewRequired',true,'executionAllowed',false,'completed',false);
END $fn$;
REVOKE ALL ON FUNCTION scc.a19_account_rights_prepare(uuid,uuid,text,uuid) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a19_account_rights_prepare(uuid,uuid,text,uuid) FROM %I',r);
 END IF;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a19_account_rights_prepare(uuid,uuid,text,uuid) TO scc_app_login;
COMMIT;
