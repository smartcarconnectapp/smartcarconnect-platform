-- Additive A08 taxonomy and authenticated read projection. No approved fitment seed.
INSERT INTO scc."PartCategory"(id,code,name,"updatedAt") VALUES
 (gen_random_uuid(),'ENGINE_OIL','น้ำมันเครื่อง',statement_timestamp()),
 (gen_random_uuid(),'OIL_FILTER','ไส้กรองน้ำมันเครื่อง',statement_timestamp()),
 (gen_random_uuid(),'DRAIN_WASHER','แหวนรองน็อตถ่ายน้ำมันเครื่อง',statement_timestamp()),
 (gen_random_uuid(),'AIR_FILTER','ไส้กรองอากาศ',statement_timestamp()),
 (gen_random_uuid(),'CABIN_FILTER','ไส้กรองแอร์',statement_timestamp()),
 (gen_random_uuid(),'FUEL_FILTER','ไส้กรองน้ำมันเชื้อเพลิง',statement_timestamp()),
 (gen_random_uuid(),'TRANSMISSION_FLUID','น้ำมันเกียร์',statement_timestamp()),
 (gen_random_uuid(),'DIFFERENTIAL_FLUID','น้ำมันเฟืองท้าย',statement_timestamp()),
 (gen_random_uuid(),'COOLANT','น้ำยาหล่อเย็น',statement_timestamp()),
 (gen_random_uuid(),'BATTERY','แบตเตอรี่',statement_timestamp()),
 (gen_random_uuid(),'WIPER','ใบปัดน้ำฝน',statement_timestamp()),
 (gen_random_uuid(),'BRAKE_PAD','ผ้าเบรก',statement_timestamp())
