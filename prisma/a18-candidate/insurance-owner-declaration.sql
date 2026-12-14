-- A18 unregistered candidate; schema-first private owner choice, not consent or lead.
BEGIN;
CREATE TABLE scc."InsuranceOfficeDeclaration" (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 "actorId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 "vehicleId" uuid NOT NULL REFERENCES scc."Vehicle"(id) ON DELETE RESTRICT,
 "periodId" uuid NOT NULL,
 type scc."VehicleComplianceType" NOT NULL CHECK(type IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')),
 "expiryId" uuid,
 choice text NOT NULL CHECK(choice IN ('UNKNOWN','EXISTING','NONE')),
 "contextDigest" char(64) NOT NULL CHECK("contextDigest" ~ '^[0-9a-f]{64}$'),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "lastRequestId" uuid NOT NULL UNIQUE,
 "lastRequestDigest" char(64) NOT NULL CHECK("lastRequestDigest" ~ '^[0-9a-f]{64}$'),
 "confirmedAt" timestamptz(3) NOT NULL,
 "createdAt" timestamptz(3) NOT NULL DEFAULT now(),
 "updatedAt" timestamptz(3) NOT NULL,
 CONSTRAINT insurance_office_declaration_scope_key UNIQUE("actorId","vehicleId","periodId",type),
 FOREIGN KEY("periodId","vehicleId") REFERENCES scc."VehicleOwnershipPeriod"(id,"vehicleId") ON DELETE RESTRICT ON UPDATE RESTRICT,
 FOREIGN KEY("expiryId","vehicleId","periodId",type) REFERENCES scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type) ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE INDEX "InsuranceOfficeDeclaration_vehicleId_periodId_type_idx" ON scc."InsuranceOfficeDeclaration"("vehicleId","periodId",type);
ALTER TABLE scc."InsuranceOfficeDeclaration" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE scc."InsuranceOfficeDeclaration" FROM PUBLIC;
CREATE FUNCTION scc.a18_insurance_owner_declaration(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pid uuid; act text; typ scc."VehicleComplianceType"; at_now timestamptz:=date_trunc('milliseconds',statement_timestamp());
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 doc scc."VehicleDocumentExpiry"%ROWTYPE; prior scc."InsuranceOfficeDeclaration"%ROWTYPE;
 doc_ids uuid[]; doc_facts jsonb; link_facts jsonb; linked text:='ABSENT'; expiry_state text:='UNKNOWN';
 context_hash text; current_choice text; choice_value text; stale boolean; rid uuid; req_hash text;
 expected integer; current_revision integer:=0; replayed boolean:=false;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT opd.id INTO pid FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 AND ve.id=p_vehicle AND ve.status='ACTIVE' AND opd."startedAt"<=at_now FOR SHARE OF gm,ve,opd;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p_payload->'type') IS DISTINCT FROM 'string' OR p_payload->>'type' NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')
 THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';typ:=(p_payload->>'type')::scc."VehicleComplianceType";
 IF act='read' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','type')) THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF act='record' THEN
  IF NOT(p_payload ?& ARRAY['action','type','requestId','periodId','contextToken','revision','choice'])
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','type','requestId','periodId','contextToken','revision','choice'))
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','periodId','contextToken','choice']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   OR p_payload->>'requestId' !~ uuid_pattern OR p_payload->>'periodId' !~ uuid_pattern
   OR p_payload->>'contextToken' !~ '^[0-9a-f]{64}$' OR p_payload->>'choice' NOT IN ('UNKNOWN','EXISTING','NONE')
   OR jsonb_typeof(p_payload->'revision') IS DISTINCT FROM 'number' OR p_payload->>'revision' !~ '^(0|[1-9][0-9]{0,9})$'
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF (p_payload->>'periodId')::uuid<>pid THEN RETURN jsonb_build_object('status','conflict');END IF;
  rid:=(p_payload->>'requestId')::uuid;expected:=(p_payload->>'revision')::integer;choice_value:=p_payload->>'choice';
  req_hash:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
 ELSE RETURN jsonb_build_object('status','invalid');END IF;
 -- Same canonical active/non-superseded insurance documents, never a policy name guess.
 SELECT coalesce(array_agg(d.id ORDER BY d.id),ARRAY[]::uuid[]),
 coalesce(jsonb_agg(jsonb_build_array(d.id,d."effectiveFrom",d."expiresOn",d."providerLinkId") ORDER BY d.id),'[]'::jsonb)
 INTO doc_ids,doc_facts FROM scc."VehicleDocumentExpiry" d
 WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.type=typ AND d.status='ACTIVE'
 AND (d."effectiveFrom" IS NULL OR d."effectiveFrom"<=today)
 AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id);
 IF cardinality(doc_ids)=1 THEN
  SELECT * INTO doc FROM scc."VehicleDocumentExpiry" WHERE id=doc_ids[1] FOR SHARE;
  IF doc."expiresOn" IS NOT NULL THEN expiry_state:=CASE WHEN doc."expiresOn"<today THEN 'EXPIRED' WHEN doc."expiresOn"<=today+30 THEN 'EXPIRING' ELSE 'CURRENT' END;END IF;
 END IF;
 -- Generic operational links are not insurance office identities. Active scoped link
 -- attached to the exact insurance document is protective evidence, not a commercial mapping.
 SELECT coalesce(jsonb_agg(jsonb_build_array(l.id,l.status,l."ownerApprovedAt",l."providerAcceptedAt",l."expiresAt",l."revokedAt",
  l."expiresAt">at_now) ORDER BY l.id),'[]'::jsonb) INTO link_facts
 FROM scc."ProviderVehicleLink" l WHERE l."vehicleId"=p_vehicle AND l."periodId"=pid
 AND (l.status IN ('ACTIVE','PENDING') OR EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d.id=ANY(doc_ids) AND d."providerLinkId"=l.id));
 IF cardinality(doc_ids)>1 THEN linked:='UNRESOLVED';
 ELSIF doc."providerLinkId" IS NOT NULL THEN
  IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l WHERE l.id=doc."providerLinkId" AND l."vehicleId"=p_vehicle AND l."periodId"=pid
    AND l.status='ACTIVE' AND l."ownerApprovedAt" IS NOT NULL AND l."ownerApprovedAt"<=at_now AND l."providerAcceptedAt" IS NOT NULL
    AND l."providerAcceptedAt"<=at_now AND l."revokedAt" IS NULL AND l."expiresAt">at_now)
  THEN linked:='PRESENT';ELSE linked:='UNRESOLVED';END IF;
 ELSIF link_facts<>'[]'::jsonb THEN linked:='UNRESOLVED';END IF;
 context_hash:=encode(sha256(convert_to(jsonb_build_array(pid,typ,doc_facts,link_facts,linked)::text,'UTF8')),'hex');
 SELECT * INTO prior FROM scc."InsuranceOfficeDeclaration" WHERE "actorId"=u AND "vehicleId"=p_vehicle AND "periodId"=pid AND type=typ FOR UPDATE;
 IF FOUND THEN current_revision:=prior.revision;END IF;
 IF act='record' THEN
  IF p_payload->>'contextToken'<>context_hash THEN RETURN jsonb_build_object('status','conflict');END IF;
  IF prior."lastRequestId"=rid THEN
   IF prior."lastRequestDigest"<>req_hash THEN RETURN jsonb_build_object('status','conflict');END IF;
   replayed:=true;
  ELSE
   IF expected<>current_revision OR current_revision>=2147483647 THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF current_revision=0 THEN
    INSERT INTO scc."InsuranceOfficeDeclaration"("actorId","vehicleId","periodId",type,"expiryId",choice,"contextDigest","lastRequestId","lastRequestDigest","confirmedAt","updatedAt")
    VALUES(u,p_vehicle,pid,typ,doc.id,choice_value,context_hash,rid,req_hash,at_now,at_now) RETURNING * INTO prior;
   ELSE
    UPDATE scc."InsuranceOfficeDeclaration" SET "expiryId"=doc.id,choice=choice_value,"contextDigest"=context_hash,revision=current_revision+1,
    "lastRequestId"=rid,"lastRequestDigest"=req_hash,"confirmedAt"=at_now,"updatedAt"=at_now WHERE id=prior.id RETURNING * INTO prior;
   END IF;
   current_revision:=prior.revision;
  END IF;
 END IF;
 stale:=current_revision>0 AND prior."contextDigest" IS DISTINCT FROM context_hash;
 current_choice:=CASE WHEN current_revision=0 OR stale THEN 'UNKNOWN' ELSE prior.choice END;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'type',typ,'asOf',today,
  'expiryId',doc.id,'expiresOn',doc."expiresOn",'expiryState',expiry_state,'ambiguous',cardinality(doc_ids)>1,
  'officeLink',linked,'choice',current_choice,'savedChoice',CASE WHEN current_revision>0 THEN prior.choice ELSE NULL END,
  'revision',current_revision,'contextToken',context_hash,'stale',stale,'confirmedAt',prior."confirmedAt",'replayed',replayed,
  'privatePlanningReady',current_choice='NONE' AND linked='ABSENT' AND expiry_state IN ('EXPIRING','EXPIRED') AND cardinality(doc_ids)=1,
  'transmitted',false,'revenueEligible',false,'activationEnabled',false);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
 WHEN invalid_text_representation OR numeric_value_out_of_range THEN RETURN jsonb_build_object('status','invalid');
END $fn$;
REVOKE ALL ON FUNCTION scc.a18_insurance_owner_declaration(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON TABLE scc."InsuranceOfficeDeclaration" FROM %I',r);
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a18_insurance_owner_declaration(uuid,uuid,uuid,jsonb) FROM %I',r);
 END IF;
END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.a18_insurance_owner_declaration(uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
