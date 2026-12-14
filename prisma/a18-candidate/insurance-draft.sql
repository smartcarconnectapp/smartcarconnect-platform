-- A18 staged native draft-only writer. Not a registered migration.
-- Integrate after M30/M31 and qualify under the restricted migration owner.
-- No schema change, grant to browser roles, insurance activation or customer data.
BEGIN;
CREATE FUNCTION scc.a18_insurance_draft(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; op uuid; act text; rid uuid; target uuid; digest text; prior scc."AuditEvent"%ROWTYPE;
 at_now timestamptz:=date_trunc('milliseconds',statement_timestamp());
 partner scc."InsuranceCommercePartner"%ROWTYPE; agreement scc."InsurancePartnerAgreement"%ROWTYPE;
 code_value text; display_value text; kind_value text; channel_value text; terms_value text;
 from_date date; to_date date; evidence uuid; next_version integer; partners jsonb; agreements jsonb;
 result_draft jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE'
 AND "revokedAt" IS NULL AND "activatedAt"<=at_now FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) INTO partners FROM
   (SELECT id,code,"displayName",kind,status FROM scc."InsuranceCommercePartner" WHERE status='DRAFT' ORDER BY "createdAt" DESC,id LIMIT 200) x;
  SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) INTO agreements FROM
   (SELECT a.id,a."partnerId",a.version,a.channel,a.state,a."effectiveFrom",a."effectiveTo",a."evidenceId",a."remunerationTerms",
    a."quoteDistributionAllowed",a."referralAllowed",a."dataSharingAllowed",a."remunerationAllowed"
    FROM scc."InsurancePartnerAgreement" a JOIN scc."InsuranceCommercePartner" p ON p.id=a."partnerId"
    WHERE a.state='DRAFT' AND p.status='DRAFT' ORDER BY a."createdAt" DESC,a.id LIMIT 200) x;
  RETURN jsonb_build_object('status','ready','partners',partners,'agreements',agreements,'activationEnabled',false);
 END IF;
 IF act NOT IN ('draftPartner','draftAgreement') OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
 OR (p_payload->>'requestId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 THEN RETURN jsonb_build_object('status','invalid');END IF;
 rid:=(p_payload->>'requestId')::uuid;
 IF act='draftPartner' THEN
  IF NOT (p_payload ?& ARRAY['action','requestId','code','displayName','kind'])
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','code','displayName','kind'))
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['code','displayName','kind']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  code_value:=p_payload->>'code';display_value:=p_payload->>'displayName';kind_value:=p_payload->>'kind';
  IF code_value !~ '^[A-Z0-9][A-Z0-9_-]{0,63}$' OR length(display_value) NOT BETWEEN 1 AND 160
   OR display_value<>btrim(display_value) OR display_value ~ '[[:cntrl:]]' OR kind_value NOT IN ('INSURER','BROKER','OTHER')
   THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSE
  IF NOT (p_payload ?& ARRAY['action','requestId','partnerId','channel','effectiveFrom','effectiveTo','evidenceId','remunerationTerms'])
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','partnerId','channel','effectiveFrom','effectiveTo','evidenceId','remunerationTerms'))
   OR jsonb_typeof(p_payload->'partnerId') IS DISTINCT FROM 'string' OR (p_payload->>'partnerId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'channel') IS DISTINCT FROM 'string'
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['effectiveFrom','effectiveTo','evidenceId','remunerationTerms']) k WHERE jsonb_typeof(p_payload->k) NOT IN ('null','string'))
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'partnerId')::uuid;channel_value:=p_payload->>'channel';terms_value:=p_payload->>'remunerationTerms';
  IF length(channel_value) NOT BETWEEN 1 AND 80 OR channel_value<>btrim(channel_value) OR channel_value ~ '[[:cntrl:]]'
   OR (terms_value IS NOT NULL AND (length(terms_value) NOT BETWEEN 1 AND 500 OR terms_value<>btrim(terms_value) OR terms_value ~ '[[:cntrl:]]'))
   OR (p_payload->>'effectiveFrom' IS NOT NULL AND p_payload->>'effectiveFrom' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
   OR (p_payload->>'effectiveTo' IS NOT NULL AND p_payload->>'effectiveTo' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
   OR (p_payload->>'evidenceId' IS NOT NULL AND p_payload->>'evidenceId' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  from_date:=(p_payload->>'effectiveFrom')::date;to_date:=(p_payload->>'effectiveTo')::date;evidence:=(p_payload->>'evidenceId')::uuid;
  IF (from_date IS NOT NULL AND to_char(from_date,'YYYY-MM-DD')<>p_payload->>'effectiveFrom')
   OR (to_date IS NOT NULL AND to_char(to_date,'YYYY-MM-DD')<>p_payload->>'effectiveTo')
   OR (from_date IS NOT NULL AND to_date IS NOT NULL AND from_date>to_date)
   THEN RETURN jsonb_build_object('status','invalid');END IF;
 END IF;
 digest:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
 SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
 IF FOUND THEN
  IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op
   OR prior.action IS DISTINCT FROM 'A18_'||act OR prior."entityType" IS DISTINCT FROM 'InsuranceDraft'
   OR prior."entityRef" IS DISTINCT FROM rid::text OR prior."safeMetadata"->>'digest' IS DISTINCT FROM digest
   THEN RETURN jsonb_build_object('status','conflict');END IF;
 ELSE
  IF act='draftPartner' THEN
   INSERT INTO scc."InsuranceCommercePartner"(id,code,"displayName",kind,status,"updatedAt")
    VALUES(rid,code_value,display_value,kind_value::scc."InsurancePartnerKind",'DRAFT',at_now);
  ELSE
   SELECT * INTO partner FROM scc."InsuranceCommercePartner" WHERE id=target AND status='DRAFT' FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF evidence IS NOT NULL THEN
    PERFORM 1 FROM scc."EvidenceSource" WHERE id=evidence FOR SHARE;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid');END IF;
   END IF;
   SELECT coalesce(max(version),0) INTO next_version FROM scc."InsurancePartnerAgreement" WHERE "partnerId"=target;
   IF next_version>=2147483647 THEN RETURN jsonb_build_object('status','conflict');END IF;
   INSERT INTO scc."InsurancePartnerAgreement"(id,"partnerId",version,channel,state,"effectiveFrom","effectiveTo","evidenceId","remunerationTerms",
    "authorizedById","authorizedAt","quoteDistributionAllowed","referralAllowed","dataSharingAllowed","remunerationAllowed","approvedLandingUrl","updatedAt")
    VALUES(rid,target,next_version+1,channel_value,'DRAFT',from_date,to_date,evidence,terms_value,NULL,NULL,false,false,false,false,NULL,at_now);
  END IF;
  INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A18_'||act,'InsuranceDraft',rid::text,at_now,rid::text,jsonb_build_object('digest',digest),at_now);
 END IF;
 IF act='draftPartner' THEN
  SELECT * INTO partner FROM scc."InsuranceCommercePartner" WHERE id=rid AND status='DRAFT' FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
  result_draft:=jsonb_build_object('id',partner.id,'code',partner.code,'displayName',partner."displayName",'kind',partner.kind,'status',partner.status);
 ELSE
  SELECT a.* INTO agreement FROM scc."InsurancePartnerAgreement" a JOIN scc."InsuranceCommercePartner" p ON p.id=a."partnerId"
   WHERE a.id=rid AND a."partnerId"=target AND a.state='DRAFT' AND p.status='DRAFT' AND a."authorizedById" IS NULL AND a."authorizedAt" IS NULL
   AND NOT a."quoteDistributionAllowed" AND NOT a."referralAllowed" AND NOT a."dataSharingAllowed" AND NOT a."remunerationAllowed" AND a."approvedLandingUrl" IS NULL FOR SHARE OF a,p;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
  result_draft:=jsonb_build_object('id',agreement.id,'partnerId',agreement."partnerId",'version',agreement.version,'channel',agreement.channel,'state',agreement.state,
   'effectiveFrom',agreement."effectiveFrom",'effectiveTo',agreement."effectiveTo",'evidenceId',agreement."evidenceId",'remunerationTerms',agreement."remunerationTerms",
   'authorizedById',NULL,'authorizedAt',NULL,'quoteDistributionAllowed',false,'referralAllowed',false,'dataSharingAllowed',false,'remunerationAllowed',false,'approvedLandingUrl',NULL);
 END IF;
 RETURN jsonb_build_object('status','ready','draft',result_draft,'activationEnabled',false);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
 WHEN invalid_datetime_format OR datetime_field_overflow OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN jsonb_build_object('status','invalid');
END $fn$;
REVOKE ALL ON FUNCTION scc.a18_insurance_draft(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.a18_insurance_draft(uuid,uuid,jsonb) FROM %I',r);END IF;
END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.a18_insurance_draft(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