ON CONFLICT(code) DO NOTHING;
CREATE FUNCTION scc.personal_parts(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid;pid uuid;vid uuid;yr int;known boolean:=false;cat text;q text;today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;cats jsonb;parts jsonb:='[]';reqs jsonb:='[]';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT opd.id,ve."variantId",ve."modelYear" INTO pid,vid,yr
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,ve,opd;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF p_payload->>'action' IS DISTINCT FROM 'list' OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key NOT IN ('action','category','query') OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>100 OR (j.value#>>'{}')~'[[:cntrl:]]') THEN RETURN jsonb_build_object('status','invalid');END IF;
 cat:=nullif(p_payload->>'category','');q:=lower(btrim(coalesce(p_payload->>'query','')));
 IF cat IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."PartCategory" WHERE code=cat) THEN RETURN jsonb_build_object('status','invalid');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',c.code,'name',c.name) ORDER BY array_position(ARRAY['ENGINE_OIL','OIL_FILTER','DRAIN_WASHER','AIR_FILTER','CABIN_FILTER','FUEL_FILTER','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','COOLANT','BATTERY','WIPER','BRAKE_PAD'],c.code) NULLS LAST,c.code),'[]') INTO cats FROM scc."PartCategory" c;
 SELECT EXISTS(SELECT 1 FROM scc."VehicleVariant" v JOIN scc."VehicleModel" m ON m.id=v."modelId" AND m.status='ACTIVE' JOIN scc."VehicleMake" a ON a.id=m."makeId" AND a.status='ACTIVE' JOIN scc."Engine" en ON en.id=v."engineId" AND en."makeId"=a.id JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" JOIN scc."Vehicle" owned ON owned.id=p_vehicle AND owned."modelId"=m.id AND owned."makeId"=a.id WHERE v.id=vid AND v.status='ACTIVE' AND upper(v.market) IN ('TH','THAILAND') AND yr BETWEEN v."yearFrom" AND v."yearTo" AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0) INTO known;
 IF known THEN
 WITH valid_fit AS (
 SELECT f.*,e.title,e.reference,e.version FROM scc."PartCompatibility" f JOIN scc."EvidenceSource" e ON e.id=f."evidenceId"
 WHERE f."variantId"=vid AND f."verificationStatus"='VERIFIED' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0 AND f."verifiedAt"<=statement_timestamp() AND nullif(btrim(f.conditions),'') IS NULL AND (f."validFrom" IS NULL OR f."validFrom"<=today) AND (f."validTo" IS NULL OR f."validTo">=today)
 ), valid_oem AS (
 SELECT o.*,om.name AS manufacturer,e.reference FROM scc."OEMReference" o JOIN scc."Manufacturer" om ON om.id=o."manufacturerId" AND om.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=o."evidenceId" WHERE o."verificationStatus"='VERIFIED' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0
 )
 SELECT coalesce(jsonb_agg(x.item),'[]') INTO parts FROM (
 SELECT jsonb_build_object('id',p.id,'code',p."partCode",'name',p.name,'manufacturer',mf.name,'category',c.code,'kind',p.kind,
 'evidence',(SELECT jsonb_agg(DISTINCT jsonb_build_object('title',f.title,'reference',f.reference,'version',f.version)) FROM valid_fit f WHERE f."partId"=p.id),
 'oemReferences',coalesce((SELECT jsonb_agg(jsonb_build_object('code',o.code,'manufacturer',o.manufacturer,'reference',o.reference)) FROM valid_oem o WHERE o."partId"=p.id),'[]'),
 'crossReferences',coalesce((SELECT jsonb_agg(jsonb_build_object('code',target."partCode",'manufacturer',tm.name,'relationType',cr."relationType",'reference',e.reference))
 FROM scc."PartCrossReference" cr JOIN scc."Part" target ON target.id=cr."toPartId" AND target.status='ACTIVE' JOIN scc."Manufacturer" tm ON tm.id=target."manufacturerId" AND tm.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=cr."evidenceId"
 WHERE cr."fromPartId"=p.id AND cr."verificationStatus"='VERIFIED' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0),'[]')) AS item
 FROM scc."Part" p JOIN scc."Manufacturer" mf ON mf.id=p."manufacturerId" AND mf.status='ACTIVE' JOIN scc."PartCategory" c ON c.id=p."categoryId"
 WHERE p.status='ACTIVE' AND (cat IS NULL OR c.code=cat) AND (q='' OR strpos(lower(p.name),q)>0 OR strpos(lower(mf.name),q)>0 OR strpos(lower(p."partCode"),q)>0 OR (regexp_replace(q,'[^a-z0-9]','','g')<>'' AND strpos(lower(p."normalizedCode"),regexp_replace(q,'[^a-z0-9]','','g'))>0) OR EXISTS(SELECT 1 FROM valid_oem o WHERE o."partId"=p.id AND strpos(lower(o.code),q)>0))
 AND EXISTS(SELECT 1 FROM valid_fit f WHERE f."partId"=p.id)
 AND NOT EXISTS(SELECT 1 FROM scc."PartCompatibility" f JOIN scc."EvidenceSource" e ON e.id=f."evidenceId" WHERE f."partId"=p.id AND f."variantId"=vid AND (f."validFrom" IS NULL OR f."validFrom"<=today) AND (f."validTo" IS NULL OR f."validTo">=today) AND (f."verificationStatus"<>'VERIFIED' OR e."reviewStatus"<>'VERIFIED' OR nullif(btrim(f.conditions),'') IS NOT NULL))
 ORDER BY mf.name,p."partCode",p.id LIMIT 100) x;
 SELECT coalesce(jsonb_agg(x.item),'[]') INTO reqs FROM (
 SELECT jsonb_build_object('id',r.id,'task',t.code,'taskName',t.name,'fluidType',s."fluidType",'viscosity',s.viscosity,'standard',s.standard,'quantity',r.quantity::text,'unit',r.unit,'reference',e.reference,'title',e.title) AS item
 FROM scc."LubricantRequirement" r JOIN scc."MaintenanceTask" t ON t.id=r."taskId" AND t.status='ACTIVE' JOIN scc."LubricantSpecification" s ON s.id=r."specificationId" JOIN scc."EvidenceSource" e ON e.id=r."evidenceId"
 WHERE r."variantId"=vid AND r."verificationStatus"='VERIFIED' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0 AND nullif(btrim(r.condition),'') IS NULL
 AND (cat IS NULL OR t.code=cat) AND (q='' OR strpos(lower(concat_ws(' ',t.name,s.code,s.standard,s.viscosity)),q)>0)
 AND NOT EXISTS(SELECT 1 FROM scc."LubricantRequirement" other WHERE other."variantId"=vid AND other."taskId"=r."taskId" AND other.id<>r.id AND (other."specificationId" IS DISTINCT FROM r."specificationId" OR other.quantity IS DISTINCT FROM r.quantity OR other.unit IS DISTINCT FROM r.unit OR other."verificationStatus"<>'VERIFIED' OR nullif(btrim(other.condition),'') IS NOT NULL))
 ORDER BY t.code,r.id LIMIT 100) x;
 END IF;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'variantKnown',known,'categories',cats,'parts',parts,'requirements',reqs);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_parts(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_parts(uuid,uuid,uuid,jsonb) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_parts(uuid,uuid,uuid,jsonb) TO scc_app_login;

-- Platform catalog staging is deliberately separate from personal garage ownership.
CREATE FUNCTION scc.catalog_parts_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $admin$
DECLARE u uuid;operator_id uuid;op text;row_data jsonb;part_row scc."Part"%ROWTYPE;part_id uuid;mf_id uuid;cat_id uuid;ev_id uuid;variant_id uuid;fit_id uuid;oem_mf_id uuid;cross_id uuid;mk text;norm text;req_id text;payload_hash text;prev_hash text;expected text;replayed boolean:=false;parts jsonb;cats jsonb;variants jsonb;cross_code text;
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT a.id,o.id INTO u,operator_id FROM scc."AppUser" a JOIN scc."PlatformOperator" o ON o."userId"=a.id
 WHERE a."authSubject"=p_subject AND a.status='ACTIVE' AND o."authorityKind"='OWNER' AND o.status='ACTIVE' AND o."activatedAt"<=statement_timestamp() AND o."revokedAt" IS NULL FOR UPDATE OF o FOR SHARE OF a;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid');END IF;
 op:=p_payload->>'action';
 IF op IS NULL OR op NOT IN ('list','stage') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action'] ELSE ARRAY['action','requestId','rows'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='stage' THEN
  IF jsonb_typeof(p_payload->'rows') IS DISTINCT FROM 'array' OR coalesce(p_payload->>'requestId','')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(p_payload->'rows') NOT BETWEEN 1 AND 25 THEN RETURN jsonb_build_object('status','invalid');END IF;
  req_id:=lower(p_payload->>'requestId');payload_hash:=encode(sha256(convert_to((p_payload->'rows')::text,'UTF8')),'hex');
  SELECT "safeMetadata"->>'digest' INTO prev_hash FROM scc."AuditEvent" WHERE "platformOperatorId"=operator_id AND action='A08_STAGE_PARTS' AND "requestId"=req_id;
  IF FOUND THEN IF prev_hash IS DISTINCT FROM payload_hash THEN RETURN jsonb_build_object('status','invalid');END IF;replayed:=true;
  ELSE
   BEGIN
    FOR row_data IN SELECT value FROM jsonb_array_elements(p_payload->'rows') LOOP
     IF jsonb_typeof(row_data)<>'object' OR EXISTS(SELECT 1 FROM jsonb_each(row_data) j WHERE j.key NOT IN ('manufacturerCode','manufacturerName','partCode','partName','category','kind','sourceTitle','sourceUrl','rightsNote','variantId','condition','oemManufacturerCode','oemManufacturerName','oemCode','crossPartId','expectedUpdatedAt') OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]') THEN RAISE EXCEPTION 'invalid row' USING ERRCODE='22023';END IF;
     mk:=upper(btrim(coalesce(row_data->>'manufacturerCode','')));norm:=regexp_replace(upper(btrim(coalesce(row_data->>'partCode',''))),'[^A-Z0-9]','','g');
     IF mk!~'^[A-Z0-9_]{1,40}$' OR length(norm) NOT BETWEEN 1 AND 80 OR length(btrim(coalesce(row_data->>'partCode',''))) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(row_data->>'manufacturerName',''))) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(row_data->>'partName',''))) NOT BETWEEN 1 AND 160 OR coalesce(row_data->>'kind','') NOT IN ('OEM','AFTERMARKET','UNKNOWN') OR length(btrim(coalesce(row_data->>'sourceTitle',''))) NOT BETWEEN 1 AND 160 OR coalesce(row_data->>'sourceUrl','')!~'^https://[^[:space:]]+$' OR length(btrim(coalesce(row_data->>'rightsNote','')))=0 THEN RAISE EXCEPTION 'invalid catalog fields' USING ERRCODE='22023';END IF;
     SELECT id INTO cat_id FROM scc."PartCategory" WHERE code=row_data->>'category';
     IF NOT FOUND THEN RAISE EXCEPTION 'unknown category' USING ERRCODE='22023';END IF;
     INSERT INTO scc."Manufacturer"(id,code,name,status,"updatedAt") VALUES(gen_random_uuid(),mk,btrim(row_data->>'manufacturerName'),'ACTIVE',statement_timestamp()) ON CONFLICT(code) DO NOTHING;
     SELECT id INTO mf_id FROM scc."Manufacturer" WHERE code=mk AND name=btrim(row_data->>'manufacturerName') AND status='ACTIVE';
     IF NOT FOUND THEN RAISE EXCEPTION 'manufacturer conflict' USING ERRCODE='22023';END IF;
     SELECT * INTO part_row FROM scc."Part" WHERE "manufacturerId"=mf_id AND "normalizedCode"=norm FOR UPDATE;
     IF FOUND THEN
      part_id:=part_row.id;
      IF part_row.status<>'DRAFT' THEN RAISE EXCEPTION 'reviewed part requires separate revision' USING ERRCODE='22023';END IF;
      IF part_row.name IS DISTINCT FROM btrim(row_data->>'partName') OR part_row."partCode" IS DISTINCT FROM btrim(row_data->>'partCode') OR part_row."categoryId" IS DISTINCT FROM cat_id OR part_row.kind::text IS DISTINCT FROM row_data->>'kind' THEN
       expected:=row_data->>'expectedUpdatedAt';
       IF expected IS NULL OR expected::timestamptz IS DISTINCT FROM part_row."updatedAt" THEN RAISE EXCEPTION 'stale draft' USING ERRCODE='22023';END IF;
       UPDATE scc."Part" SET name=btrim(row_data->>'partName'),"partCode"=btrim(row_data->>'partCode'),"categoryId"=cat_id,kind=(row_data->>'kind')::scc."PartKind","updatedAt"=statement_timestamp() WHERE id=part_id;
      END IF;
     ELSE
      part_id:=gen_random_uuid();
      INSERT INTO scc."Part"(id,"manufacturerId","categoryId","partCode","normalizedCode",name,kind,status,"updatedAt") VALUES(part_id,mf_id,cat_id,btrim(row_data->>'partCode'),norm,btrim(row_data->>'partName'),(row_data->>'kind')::scc."PartKind",'DRAFT',statement_timestamp());
     END IF;
     SELECT id INTO ev_id FROM scc."EvidenceSource" WHERE title=btrim(row_data->>'sourceTitle') AND reference=row_data->>'sourceUrl' AND "rightsNote"=btrim(row_data->>'rightsNote') AND "reviewStatus"='UNVERIFIED' ORDER BY id LIMIT 1;
     IF NOT FOUND THEN ev_id:=gen_random_uuid();INSERT INTO scc."EvidenceSource"(id,title,reference,"rightsNote","observedAt","reviewStatus","updatedAt") VALUES(ev_id,btrim(row_data->>'sourceTitle'),row_data->>'sourceUrl',btrim(row_data->>'rightsNote'),statement_timestamp(),'UNVERIFIED',statement_timestamp());END IF;
     IF NOT EXISTS(SELECT 1 FROM scc."CatalogReview" WHERE "partId"=part_id AND "evidenceId"=ev_id AND "targetDigest"=payload_hash AND state='PENDING') THEN
      INSERT INTO scc."CatalogReview"(id,"partId","evidenceId","reviewerId",state,"targetDigest",reason,"updatedAt") VALUES(gen_random_uuid(),part_id,ev_id,operator_id,'PENDING',payload_hash,'Owner catalog intake; evidence review pending',statement_timestamp());
     END IF;
     IF nullif(row_data->>'variantId','') IS NOT NULL THEN
      variant_id:=(row_data->>'variantId')::uuid;
      IF NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" WHERE id=variant_id AND status<>'RETIRED') THEN RAISE EXCEPTION 'unknown variant' USING ERRCODE='22023';END IF;
      INSERT INTO scc."PartCompatibility"(id,"partId","variantId","evidenceId",conditions,"verificationStatus","updatedAt") VALUES(gen_random_uuid(),part_id,variant_id,ev_id,nullif(btrim(row_data->>'condition'),''),'UNVERIFIED',statement_timestamp()) ON CONFLICT("partId","variantId","evidenceId") DO NOTHING;
      SELECT id INTO fit_id FROM scc."PartCompatibility" WHERE "partId"=part_id AND "variantId"=variant_id AND "evidenceId"=ev_id AND "verificationStatus"='UNVERIFIED' AND conditions IS NOT DISTINCT FROM nullif(btrim(row_data->>'condition'),'');
      IF NOT FOUND THEN RAISE EXCEPTION 'fitment evidence conflict' USING ERRCODE='22023';END IF;
      IF NOT EXISTS(SELECT 1 FROM scc."CatalogReview" WHERE "partCompatibilityId"=fit_id AND "evidenceId"=ev_id AND "targetDigest"=payload_hash AND state='PENDING') THEN
       INSERT INTO scc."CatalogReview"(id,"partCompatibilityId","evidenceId","reviewerId",state,"targetDigest",reason,"updatedAt") VALUES(gen_random_uuid(),fit_id,ev_id,operator_id,'PENDING',payload_hash,'Owner fitment intake; exact variant review pending',statement_timestamp());
      END IF;
     END IF;
     IF nullif(btrim(row_data->>'oemCode'),'') IS NOT NULL THEN
      mk:=upper(btrim(coalesce(row_data->>'oemManufacturerCode','')));
      IF mk!~'^[A-Z0-9_]{1,40}$' OR length(btrim(coalesce(row_data->>'oemManufacturerName',''))) NOT BETWEEN 1 AND 100 OR length(btrim(row_data->>'oemCode'))>100 THEN RAISE EXCEPTION 'invalid OEM' USING ERRCODE='22023';END IF;
      INSERT INTO scc."Manufacturer"(id,code,name,status,"updatedAt") VALUES(gen_random_uuid(),mk,btrim(row_data->>'oemManufacturerName'),'ACTIVE',statement_timestamp()) ON CONFLICT(code) DO NOTHING;
      SELECT id INTO oem_mf_id FROM scc."Manufacturer" WHERE code=mk AND name=btrim(row_data->>'oemManufacturerName') AND status='ACTIVE';
      IF NOT FOUND THEN RAISE EXCEPTION 'OEM manufacturer conflict' USING ERRCODE='22023';END IF;
      INSERT INTO scc."OEMReference"(id,"partId","manufacturerId",code,"evidenceId","verificationStatus","updatedAt") VALUES(gen_random_uuid(),part_id,oem_mf_id,btrim(row_data->>'oemCode'),ev_id,'UNVERIFIED',statement_timestamp()) ON CONFLICT("partId","manufacturerId",code) DO NOTHING;
      IF NOT EXISTS(SELECT 1 FROM scc."OEMReference" WHERE "partId"=part_id AND "manufacturerId"=oem_mf_id AND code=btrim(row_data->>'oemCode') AND "evidenceId"=ev_id AND "verificationStatus"='UNVERIFIED') THEN RAISE EXCEPTION 'OEM evidence conflict' USING ERRCODE='22023';END IF;
     END IF;
     IF nullif(row_data->>'crossPartId','') IS NOT NULL THEN
      cross_id:=(row_data->>'crossPartId')::uuid;
      IF cross_id=part_id OR NOT EXISTS(SELECT 1 FROM scc."Part" WHERE id=cross_id AND status<>'RETIRED') THEN RAISE EXCEPTION 'invalid cross reference' USING ERRCODE='22023';END IF;
      INSERT INTO scc."PartCrossReference"(id,"fromPartId","toPartId","relationType","evidenceId","verificationStatus","updatedAt") VALUES(gen_random_uuid(),part_id,cross_id,'CATALOG_REFERENCE',ev_id,'UNVERIFIED',statement_timestamp()) ON CONFLICT("fromPartId","toPartId","relationType","evidenceId") DO NOTHING;
     END IF;
    END LOOP;
    INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","occurredAt","requestId","safeMetadata","updatedAt") VALUES(gen_random_uuid(),u,operator_id,'A08_STAGE_PARTS','PART_CATALOG',statement_timestamp(),req_id,jsonb_build_object('digest',payload_hash,'rows',jsonb_array_length(p_payload->'rows')),statement_timestamp());
   EXCEPTION WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR check_violation OR foreign_key_violation OR unique_violation THEN RETURN jsonb_build_object('status','invalid');
   END;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(x.item),'[]') INTO parts FROM (SELECT jsonb_build_object('id',p.id,'partCode',p."partCode",'partName',p.name,'manufacturerCode',m.code,'manufacturerName',m.name,'category',c.code,'kind',p.kind,'status',p.status,'expectedUpdatedAt',p."updatedAt") AS item FROM scc."Part" p JOIN scc."Manufacturer" m ON m.id=p."manufacturerId" JOIN scc."PartCategory" c ON c.id=p."categoryId" ORDER BY p."updatedAt" DESC,p.id LIMIT 200) x;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]') INTO cats FROM scc."PartCategory";
 SELECT coalesce(jsonb_agg(x.item),'[]') INTO variants FROM (SELECT jsonb_build_object('id',v.id,'label',concat_ws(' · ',a.name,m.name,v.code,v.market,v."yearFrom",v."yearTo",e.code,v.transmission,v.drivetrain),'status',v.status) AS item FROM scc."VehicleVariant" v JOIN scc."VehicleModel" m ON m.id=v."modelId" JOIN scc."VehicleMake" a ON a.id=m."makeId" LEFT JOIN scc."Engine" e ON e.id=v."engineId" WHERE v.status<>'RETIRED' ORDER BY a.name,m.name,v.code LIMIT 200) x;
 RETURN jsonb_build_object('status','ready','parts',parts,'categories',cats,'variants',variants,'replayed',replayed);
END $admin$;
REVOKE ALL ON FUNCTION scc.catalog_parts_admin(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.catalog_parts_admin(uuid,uuid,jsonb) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.catalog_parts_admin(uuid,uuid,jsonb) TO scc_app_login;
