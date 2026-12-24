-- Unified scoped portfolio rows. Provisional intake names do not establish ownership.
BEGIN;
ALTER TABLE scc."ProviderVehicleIntake" ADD COLUMN "vehicleName" text, ADD COLUMN "ownerName" text;
ALTER TABLE scc."ProviderVehicleIntake" DROP CONSTRAINT a16_intake_basic;
ALTER TABLE scc."ProviderVehicleIntake" ADD CONSTRAINT a16_intake_basic CHECK (coalesce(length(btrim(make)),0)+coalesce(length(btrim(model)),0)+coalesce(length(btrim("vehicleName")),0)>0 AND length(make)<=120 AND length(model)<=120 AND ("modelYear" IS NULL OR "modelYear" BETWEEN 1900 AND 2200) AND ("customerGroup" IS NULL OR length("customerGroup") BETWEEN 1 AND 120) AND ("ownerName" IS NULL OR length("ownerName") BETWEEN 1 AND 120) AND ("vehicleName" IS NULL OR length("vehicleName") BETWEEN 1 AND 120));
CREATE OR REPLACE FUNCTION scc.a16_intake(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $intake$
DECLARE u uuid; pr uuid; iid uuid; target uuid; v uuid; pid uuid; owner_g uuid; partner uuid; x scc."ProviderVehicleIntake"%ROWTYPE; sp_name text; act text; t timestamptz; a jsonb; r jsonb; mk text; md text; yr int; grp text; insurance date; compulsory date; tax date; cats scc."ProviderReadCategory"[]; dr record; doc_id uuid; link_id uuid; import_dates boolean; provider_ok boolean; existing_link uuid; selected uuid; cursor_id uuid; proposal jsonb; proposal_id uuid; performed timestamptz; work_text text; part_text text; task_text text; line_items jsonb; import_services boolean; location_id uuid; service_id uuid; existing_state scc."MembershipStatus"; query_text text; vehicle_name text; owner_name text;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('draft','list','inbox','invite','cancel','decline','claim','addService') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE act WHEN 'draft' THEN ARRAY['action','providerId','intakeId','make','model','modelYear','customerGroup','vehicleName','ownerName','insuranceExpiresOn','compulsoryExpiresOn','taxExpiresOn'] WHEN 'list' THEN ARRAY['action','providerId','after','query','intakeId'] WHEN 'addService' THEN ARRAY['action','intakeId','proposalId','performedAt','workType','part','task'] WHEN 'inbox' THEN ARRAY['action'] WHEN 'invite' THEN ARRAY['action','intakeId','recipientCode'] WHEN 'claim' THEN ARRAY['action','intakeId','vehicleId','newVehicle','importDates','categories','importServices'] ELSE ARRAY['action','intakeId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 IF act='inbox' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'providerName',sp.name,'vehicleName',i."vehicleName",'ownerName',i."ownerName",'make',i.make,'model',i.model,'modelYear',i."modelYear",'insuranceExpiresOn',i."insuranceExpiresOn",'compulsoryExpiresOn',i."compulsoryExpiresOn",'taxExpiresOn',i."taxExpiresOn",'serviceProposals',i."serviceProposals",'expiresAt',i."expiresAt") ORDER BY i."createdAt" DESC,i.id),'[]'::jsonb) INTO a
  FROM (SELECT * FROM scc."ProviderVehicleIntake" WHERE "recipientId"=u AND state='INVITED' AND "expiresAt">t ORDER BY "createdAt" DESC,id LIMIT 201) i
  JOIN scc."ServiceProvider" sp ON sp.id=i."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  IF jsonb_array_length(a)>200 THEN RETURN jsonb_build_object('status','limit'); END IF;
  RETURN jsonb_build_object('status','ready','intakes',a,'accountCode',u);
 END IF;
 IF act IN ('draft','list') THEN
  IF coalesce(p->>'providerId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;pr:=(p->>'providerId')::uuid;
 ELSE
  IF coalesce(p->>'intakeId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;iid:=(p->>'intakeId')::uuid;
  SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;pr:=x."providerId";
 END IF;
 SELECT pg."createdById",sp.name INTO partner,sp_name FROM scc."ServiceProvider" sp
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION'
 JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=pg."createdById" AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL
 JOIN scc."AppUser" pa ON pa.id=pg."createdById" AND pa.status='ACTIVE' AND pa."authSubject" IS NOT NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,pg,pm,pa;
 provider_ok:=FOUND AND partner=u;
 IF act IN ('draft','list','invite','cancel','addService') AND NOT provider_ok THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act IN ('claim','decline') AND (x."recipientId" IS DISTINCT FROM u OR partner IS NULL OR partner=u) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='list' THEN
  IF p ? 'intakeId' AND coalesce(p->>'intakeId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p ? 'query' AND (jsonb_typeof(p->'query') NOT IN ('string','null') OR length(p->>'query')>120 OR p->>'query'~'[[:cntrl:]]') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  query_text:=nullif(lower(btrim(p->>'query')),'');
  IF p->>'after' IS NOT NULL THEN IF p->>'after'!~*pat THEN RETURN jsonb_build_object('status','invalid');END IF;cursor_id:=(p->>'after')::uuid;END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'vehicleName',i."vehicleName",'ownerName',i."ownerName",'make',i.make,'model',i.model,'modelYear',i."modelYear",'customerGroup',i."customerGroup",'state',CASE WHEN i.state='INVITED' AND i."expiresAt"<=t THEN 'EXPIRED' ELSE i.state::text END,'insuranceExpiresOn',i."insuranceExpiresOn",'compulsoryExpiresOn',i."compulsoryExpiresOn",'taxExpiresOn',i."taxExpiresOn",'serviceProposals',i."serviceProposals") ORDER BY i.id),'[]'::jsonb),(array_agg(i.id ORDER BY i.id DESC))[1] INTO a,selected
  FROM (SELECT * FROM scc."ProviderVehicleIntake" WHERE "providerId"=pr AND state IN ('DRAFT','INVITED') AND (p->>'intakeId' IS NULL OR id=(p->>'intakeId')::uuid) AND (cursor_id IS NULL OR id>cursor_id) AND (query_text IS NULL OR strpos(lower(concat_ws(' ',make,model,"modelYear"::text,"customerGroup","vehicleName","ownerName")),query_text)>0) ORDER BY id LIMIT 100) i;
  RETURN jsonb_build_object('status','ready','intakes',a,'next',CASE WHEN jsonb_array_length(a)=100 THEN selected END);
 END IF;
 IF act='draft' THEN
  IF coalesce(p->>'intakeId','')!~*pat OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('make','model','customerGroup','vehicleName','ownerName') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR (p->>'modelYear' IS NOT NULL AND (p->>'modelYear'!~'^[0-9]{4}$' OR jsonb_typeof(p->'modelYear')<>'number')) OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('insuranceExpiresOn','compulsoryExpiresOn','taxExpiresOn') AND j.value<>'null'::jsonb AND (jsonb_typeof(j.value)<>'string' OR j.value#>>'{}'!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  iid:=(p->>'intakeId')::uuid;mk:=nullif(btrim(p->>'make'),'');md:=nullif(btrim(p->>'model'),'');grp:=nullif(btrim(p->>'customerGroup'),'');
  vehicle_name:=nullif(btrim(p->>'vehicleName'),'');owner_name:=nullif(btrim(p->>'ownerName'),'');
  IF mk IS NULL AND md IS NULL AND vehicle_name IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  BEGIN yr:=(p->>'modelYear')::int;insurance:=(p->>'insuranceExpiresOn')::date;compulsory:=(p->>'compulsoryExpiresOn')::date;tax:=(p->>'taxExpiresOn')::date;
  EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN jsonb_build_object('status','invalid'); END;
  IF yr NOT BETWEEN 1900 AND 2200 OR insurance<'1900-01-01' OR compulsory<'1900-01-01' OR tax<'1900-01-01' THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid FOR UPDATE;
  IF FOUND THEN
   IF x."providerId"=pr AND x."createdById"=u AND x.make IS NOT DISTINCT FROM mk AND x.model IS NOT DISTINCT FROM md AND x."modelYear" IS NOT DISTINCT FROM yr AND x."customerGroup" IS NOT DISTINCT FROM grp AND x."vehicleName" IS NOT DISTINCT FROM vehicle_name AND x."ownerName" IS NOT DISTINCT FROM owner_name AND x."insuranceExpiresOn" IS NOT DISTINCT FROM insurance AND x."compulsoryExpiresOn" IS NOT DISTINCT FROM compulsory AND x."taxExpiresOn" IS NOT DISTINCT FROM tax THEN RETURN jsonb_build_object('status','ready','id',iid,'state',x.state); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  INSERT INTO scc."ProviderVehicleIntake"(id,"providerId","createdById",make,model,"modelYear","customerGroup","vehicleName","ownerName","insuranceExpiresOn","compulsoryExpiresOn","taxExpiresOn","updatedAt") VALUES(iid,pr,u,mk,md,yr,grp,vehicle_name,owner_name,insurance,compulsory,tax,t);
 ELSIF act='addService' THEN
  -- Only the provider may append a bounded nonfinancial proposal before invitation.
  IF x.state<>'DRAFT' AND NOT (x.state='INVITED' AND x."expiresAt"<=t) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF coalesce(p->>'proposalId','')!~*pat OR coalesce(p->>'performedAt','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$' OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('workType','part','task') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>240 OR j.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  proposal_id:=(p->>'proposalId')::uuid;work_text:=nullif(btrim(p->>'workType'),'');part_text:=nullif(btrim(p->>'part'),'');task_text:=nullif(btrim(p->>'task'),'');
  BEGIN performed:=(p->>'performedAt')::timestamptz; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN jsonb_build_object('status','invalid'); END;
  IF work_text IS NULL OR performed<'1900-01-01' OR performed>t+interval '1 minute' OR (task_text IS NOT NULL AND task_text NOT IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  proposal:=jsonb_build_object('id',proposal_id,'performedAt',to_char(performed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType',work_text,'part',part_text,'task',task_text,'createdById',u);
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(x."serviceProposals") j WHERE j->>'id'=proposal_id::text) THEN
   IF x."serviceProposals" @> jsonb_build_array(proposal) THEN RETURN jsonb_build_object('status','ready','id',iid,'state',x.state); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  IF jsonb_array_length(x."serviceProposals")>=20 OR EXISTS(SELECT 1 FROM jsonb_array_elements(x."serviceProposals") j WHERE (j->>'performedAt')::timestamptz=performed AND lower(j->>'workType')=lower(work_text)) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."ProviderVehicleIntake" SET "serviceProposals"="serviceProposals"||jsonb_build_array(proposal),state='DRAFT',"recipientId"=NULL,"expiresAt"=NULL,"updatedAt"=t WHERE id=iid;
 ELSIF act='invite' THEN
  IF coalesce(p->>'recipientCode','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;target:=(p->>'recipientCode')::uuid;
  IF target=u OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=target AND status='ACTIVE' AND "authSubject" IS NOT NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF x.state='INVITED' AND x."recipientId"=target AND x."expiresAt">t THEN RETURN jsonb_build_object('status','ready','id',iid,'state','INVITED'); END IF;
  IF x.state<>'DRAFT' AND NOT (x.state='INVITED' AND x."expiresAt"<=t) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."ProviderVehicleIntake" SET state='INVITED',"recipientId"=target,"expiresAt"=t+interval '48 hours',"updatedAt"=t WHERE id=iid;
 ELSIF act IN ('cancel','decline') THEN
  IF x.state='CANCELLED' THEN RETURN jsonb_build_object('status','ready','id',iid,'state','CANCELLED'); END IF;
  IF x.state='CLAIMED' THEN RETURN jsonb_build_object('status','conflict'); END IF;
  UPDATE scc."ProviderVehicleIntake" SET state='CANCELLED',"updatedAt"=t WHERE id=iid;
 ELSE
  -- The verified recipient explicitly chooses an existing owned vehicle or creates one.
  -- No inferred match by registration/VIN, no provider-created personal ownership.
  IF jsonb_typeof(p->'newVehicle') IS DISTINCT FROM 'boolean' OR jsonb_typeof(p->'importDates') IS DISTINCT FROM 'boolean' OR (p->>'newVehicle'='true' AND p->>'vehicleId' IS NOT NULL) OR (p->>'newVehicle'='false' AND coalesce(p->>'vehicleId','')!~*pat) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  v:=CASE WHEN p->>'newVehicle'='true' THEN iid ELSE (p->>'vehicleId')::uuid END;
  IF p ? 'importServices' AND jsonb_typeof(p->'importServices') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  import_dates:=(p->>'importDates')::boolean;import_services:=coalesce((p->>'importServices')::boolean,false);
  IF x.state='CLAIMED' THEN
   IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" vv ON vv.id=l."vehicleId" JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."endedAt" IS NULL JOIN scc."Garage" ga ON ga.id=vv."garageId" AND ga."createdById"=u AND ga.kind='PERSONAL' WHERE l.id=x."linkId" AND l."vehicleId"=v AND op."garageId"=ga.id AND vv.status='ACTIVE') THEN RETURN jsonb_build_object('status','ready','id',iid,'state','CLAIMED','vehicleId',v); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  IF x.state<>'INVITED' OR x."expiresAt"<=t THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF NOT (p ? 'categories') OR jsonb_typeof(p->'categories')='null' THEN cats:=ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[];
  ELSE
   IF jsonb_typeof(p->'categories')<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF jsonb_array_length(p->'categories')>5 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'categories') j WHERE j NOT IN ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE') OR j IS NULL) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   SELECT coalesce(array_agg(DISTINCT j::scc."ProviderReadCategory" ORDER BY j::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO cats FROM jsonb_array_elements_text(p->'categories') j;
  END IF;
  BEGIN
   IF p->>'newVehicle'='true' THEN
    IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=v) THEN RAISE EXCEPTION 'duplicate id' USING ERRCODE='22023'; END IF;
    r:=scc.personal_garage(p_subject,p_session,'create',v,jsonb_strip_nulls(jsonb_build_object('nickname',x."vehicleName",'make',x.make,'model',x.model,'modelYear',x."modelYear")));
    IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle admission' USING ERRCODE='22023'; END IF;
   END IF;
   SELECT ga.id,op.id INTO owner_g,pid FROM scc."Vehicle" vv JOIN scc."Garage" ga ON ga.id=vv."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=u
   JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
   JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=vv.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
   WHERE vv.id=v AND vv.status='ACTIVE' FOR UPDATE OF vv FOR SHARE OF op,gm,ga;
   IF NOT FOUND THEN RAISE EXCEPTION 'not current owner' USING ERRCODE='22023'; END IF;
   -- No silent replacement of an existing provider relationship or another party's policy.
   SELECT id,status INTO existing_link,existing_state FROM scc."ProviderVehicleLink" WHERE "providerId"=pr AND "vehicleId"=v AND "periodId"=pid AND status IN ('PENDING','ACTIVE') FOR UPDATE;
   IF FOUND THEN
    IF existing_state<>'ACTIVE' THEN RAISE EXCEPTION 'pending relationship: resolve first' USING ERRCODE='22023'; END IF;
    -- Never expand or replace previously granted access during claim.
    link_id:=existing_link;
   ELSE
    link_id:=gen_random_uuid();
    INSERT INTO scc."ProviderVehicleLink"(id,"providerId","vehicleId","periodId","invitedById",status,"ownerApprovedAt","providerAcceptedAt","expiresAt","readCategories","customRead","customerGroup","updatedAt") VALUES(link_id,pr,v,pid,x."createdById",'ACTIVE',t,x."updatedAt",x."expiresAt",cats,coalesce(jsonb_typeof(p->'categories')<>'null',false),coalesce(x."ownerName",x."customerGroup"),t);
   END IF;
   IF import_dates THEN
    FOR dr IN SELECT * FROM (VALUES ('VOLUNTARY_INSURANCE'::scc."VehicleComplianceType",x."insuranceExpiresOn"),('COMPULSORY_INSURANCE'::scc."VehicleComplianceType",x."compulsoryExpiresOn"),('ROAD_TAX'::scc."VehicleComplianceType",x."taxExpiresOn")) d(typ,expiry) WHERE d.expiry IS NOT NULL LOOP
     IF EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v AND e."periodId"=pid AND e.type=dr.typ AND e.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id)) THEN
      -- Same value is already canonical; a different/unknown current value requires owner reconciliation.
      IF EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v AND e."periodId"=pid AND e.type=dr.typ AND e.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id) AND e."expiresOn" IS DISTINCT FROM dr.expiry) THEN RAISE EXCEPTION 'conflicting existing expiry' USING ERRCODE='22023'; END IF;
     ELSE
      doc_id:=md5('a16:intake:'||iid::text||':'||dr.typ::text)::uuid;
      r:=scc.personal_maintenance(p_subject,p_session,v,jsonb_build_object('action','record','requestId',doc_id::text,'type',dr.typ::text,'expiresOn',dr.expiry::text,'provider',sp_name));
      IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical expiry admission' USING ERRCODE='22023'; END IF;
      UPDATE scc."VehicleDocumentExpiry" SET "providerLinkId"=link_id WHERE id=doc_id AND "vehicleId"=v AND "periodId"=pid;
     END IF;
    END LOOP;
   END IF;
   IF import_services AND jsonb_array_length(x."serviceProposals")>0 THEN
    SELECT id INTO location_id FROM scc."ServiceLocation" WHERE "providerId"=pr AND status<>'RETIRED' ORDER BY id LIMIT 1 FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'provider location unavailable' USING ERRCODE='22023';END IF;
    FOR proposal IN SELECT value FROM jsonb_array_elements(x."serviceProposals") LOOP
     performed:=(proposal->>'performedAt')::timestamptz;
     -- Ambiguous matching historical service is not silently duplicated or overwritten.
     IF EXISTS(SELECT 1 FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=v AND sr."periodId"=pid AND sr.status='ACTIVE' AND (sr."performedAt" AT TIME ZONE 'Asia/Bangkok')::date=(performed AT TIME ZONE 'Asia/Bangkok')::date AND lower(btrim(sr."workType"))=lower(btrim(proposal->>'workType'))) THEN RAISE EXCEPTION 'potential duplicate service; owner reconciliation required' USING ERRCODE='22023';END IF;
     service_id:=md5('a16:intake:service:'||iid::text||':'||(proposal->>'id'))::uuid;
     line_items:=CASE WHEN proposal->>'part' IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_build_object('id',md5('a16:intake:part:'||service_id::text)::uuid,'type','PART','description',proposal->>'part')) END;
     r:=scc.personal_services(p_subject,p_session,v,jsonb_build_object('action','record','requestId',service_id::text,'performedAt',proposal->>'performedAt','workType',proposal->>'workType','provider',sp_name,'lines',line_items,'tasks',CASE WHEN proposal->>'task' IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(proposal->>'task') END));
     IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical service admission' USING ERRCODE='22023';END IF;
     UPDATE scc."ServiceRecord" SET "providerLocationId"=location_id WHERE id=service_id AND "vehicleId"=v AND "periodId"=pid;
     INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_INTAKE_SERVICE_ADOPT','ServiceRecord',service_id::text,t,t,jsonb_build_object('intakeId',iid,'proposalId',proposal->>'id','providerId',pr,'sourceActorId',proposal->>'createdById','linkId',link_id));
    END LOOP;
   END IF;
   UPDATE scc."ProviderVehicleIntake" SET state='CLAIMED',"linkId"=link_id,"claimedAt"=t,"serviceProposals"='[]'::jsonb,"updatedAt"=t WHERE id=iid;
  EXCEPTION WHEN invalid_parameter_value OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','conflict'); END;
 END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_INTAKE_'||upper(act),'ProviderVehicleIntake',iid::text,t,t,jsonb_build_object('providerId',pr,'linkId',link_id));
 SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid;
 RETURN jsonb_build_object('status','ready','id',iid,'state',x.state,'vehicleId',CASE WHEN act='claim' THEN v END);
