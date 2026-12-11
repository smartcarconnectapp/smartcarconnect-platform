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
 'oemReferences',coalesce((SELECT jsonb_agg(jsonb_build_object('code',o.code,'manufacturer',o.manufacturer,'reference',o.reference)) FROM valid_oem o WHERE o."partId"=p.id),'[]')) AS item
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
