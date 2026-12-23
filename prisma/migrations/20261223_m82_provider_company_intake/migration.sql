-- Claim on an existing owned company vehicle only, exact organization/period and owner membership; API feature gate preserved.
BEGIN;
CREATE OR REPLACE FUNCTION scc.a16_intake(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $intake$
DECLARE u uuid; pr uuid; iid uuid; target uuid; v uuid; pid uuid; owner_g uuid; partner uuid; x scc."ProviderVehicleIntake"%ROWTYPE; sp_name text; act text; t timestamptz; a jsonb; r jsonb; mk text; md text; yr int; grp text; insurance date; compulsory date; tax date; cats scc."ProviderReadCategory"[]; dr record; doc_id uuid; link_id uuid; import_dates boolean; provider_ok boolean; existing_link uuid; selected uuid; cursor_id uuid; proposal jsonb; proposal_id uuid; performed timestamptz; work_text text; part_text text; task_text text; line_items jsonb; import_services boolean; location_id uuid; service_id uuid; existing_state scc."MembershipStatus"; query_text text; vehicle_name text; owner_name text; company_id uuid; company_period uuid; company_choices jsonb; company_limited boolean;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('draft','list','inbox','invite','cancel','decline','claim','addService') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE act WHEN 'draft' THEN ARRAY['action','providerId','intakeId','make','model','modelYear','customerGroup','vehicleName','ownerName','insuranceExpiresOn','compulsoryExpiresOn','taxExpiresOn'] WHEN 'list' THEN ARRAY['action','providerId','after','query','intakeId'] WHEN 'addService' THEN ARRAY['action','intakeId','proposalId','performedAt','workType','part','task'] WHEN 'inbox' THEN ARRAY['action'] WHEN 'invite' THEN ARRAY['action','intakeId','recipientCode'] WHEN 'claim' THEN ARRAY['action','intakeId','vehicleId','newVehicle','importDates','categories','importServices','companyId','periodId'] ELSE ARRAY['action','intakeId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 t:=date_trunc('milliseconds',clock_timestamp());
 IF act='inbox' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'providerName',sp.name,'vehicleName',i."vehicleName",'ownerName',i."ownerName",'make',i.make,'model',i.model,'modelYear',i."modelYear",'insuranceExpiresOn',i."insuranceExpiresOn",'compulsoryExpiresOn',i."compulsoryExpiresOn",'taxExpiresOn',i."taxExpiresOn",'serviceProposals',i."serviceProposals",'expiresAt',i."expiresAt") ORDER BY i."createdAt" DESC,i.id),'[]'::jsonb) INTO a
  FROM (SELECT * FROM scc."ProviderVehicleIntake" WHERE "recipientId"=u AND state='INVITED' AND "expiresAt">t ORDER BY "createdAt" DESC,id LIMIT 201) i
  JOIN scc."ServiceProvider" sp ON sp.id=i."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  IF jsonb_array_length(a)>200 THEN RETURN jsonb_build_object('status','limit'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'companyId',c.org_id,'companyName',c.org_name,'periodId',c.pid) ORDER BY c.org_name,c.title,c.id),'[]'::jsonb) INTO company_choices FROM (SELECT v.id,coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'Vehicle') title,f.id org_id,f."displayName" org_name,op.id pid FROM scc."FleetOrganization" f JOIN scc."FleetMembership" fm ON fm."garageId"=f."garageId" AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL JOIN scc."Vehicle" v ON v."garageId"=f."garageId" AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=f."garageId" AND op."endedAt" IS NULL WHERE f.status='ACTIVE' ORDER BY f."displayName",title,v.id LIMIT 201) c;
  company_limited:=jsonb_array_length(company_choices)>200; IF company_limited THEN company_choices:=company_choices-200; END IF;
  RETURN jsonb_build_object('status','ready','intakes',a,'accountCode',u,'companyVehicles',company_choices,'companyVehiclesHasMore',company_limited);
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
  IF p ? 'companyId' OR p ? 'periodId' THEN
   IF p->>'newVehicle' IS DISTINCT FROM 'false' OR coalesce(p->>'companyId','')!~*pat OR coalesce(p->>'periodId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
   company_id:=(p->>'companyId')::uuid;company_period:=(p->>'periodId')::uuid;
  END IF;
  v:=CASE WHEN p->>'newVehicle'='true' THEN iid ELSE (p->>'vehicleId')::uuid END;
  IF company_id IS NOT NULL THEN
   PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."FleetMembership" fm ON fm."garageId"=f."garageId" AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL JOIN scc."Vehicle" vv ON vv."garageId"=f."garageId" AND vv.id=v AND vv.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v AND op.id=company_period AND op."garageId"=f."garageId" AND op."endedAt" IS NULL WHERE f.id=company_id AND f.status='ACTIVE' FOR UPDATE OF f, vv FOR SHARE OF fm, op;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF p ? 'importServices' AND jsonb_typeof(p->'importServices') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  import_dates:=(p->>'importDates')::boolean;import_services:=coalesce((p->>'importServices')::boolean,false);
  IF x.state='CLAIMED' THEN
   IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" vv ON vv.id=l."vehicleId" JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."endedAt" IS NULL JOIN scc."Garage" ga ON ga.id=vv."garageId" AND ((company_id IS NULL AND ga."createdById"=u AND ga.kind='PERSONAL') OR (company_id IS NOT NULL AND ga.kind='ORGANIZATION' AND op.id=company_period)) WHERE l.id=x."linkId" AND l."vehicleId"=v AND op."garageId"=ga.id AND vv.status='ACTIVE') THEN RETURN jsonb_build_object('status','ready','id',iid,'state','CLAIMED','vehicleId',v); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
  IF x.state<>'INVITED' OR x."expiresAt"<=t THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF NOT (p ? 'categories') OR jsonb_typeof(p->'categories')='null' THEN cats:=CASE WHEN company_id IS NULL THEN ARRAY['BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE']::scc."ProviderReadCategory"[] ELSE ARRAY['BASIC']::scc."ProviderReadCategory"[] END;
  ELSE
   IF jsonb_typeof(p->'categories')<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF jsonb_array_length(p->'categories')>5 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'categories') j WHERE j NOT IN ('BASIC','ODOMETER','SERVICE','FUEL','COMPLIANCE') OR j IS NULL) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   SELECT coalesce(array_agg(DISTINCT j::scc."ProviderReadCategory" ORDER BY j::scc."ProviderReadCategory"),ARRAY[]::scc."ProviderReadCategory"[]) INTO cats FROM jsonb_array_elements_text(p->'categories') j;
  END IF;
  IF company_id IS NOT NULL AND 'FUEL'=ANY(cats) THEN RETURN jsonb_build_object('status','invalid');END IF;
  BEGIN
   IF p->>'newVehicle'='true' THEN
    IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=v) THEN RAISE EXCEPTION 'duplicate id' USING ERRCODE='22023'; END IF;
    r:=scc.personal_garage(p_subject,p_session,'create',v,jsonb_strip_nulls(jsonb_build_object('nickname',x."vehicleName",'make',x.make,'model',x.model,'modelYear',x."modelYear")));
    IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle admission' USING ERRCODE='22023'; END IF;
   END IF;
   IF company_id IS NOT NULL THEN
    SELECT f."garageId",op.id INTO owner_g,pid FROM scc."FleetOrganization" f JOIN scc."Vehicle" vv ON vv."garageId"=f."garageId" AND vv.id=v AND vv.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v AND op.id=company_period AND op."garageId"=f."garageId" AND op."endedAt" IS NULL WHERE f.id=company_id AND f.status='ACTIVE';
   ELSE
   SELECT ga.id,op.id INTO owner_g,pid FROM scc."Vehicle" vv JOIN scc."Garage" ga ON ga.id=vv."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=u
   JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
   JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=vv.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
   WHERE vv.id=v AND vv.status='ACTIVE' FOR UPDATE OF vv FOR SHARE OF op,gm,ga;
   END IF;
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
COMMIT;
