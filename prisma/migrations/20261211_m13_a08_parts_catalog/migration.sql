-- A08 minimal match contract. No products, parts, seller or offer seed.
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
CREATE FUNCTION scc.personal_product_matches(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid;pid uuid;vid uuid;yr int;known boolean:=false;cat text;today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;matches jsonb:='[]';reqs jsonb:='[]';truncated boolean:=false;fluid boolean;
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
 IF jsonb_typeof(p_payload->'category') IS DISTINCT FROM 'string' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>'category') THEN RETURN jsonb_build_object('status','invalid');END IF;
 cat:=p_payload->>'category';
 IF cat NOT IN ('ENGINE_OIL','OIL_FILTER','DRAIN_WASHER','AIR_FILTER','CABIN_FILTER','FUEL_FILTER','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','COOLANT','BATTERY','WIPER','BRAKE_PAD') THEN RETURN jsonb_build_object('status','invalid');END IF;
 fluid:=cat IN ('ENGINE_OIL','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','COOLANT');
 SELECT EXISTS(SELECT 1 FROM scc."VehicleVariant" v JOIN scc."VehicleModel" m ON m.id=v."modelId" AND m.status='ACTIVE' JOIN scc."VehicleMake" a ON a.id=m."makeId" AND a.status='ACTIVE' JOIN scc."Engine" en ON en.id=v."engineId" AND en."makeId"=a.id JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" JOIN scc."Vehicle" owned ON owned.id=p_vehicle AND owned."modelId"=m.id AND owned."makeId"=a.id
 WHERE v.id=vid AND v.status='ACTIVE' AND upper(v.market) IN ('TH','THAILAND') AND yr BETWEEN v."yearFrom" AND v."yearTo" AND length(btrim(en.code))>0 AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0
 AND (nullif(btrim(owned."enteredEngine"),'') IS NULL OR lower(btrim(owned."enteredEngine"))=lower(btrim(en.code)))
 AND (nullif(btrim(owned."enteredTransmission"),'') IS NULL OR lower(btrim(owned."enteredTransmission"))=lower(btrim(v.transmission)))
 AND (nullif(btrim(owned."enteredDrivetrain"),'') IS NULL OR lower(btrim(owned."enteredDrivetrain"))=lower(btrim(v.drivetrain)))
 AND (nullif(btrim(owned."enteredVariant"),'') IS NULL OR lower(btrim(owned."enteredVariant"))=lower(btrim(v.code)))) INTO known;
 IF known THEN
  IF fluid THEN
   SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('specificationId',s.id,'fluidType',s."fluidType",'viscosity',s.viscosity,'standard',s.standard,'quantity',r.quantity::text,'unit',r.unit,'evidenceId',e.id)),'[]') INTO reqs
   FROM scc."LubricantRequirement" r JOIN scc."MaintenanceTask" t ON t.id=r."taskId" AND t.status='ACTIVE' JOIN scc."LubricantSpecification" s ON s.id=r."specificationId" JOIN scc."EvidenceSource" e ON e.id=r."evidenceId"
   WHERE r."variantId"=vid AND t.code=cat AND s."fluidType"=cat AND r."verificationStatus"='VERIFIED' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0 AND nullif(btrim(r.condition),'') IS NULL AND length(btrim(coalesce(s.standard,'')))>0
   AND NOT EXISTS(SELECT 1 FROM scc."LubricantRequirement" x JOIN scc."EvidenceSource" xe ON xe.id=x."evidenceId" WHERE x."variantId"=vid AND x."taskId"=r."taskId" AND (x."specificationId" IS DISTINCT FROM r."specificationId" OR x.quantity IS DISTINCT FROM r.quantity OR x.unit IS DISTINCT FROM r.unit OR x."verificationStatus"<>'VERIFIED' OR xe."reviewStatus"<>'VERIFIED' OR xe."observedAt">statement_timestamp() OR length(btrim(xe.reference))=0 OR nullif(btrim(x.condition),'') IS NOT NULL));
  END IF;
  WITH valid_fit AS (
   SELECT f."partId",f."evidenceId" FROM scc."PartCompatibility" f JOIN scc."EvidenceSource" e ON e.id=f."evidenceId"
   WHERE f."variantId"=vid AND f."verificationStatus"='VERIFIED' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp() AND length(btrim(e.reference))>0 AND f."verifiedAt"<=statement_timestamp() AND nullif(btrim(f.conditions),'') IS NULL AND (f."validFrom" IS NULL OR f."validFrom"<=today) AND (f."validTo" IS NULL OR f."validTo">=today)
  ), eligible AS (
   SELECT pr.id, jsonb_build_object('productId',pr.id,'partId',p.id,'productEvidenceId',pe.id,'fitmentEvidenceIds',(SELECT jsonb_agg(DISTINCT f."evidenceId") FROM valid_fit f WHERE f."partId"=p.id)) AS item
   FROM scc."Product" pr JOIN scc."Part" p ON p.id=pr."partId" AND p.status='ACTIVE' JOIN scc."Manufacturer" mf ON mf.id=p."manufacturerId" AND mf.status='ACTIVE' JOIN scc."PartCategory" c ON c.id=p."categoryId" JOIN scc."EvidenceSource" pe ON pe.id=pr."partEvidenceId"
   WHERE pr.status='ACTIVE' AND pr."partVerificationStatus"='VERIFIED' AND (pr."manufacturerId" IS NULL OR pr."manufacturerId"=p."manufacturerId") AND pe."reviewStatus"='VERIFIED' AND pe."observedAt"<=statement_timestamp() AND length(btrim(pe.reference))>0 AND c.code=cat
   AND EXISTS(SELECT 1 FROM valid_fit f WHERE f."partId"=p.id)
   AND NOT EXISTS(SELECT 1 FROM scc."PartCompatibility" f JOIN scc."EvidenceSource" e ON e.id=f."evidenceId" WHERE f."partId"=p.id AND f."variantId"=vid AND (f."validFrom" IS NULL OR f."validFrom"<=today) AND (f."validTo" IS NULL OR f."validTo">=today) AND (f."verificationStatus"<>'VERIFIED' OR e."reviewStatus"<>'VERIFIED' OR e."observedAt">statement_timestamp() OR length(btrim(e.reference))=0 OR f."verifiedAt" IS NULL OR f."verifiedAt">statement_timestamp() OR nullif(btrim(f.conditions),'') IS NOT NULL))
   AND (NOT fluid OR (jsonb_array_length(reqs)>0 AND EXISTS(SELECT 1 FROM jsonb_array_elements(reqs) rr JOIN scc."PartLubricantSpecification" ps ON ps."specificationId"=(rr->>'specificationId')::uuid JOIN scc."EvidenceSource" se ON se.id=ps."evidenceId" WHERE ps."partId"=p.id AND ps."verificationStatus"='VERIFIED' AND se."reviewStatus"='VERIFIED' AND se."observedAt"<=statement_timestamp() AND length(btrim(se.reference))>0 AND NOT EXISTS(SELECT 1 FROM scc."PartLubricantSpecification" x JOIN scc."EvidenceSource" xe ON xe.id=x."evidenceId" WHERE x."partId"=p.id AND x."specificationId"=ps."specificationId" AND (x."verificationStatus"<>'VERIFIED' OR xe."reviewStatus"<>'VERIFIED' OR xe."observedAt">statement_timestamp() OR length(btrim(xe.reference))=0)))))
   )
  )
  SELECT coalesce(jsonb_agg(item ORDER BY id) FILTER(WHERE n<=100),'[]'),count(*)>100 INTO matches,truncated FROM (SELECT id,item,row_number() OVER(ORDER BY id) n FROM eligible ORDER BY id LIMIT 101) x;
 END IF;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'category',cat,'variantKnown',known,'matches',matches,'requirements',reqs,'truncated',truncated);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_product_matches(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_product_matches(uuid,uuid,uuid,jsonb) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_product_matches(uuid,uuid,uuid,jsonb) TO scc_app_login;
