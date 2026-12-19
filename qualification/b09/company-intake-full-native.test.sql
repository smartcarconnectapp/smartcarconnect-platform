BEGIN;
DO $test$
DECLARE
 own_subject uuid:=gen_random_uuid(); own_session uuid:=gen_random_uuid();
 provider_subject uuid:=gen_random_uuid(); provider_session uuid:=gen_random_uuid();
 outside_subject uuid:=gen_random_uuid(); outside_session uuid:=gen_random_uuid();
 company uuid:=gen_random_uuid(); other_company uuid:=gen_random_uuid(); car uuid:=gen_random_uuid();
 provider uuid:=gen_random_uuid(); intake uuid:=gen_random_uuid(); service_proposal uuid:=gen_random_uuid();
 control_car uuid:=gen_random_uuid(); private_car uuid:=gen_random_uuid(); company_garage uuid; period uuid; allowed_user uuid; historical_intake uuid:=gen_random_uuid(); historical_proposal uuid:=gen_random_uuid();
 payload jsonb; result jsonb; link uuid; vehicles_before bigint;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet
   THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES (own_subject),(provider_subject),(outside_subject);
 INSERT INTO auth.sessions(id,user_id) VALUES
  (own_session,own_subject),(provider_session,provider_subject),(outside_session,outside_subject);
 allowed_user:=(scc.identity_admit(own_subject,own_session)->>'accountId')::uuid;
 IF allowed_user IS NULL OR scc.identity_admit(provider_subject,provider_session)->>'status' IS DISTINCT FROM 'active'
   OR scc.identity_admit(outside_subject,outside_session)->>'status' IS DISTINCT FROM 'active'
   THEN RAISE EXCEPTION 'account admission'; END IF;
 result:=scc.a17_fleet(own_subject,own_session,jsonb_build_object('action','register','organizationId',company,'name','SCC20Y owner fixture'));
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company setup: %',result->>'status'; END IF;
 result:=scc.a17_fleet(outside_subject,outside_session,jsonb_build_object('action','register','organizationId',other_company,'name','SCC20Y outside fixture'));
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'outside company setup'; END IF;
 result:=scc.a17_fleet(own_subject,own_session,jsonb_build_object('action','addVehicle','organizationId',company,'vehicleId',car,'make','Mitsubishi','model','Tritron fixture'));
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'existing car setup'; END IF;
 result:=scc.a17_fleet(outside_subject,outside_session,jsonb_build_object('action','addVehicle','organizationId',other_company,'vehicleId',control_car,'make','Fixture','model','Outside'));
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'foreign car setup'; END IF;
 result:=scc.personal_garage(own_subject,own_session,'create',private_car,'{"make":"SCC20Y","model":"private control"}');
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'private car setup'; END IF;
 SELECT g."garageId" INTO company_garage FROM scc."FleetOrganization" g WHERE g.id=company;
 SELECT p.id INTO period FROM scc."VehicleOwnershipPeriod" p WHERE p."vehicleId"=car AND p."garageId"=company_garage AND p."endedAt" IS NULL;
 IF period IS NULL THEN RAISE EXCEPTION 'current company ownership period absent'; END IF;
 SELECT count(*) INTO vehicles_before FROM scc."Vehicle";
 IF scc.a16_partner_workspace(provider_subject,provider_session,jsonb_build_object('action','register','providerId',provider,'name','SCC20Y provider fixture'))->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'provider setup'; END IF;
 payload:=jsonb_build_object('action','draft','providerId',provider,'intakeId',intake,'make','Mitsubishi','model','SCC20Y intake','customerGroup','SCC20Y Owner','insuranceExpiresOn','2027-04-01');
 IF scc.a16_intake(provider_subject,provider_session,payload)->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'draft'; END IF;
 payload:=jsonb_build_object('action','addService','intakeId',intake,'proposalId',service_proposal,'performedAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','SCC20Y canonical company service','part','Fixture filter','task','ENGINE_OIL');
 IF scc.a16_intake(provider_subject,provider_session,payload)->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'service proposal'; END IF;
 payload:=jsonb_build_object('action','invite','intakeId',intake,'recipientCode',allowed_user);
 IF scc.a16_intake(provider_subject,provider_session,payload)->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'named invitation'; END IF;
 result:=scc.a16_intake(own_subject,own_session,'{"action":"inbox"}');
 IF jsonb_array_length(result->'companyVehicles') IS DISTINCT FROM 1
  OR result#>>'{companyVehicles,0,id}' IS DISTINCT FROM car::text OR result#>>'{companyVehicles,0,periodId}' IS DISTINCT FROM period::text
  THEN RAISE EXCEPTION 'owner inbox did not expose exact canonical car'; END IF;
 IF jsonb_array_length(scc.a16_intake(outside_subject,outside_session,'{"action":"inbox"}')->'intakes') IS DISTINCT FROM 0
  THEN RAISE EXCEPTION 'invitation crossed user'; END IF;
 payload:=jsonb_build_object('action','claim','intakeId',intake,'newVehicle',false,'vehicleId',car,'companyId',company,'periodId',period,
   'importDates',true,'importServices',true,'categories','["BASIC","SERVICE","COMPLIANCE"]'::jsonb);
 IF scc.a16_intake(outside_subject,outside_session,payload)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'non-recipient accepted'; END IF;
 IF scc.a16_intake(own_subject,own_session,jsonb_set(payload,'{periodId}',to_jsonb(gen_random_uuid())))->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'stale ownership accepted'; END IF;
 IF scc.a16_intake(own_subject,own_session,jsonb_set(payload,'{vehicleId}',to_jsonb(control_car)))->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'other company vehicle accepted'; END IF;
 IF scc.a16_intake(own_subject,own_session,jsonb_set(payload,'{vehicleId}',to_jsonb(private_car)))->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'private vehicle accepted as company'; END IF;
 IF scc.a16_intake(own_subject,own_session,jsonb_set(payload,'{categories}','["FUEL"]'))->>'status' IS DISTINCT FROM 'invalid'
  THEN RAISE EXCEPTION 'fuel scope widened'; END IF;
 result:=scc.a16_intake(own_subject,own_session,payload);
 IF result->>'state' IS DISTINCT FROM 'CLAIMED' OR result->>'vehicleId' IS DISTINCT FROM car::text
  THEN RAISE EXCEPTION 'company claim/canonical writer failed: %',result; END IF;
 IF scc.a16_intake(own_subject,own_session,payload)->>'vehicleId' IS DISTINCT FROM car::text
  THEN RAISE EXCEPTION 'claim replay did not preserve exact car'; END IF;
 SELECT i."linkId" INTO link FROM scc."ProviderVehicleIntake" i WHERE i.id=intake AND i.state='CLAIMED';
 IF NOT EXISTS(SELECT FROM scc."ProviderVehicleLink" WHERE id=link AND "vehicleId"=car AND "periodId"=period
  AND "providerId"=provider AND status='ACTIVE' AND NOT ('FUEL'=ANY("readCategories")))
  THEN RAISE EXCEPTION 'link not bound correctly'; END IF;
 IF (SELECT count(*) FROM scc."Vehicle")<>vehicles_before OR EXISTS(SELECT FROM scc."Vehicle" WHERE id=intake)
  THEN RAISE EXCEPTION 'new or duplicate vehicle'; END IF;
 IF (SELECT count(*) FROM scc."ServiceRecord" WHERE "vehicleId"=car AND "periodId"=period AND "workType"='SCC20Y canonical company service')<>1
   OR (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=car AND "periodId"=period AND "providerLinkId"=link)<>1
   THEN RAISE EXCEPTION 'actual canonical writers did not preserve vehicle/period or replay duplicated facts'; END IF;
 IF NOT EXISTS(SELECT FROM scc."AuditEvent" WHERE action='A16_INTAKE_SERVICE_ADOPT'
   AND "safeMetadata"->>'intakeId'=intake::text AND "safeMetadata"->>'proposalId'=service_proposal::text)
  THEN RAISE EXCEPTION 'actual service writer lost audit provenance'; END IF;
 -- Earlier history stays outside the verified active company period. A failed
 -- import must not consume the pending invitation, stage dates, or replace an existing link.
 IF scc.a16_intake(provider_subject,provider_session,jsonb_build_object('action','draft','providerId',provider,'intakeId',historical_intake,'make','Mitsubishi','model','SCC20Y older evidence','taxExpiresOn','2028-02-01'))->>'state' IS DISTINCT FROM 'DRAFT'
  OR scc.a16_intake(provider_subject,provider_session,jsonb_build_object('action','addService','intakeId',historical_intake,'proposalId',historical_proposal,'performedAt','2025-02-01T00:00:00Z','workType','SCC20Y pre-period service'))->>'state' IS DISTINCT FROM 'DRAFT'
  OR scc.a16_intake(provider_subject,provider_session,jsonb_build_object('action','invite','intakeId',historical_intake,'recipientCode',allowed_user))->>'state' IS DISTINCT FROM 'INVITED'
  THEN RAISE EXCEPTION 'historical-staging fixture'; END IF;
 payload:=jsonb_set(payload,'{intakeId}',to_jsonb(historical_intake));
 IF scc.a16_intake(own_subject,own_session,payload)->>'status' IS DISTINCT FROM 'conflict'
  OR NOT EXISTS(SELECT FROM scc."ProviderVehicleIntake" WHERE id=historical_intake AND state='INVITED' AND jsonb_array_length("serviceProposals")=1)
  OR EXISTS(SELECT FROM scc."ServiceRecord" WHERE "vehicleId"=car AND "workType"='SCC20Y pre-period service')
  OR EXISTS(SELECT FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=car AND "periodId"=period AND type='ROAD_TAX')
  OR (SELECT count(*) FROM scc."ProviderVehicleLink" WHERE "vehicleId"=car AND "periodId"=period AND "providerId"=provider AND status='ACTIVE')<>1
  THEN RAISE EXCEPTION 'pre-period conflict not atomic'; END IF;
 RAISE NOTICE 'SCC20Y_PRE_PERIOD_HISTORY_REJECTED_WITHOUT_PARTIAL_WRITE';
 IF NOT has_function_privilege('scc_app_login','scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)','execute')
  OR has_function_privilege('authenticated','scc.a16_intake(uuid,uuid,jsonb)','execute')
  OR has_table_privilege('scc_app_login','scc.b09_personal_drive_invitation','select')
  OR EXISTS(SELECT FROM scc."TelemetryObservation") OR EXISTS(SELECT FROM scc."MobileTrackingSession")
  THEN RAISE EXCEPTION 'ACL or telemetry regression'; END IF;
 RAISE NOTICE 'SCC20Y_COMPANY_EXISTING_CAR_CANONICAL_DATE_SERVICE_AUDIT_AND_REPLAY_PASS';
END $test$;
ROLLBACK;