END $intake$;
CREATE OR REPLACE FUNCTION scc.a16_partner_workspace(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pr uuid; g uuid; n text; act text; t timestamptz; a jsonb; cursor_id uuid; next_id uuid; records_out jsonb; query_text text; group_text text; due_filter text; state_filter text; due_type text; today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; lid uuid; provider_kind scc."ServiceProviderKind";
pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('register','workspaces','portfolio','group') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'register' THEN ARRAY['action','providerId','name','providerKind'] WHEN 'portfolio' THEN ARRAY['action','providerId','after','query','group','due','dueType','state','linkId'] WHEN 'group' THEN ARRAY['action','providerId','linkId','group'] ELSE ARRAY['action'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF act='workspaces' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',sp.id,'name',sp.name,'verification',sp."verificationStatus",'providerKind',sp."providerKind") ORDER BY sp.name,sp.id),'[]'::jsonb) INTO a
  FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
  WHERE sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  RETURN jsonb_build_object('status','ready','workspaces',a);
 END IF;
 IF coalesce(p->>'providerId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
 pr:=(p->>'providerId')::uuid;
 IF act='register' THEN
  IF jsonb_typeof(p->'name') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p ? 'providerKind' THEN
   IF jsonb_typeof(p->'providerKind') IS DISTINCT FROM 'string' OR p->>'providerKind' NOT IN ('INSPECTION_STATION','INSURANCE_OFFICE','REPAIR_SHOP','SERVICE_CENTER','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   provider_kind:=(p->>'providerKind')::scc."ServiceProviderKind";
  END IF;
  n:=btrim(p->>'name');
  IF length(n)<1 OR length(n)>120 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  SELECT ga.id INTO g FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE sp.id=pr AND sp.name=n AND (provider_kind IS NULL OR sp."providerKind"=provider_kind) AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  IF FOUND THEN RETURN jsonb_build_object('status','ready','providerId',pr); END IF;
  IF EXISTS(SELECT 1 FROM scc."ServiceProvider" WHERE id=pr) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  t:=date_trunc('milliseconds',clock_timestamp());g:=gen_random_uuid();
  INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION',n,u,t);
  INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
  INSERT INTO scc."ServiceProvider"(id,name,"organizationGarageId","updatedAt","providerKind") VALUES(pr,n,g,t,provider_kind);
  INSERT INTO scc."ServiceLocation"(id,"providerId",name,"updatedAt") VALUES(gen_random_uuid(),pr,n,t);
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'A16_REGISTER','ServiceProvider',pr::text,t,t);
  RETURN jsonb_build_object('status','ready','providerId',pr);
 END IF;
 SELECT ga.id INTO g FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,ga,gm;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='group' THEN
  IF coalesce(p->>'linkId','')!~*pat OR NOT(p ? 'group') OR jsonb_typeof(p->'group') NOT IN ('string','null') OR length(p->>'group')>120 OR p->>'group'~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  lid:=(p->>'linkId')::uuid;
  UPDATE scc."ProviderVehicleLink" l SET "customerGroup"=nullif(btrim(p->>'group'),''),"updatedAt"=clock_timestamp()
  WHERE l.id=lid AND l."providerId"=pr AND l.status='ACTIVE' AND EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL JOIN scc."Garage" ga ON ga.id=v."garageId" JOIN scc."AppUser" au ON au.id=ga."createdById" AND au.status='ACTIVE' WHERE v.id=l."vehicleId" AND op.id=l."periodId" AND v.status='ACTIVE' AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById"));
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  RETURN jsonb_build_object('status','ready','id',lid);
 END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('query','group','due','dueType','state') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120 OR j.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 query_text:=nullif(lower(btrim(p->>'query')),'');group_text:=nullif(btrim(p->>'group'),'');due_filter:=coalesce(p->>'due','ALL');state_filter:=coalesce(p->>'state','ALL');due_type:=coalesce(p->>'dueType','ALL');
 IF due_filter NOT IN ('ALL','OVERDUE','DUE7','DUE15','DUE30','DUE60','DUE90','UNKNOWN') OR state_filter NOT IN ('ALL','ACTIVE','PENDING') OR due_type NOT IN ('ALL','ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF p ? 'linkId' AND coalesce(p->>'linkId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF p->>'after' IS NOT NULL THEN
  IF p->>'after' !~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;cursor_id:=(p->>'after')::uuid;
 END IF;
 -- Pagination by the relationship ID, not a copy of the vehicle table. No pending vehicle facts.
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.id),'[]'::jsonb),(array_agg(q.id ORDER BY q.id DESC))[1] INTO records_out,next_id
 FROM (
 SELECT l.id,jsonb_build_object('id',l.id,'state',l.status,'categories',l."readCategories",'writeCategories',l."writeCategories",'customerGroup',l."customerGroup",'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END ELSE NULL END,
 'vehicleId',CASE WHEN l.status='ACTIVE' THEN v.id END,
 'basic',CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN jsonb_build_object('make',coalesce(mk.name,v."enteredMake"),'model',coalesce(md.name,v."enteredModel"),'year',v."modelYear",'nickname',v.nickname,'ownerName',CASE WHEN og.kind='ORGANIZATION' THEN (SELECT f."displayName" FROM scc."FleetOrganization" f WHERE f."garageId"=og.id) ELSE NULL END) END,
 'compliance',CASE WHEN l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'type',e.type,'expiresOn',e."expiresOn",'own',e."providerLinkId"=l.id) ORDER BY e.type),'[]'::jsonb) FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) END,
 'serviceHistory',CASE WHEN l.status='ACTIVE' AND 'SERVICE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',sr.id,'performedAt',sr."performedAt",'workType',sr."workType",'parts',(SELECT coalesce(jsonb_agg(jsonb_build_object('description',sl.description,'quantity',sl.quantity::text,'brand',sl."brandSnapshot") ORDER BY sl.id),'[]'::jsonb) FROM scc."ServiceLine" sl WHERE sl."serviceRecordId"=sr.id AND sl."lineType"='PART')) ORDER BY sr."performedAt" DESC,sr.id),'[]'::jsonb) FROM (SELECT * FROM scc."ServiceRecord" s WHERE s."vehicleId"=v.id AND s."periodId"=op.id AND s.status='ACTIVE' ORDER BY s."performedAt" DESC,s.id LIMIT 10) sr) END,
 'lastService',CASE WHEN l.status='ACTIVE' AND 'SERVICE'=ANY(l."readCategories") THEN (SELECT sr."performedAt" FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=v.id AND sr."periodId"=op.id AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id LIMIT 1) END,
 'lastFuel',CASE WHEN l.status='ACTIVE' AND 'FUEL'=ANY(l."readCategories") THEN (SELECT jsonb_build_object('litres',fr.litres::text,'occurredAt',ex."occurredAt") FROM scc."FuelRecord" fr JOIN scc."Expense" ex ON ex.id=fr."expenseId" AND ex."vehicleId"=v.id AND ex."periodId"=op.id AND ex.status='ACTIVE' WHERE fr."vehicleId"=v.id AND fr."periodId"=op.id ORDER BY ex."occurredAt" DESC,ex.id LIMIT 1) END,
 'odometer',CASE WHEN l.status='ACTIVE' AND 'ODOMETER'=ANY(l."readCategories") THEN (SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o."vehicleId"=v.id AND o."periodId"=op.id AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" n WHERE n."correctionOfId"=o.id) ORDER BY o."occurredAt" DESC,o.id LIMIT 1) END) item
 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" v ON v.id=l."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE'
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 WHERE l."providerId"=pr AND (p->>'linkId' IS NULL OR l.id=(p->>'linkId')::uuid) AND (cursor_id IS NULL OR l.id>cursor_id) AND (l.status='ACTIVE' OR (l.status='PENDING' AND l."expiresAt">clock_timestamp()))
 AND (state_filter='ALL' OR l.status::text=state_filter)
 AND (group_text IS NULL OR l."customerGroup"=group_text)
 AND (query_text IS NULL OR strpos(lower(coalesce(l."customerGroup",'')),query_text)>0 OR (l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") AND strpos(lower(concat_ws(' ',v.nickname,coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text,CASE WHEN og.kind='ORGANIZATION' THEN (SELECT f."displayName" FROM scc."FleetOrganization" f WHERE f."garageId"=og.id) ELSE NULL END)),query_text)>0))
 AND (due_filter='ALL' OR (l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") AND (
  (due_filter IN ('OVERDUE','DUE7','DUE15','DUE30','DUE60','DUE90') AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND (due_type='ALL' OR e.type::text=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE') AND (CASE WHEN due_filter='OVERDUE' THEN e."expiresOn"<today ELSE e."expiresOn" BETWEEN today AND today+substring(due_filter from 4)::int END)))
  OR (due_filter='UNKNOWN' AND EXISTS(SELECT 1 FROM unnest(ARRAY['ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION']) dt WHERE (due_type='ALL' OR dt=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type::text=dt AND e."expiresOn" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE'))))
 )))
 ORDER BY l.id LIMIT 100 FOR SHARE OF l,v,op,og,ou
 ) q;
 RETURN jsonb_build_object('status','ready','links',records_out,'next',CASE WHEN jsonb_array_length(records_out)=100 THEN next_id END);
END $fn$;
CREATE FUNCTION scc.provider_customer_rows(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $rows$
DECLARE u uuid; pr uuid; d text; q text; today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; horizon integer; after_date date; after_key text; result jsonb; cursor_out jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' OR p->>'action' IS DISTINCT FROM 'customerRows' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','providerId','due','query','after')) THEN RETURN '{"status":"invalid"}'; END IF;
 IF coalesce(p->>'providerId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN '{"status":"invalid"}'; END IF;
 pr:=(p->>'providerId')::uuid;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) e WHERE e.key IN ('due','query') AND (jsonb_typeof(e.value)<>'string' OR length(e.value#>>'{}')>120 OR e.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN '{"status":"invalid"}'; END IF;
 d:=coalesce(p->>'due','DUE90');q:=nullif(lower(btrim(p->>'query')),'');
 IF d NOT IN ('ALL','OVERDUE','DUE7','DUE15','DUE30','DUE60','DUE90') THEN RETURN '{"status":"invalid"}'; END IF;
 IF d LIKE 'DUE%' THEN horizon:=substring(d from 4)::int; END IF;
 IF p->'after' IS NOT NULL AND p->'after'<>'null'::jsonb THEN
  IF jsonb_typeof(p->'after')<>'object' OR coalesce(p->'after'->>'key','') !~ '^[LI]:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR coalesce(p->'after'->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RETURN '{"status":"invalid"}'; END IF;
  BEGIN after_date:=(p->'after'->>'date')::date;after_key:=p->'after'->>'key'; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN '{"status":"invalid"}'; END;
 END IF;
 PERFORM 1 FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' AND g."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,g,gm;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 WITH base AS (
 SELECT 'L:'||l.id::text AS key,l.id AS id,'LINK'::text AS kind,l.status::text AS state,
 CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),'')) END AS vehicle_name,
 CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN CASE WHEN og.kind='ORGANIZATION' THEN f."displayName" ELSE NULL END END AS owner_name,
 l."customerGroup" AS customer_group, exp.tax,exp.compulsory,exp.insurance
 FROM scc."ProviderVehicleLink" l
 JOIN scc."Vehicle" v ON v.id=l."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE'
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=og.id
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 LEFT JOIN LATERAL (
 SELECT min(e."expiresOn") FILTER(WHERE e.type='ROAD_TAX') AS tax,min(e."expiresOn") FILTER(WHERE e.type='COMPULSORY_INSURANCE') AS compulsory,min(e."expiresOn") FILTER(WHERE e.type='VOLUNTARY_INSURANCE') AS insurance
 FROM scc."VehicleDocumentExpiry" e WHERE l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") AND e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE'
 AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')
 ) exp ON true
 WHERE l."providerId"=pr AND (l.status='ACTIVE' OR (l.status='PENDING' AND l."expiresAt">clock_timestamp()))
 UNION ALL
 SELECT 'I:'||i.id::text,i.id,'INTAKE',CASE WHEN i.state='INVITED' AND i."expiresAt"<=clock_timestamp() THEN 'EXPIRED' ELSE i.state::text END,
 coalesce(i."vehicleName",nullif(concat_ws(' ',i.make,i.model,i."modelYear"::text),'')),i."ownerName",i."customerGroup",i."taxExpiresOn",i."compulsoryExpiresOn",i."insuranceExpiresOn"
 FROM scc."ProviderVehicleIntake" i WHERE i."providerId"=pr AND i.state IN ('DRAFT','INVITED')
 ), filtered AS (
 SELECT *,coalesce(least(tax,compulsory,insurance),'9999-12-31'::date) AS sort_date FROM base
 WHERE (q IS NULL OR strpos(lower(concat_ws(' ',vehicle_name,owner_name,customer_group)),q)>0)
 AND (d='ALL' OR (d='OVERDUE' AND (tax<today OR compulsory<today OR insurance<today))
 OR (horizon IS NOT NULL AND (tax BETWEEN today AND today+horizon OR compulsory BETWEEN today AND today+horizon OR insurance BETWEEN today AND today+horizon)))
 ), page AS (
 SELECT * FROM filtered WHERE after_key IS NULL OR (sort_date,key)>(after_date,after_key) ORDER BY sort_date,key LIMIT 101
 ), visible AS (SELECT * FROM page ORDER BY sort_date,key LIMIT 100)
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',key,'id',id,'kind',kind,'state',state,'vehicleName',vehicle_name,'ownerName',coalesce(owner_name,customer_group),'tax',tax,'compulsory',compulsory,'insurance',insurance) ORDER BY sort_date,key),'[]'::jsonb),
 CASE WHEN (SELECT count(*) FROM page)>100 THEN (SELECT jsonb_build_object('date',sort_date,'key',key) FROM visible ORDER BY sort_date DESC,key DESC LIMIT 1) END INTO result,cursor_out FROM visible;
 RETURN jsonb_build_object('status','ready','rows',result,'next',cursor_out,'today',today);
END $rows$;
REVOKE ALL ON FUNCTION scc.provider_customer_rows(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.provider_customer_rows(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
