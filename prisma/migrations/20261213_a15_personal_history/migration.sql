-- A15 first owner-only lifecycle history slice; no live transfer or disclosure.
BEGIN;
CREATE FUNCTION scc.a15_personal_history(p_subject uuid,p_session uuid,p_period uuid,p_include_expenses boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; v uuid; periods jsonb; rows_out jsonb;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT ga.id INTO g FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL FOR SHARE OF ga,gm;
 IF NOT FOUND THEN
  IF p_period IS NULL AND NOT EXISTS(SELECT 1 FROM scc."Garage" WHERE kind='PERSONAL' AND "createdById"=u) THEN RETURN jsonb_build_object('status','ready','periods','[]'::jsonb); END IF;
  RETURN jsonb_build_object('status','denied');
 END IF;
 IF p_period IS NULL THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'vehicleId',p."vehicleId",'startedAt',p."startedAt",'endedAt',p."endedAt",'label',
   CASE WHEN p."endedAt" IS NULL AND ve."garageId"=g THEN coalesce(nullif(ve.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,ve."enteredMake"),coalesce(md.name,ve."enteredModel")),''),'รถของฉัน')
   ELSE 'รถที่สิ้นสุดการครอบครอง · '||right(p."vehicleId"::text,6) END) ORDER BY p."startedAt" DESC,p.id),'[]'::jsonb) INTO periods
  FROM (SELECT * FROM scc."VehicleOwnershipPeriod" WHERE "garageId"=g ORDER BY "startedAt" DESC,id LIMIT 1001) p
  JOIN scc."Vehicle" ve ON ve.id=p."vehicleId" LEFT JOIN scc."VehicleMake" mk ON mk.id=ve."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=ve."modelId";
  IF jsonb_array_length(periods)>1000 THEN RETURN jsonb_build_object('status','limit'); END IF;
  RETURN jsonb_build_object('status','ready','periods',periods);
 END IF;
 SELECT p."vehicleId" INTO v FROM scc."VehicleOwnershipPeriod" p WHERE p.id=p_period AND p."garageId"=g FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 -- Only explicitly scoped facts; no identifiers, actors, attachments, notes or transfer disclosure.
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',z.id,'kind',z.kind,'when',z.event_at,'detail',z.detail,'km',z.km,'amount',z.amount,'currency',z.currency,'superseded',z.superseded) ORDER BY z.event_at DESC,z.id),'[]'::jsonb) INTO rows_out
 FROM (
  SELECT * FROM (
   SELECT o.id,'odometer'::text AS kind,o."occurredAt" AS event_at,''::text AS detail,o."valueKm" AS km,NULL::text AS amount,NULL::text AS currency,
    EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."vehicleId"=v AND c."periodId"=p_period) AS superseded
   FROM scc."OdometerRecord" o WHERE o."vehicleId"=v AND o."periodId"=p_period
   UNION ALL
   SELECT s.id,'service',s."performedAt",s."workType",NULL::int,NULL::text,NULL::text,false FROM scc."ServiceRecord" s WHERE s."vehicleId"=v AND s."periodId"=p_period AND s.status='ACTIVE'
   UNION ALL
   SELECT e.id,'expense',e."occurredAt",c.name,NULL::int,e.amount::text,e.currency::text,false FROM scc."Expense" e JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
   WHERE p_include_expenses IS TRUE AND e."vehicleId"=v AND e."periodId"=p_period AND e.status='ACTIVE'
  ) facts ORDER BY event_at DESC,id LIMIT 3001
 ) z;
 IF jsonb_array_length(rows_out)>3000 THEN RETURN jsonb_build_object('status','limit'); END IF;
 RETURN jsonb_build_object('status','ready','periodId',p_period,'rows',rows_out);
END $fn$;
REVOKE ALL ON FUNCTION scc.a15_personal_history(uuid,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a15_personal_history(uuid,uuid,uuid,boolean) TO scc_app_login;
COMMIT;
