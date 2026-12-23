BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000821'),('00000000-0000-4000-8000-000000000822'),('00000000-0000-4000-8000-000000000823');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000821','00000000-0000-4000-8000-000000000821'),('10000000-0000-4000-8000-000000000822','00000000-0000-4000-8000-000000000822'),('10000000-0000-4000-8000-000000000823','00000000-0000-4000-8000-000000000823');
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000821'; b uuid:='00000000-0000-4000-8000-000000000822'; z uuid:='00000000-0000-4000-8000-000000000823'; sa uuid:='10000000-0000-4000-8000-000000000821'; sb uuid:='10000000-0000-4000-8000-000000000822'; sz uuid:='10000000-0000-4000-8000-000000000823'; org uuid:='20000000-0000-4000-8000-000000000821'; pr uuid:='30000000-0000-4000-8000-000000000821'; i uuid:='40000000-0000-4000-8000-000000000821'; v uuid:='50000000-0000-4000-8000-000000000821'; au uuid; pid uuid; q jsonb; r jsonb; doc_date date:=(now() AT TIME ZONE 'Asia/Bangkok')::date+25;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid; PERFORM scc.identity_admit(b,sb);PERFORM scc.identity_admit(z,sz);
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','register','organizationId',org,'name','Company Fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fleet register';END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',v,'make','Fixture','nickname','Company existing'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'existing vehicle';END IF;
 SELECT id INTO pid FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=v AND "endedAt" IS NULL;
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Provider Fixture','providerKind','INSPECTION_STATION'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider register'; END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','draft','providerId',pr,'intakeId',i,'vehicleName','Provisional Company','ownerName','Company Fixture','taxExpiresOn',doc_date))->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'draft';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',i,'recipientCode',au))->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'invite';END IF;
 r:=scc.a16_intake(a,sa,'{"action":"inbox"}');IF r->'companyVehicles'->0->>'periodId' IS DISTINCT FROM pid::text THEN RAISE EXCEPTION 'company choice %',r;END IF;
 IF jsonb_array_length(scc.a16_intake(z,sz,'{"action":"inbox"}')->'companyVehicles')<>0 THEN RAISE EXCEPTION 'foreign company choice';END IF;
 q:=jsonb_build_object('action','claim','intakeId',i,'newVehicle',false,'vehicleId',v,'companyId',org,'periodId',pid,'importDates',true,'categories','["BASIC","COMPLIANCE"]'::jsonb);
 IF scc.a16_intake(z,sz,q)->>'status' IS DISTINCT FROM 'denied' OR scc.a16_intake(a,sa,q||jsonb_build_object('periodId',gen_random_uuid()))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'recipient/period fence';END IF;
 IF scc.a16_intake(a,sa,q||'{"categories":["BASIC","FUEL"]}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'company fuel gate';END IF;
 r:=scc.a16_intake(a,sa,q);IF r->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'company claim %',r;END IF;
 IF scc.a16_intake(a,sa,q)->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'replay';END IF;
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id=v AND nickname='Company existing')<>1 OR EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=i) THEN RAISE EXCEPTION 'canonical car overwritten';END IF;
 IF (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=v AND "periodId"=pid AND type='ROAD_TAX' AND "expiresOn"=doc_date)<>1 THEN RAISE EXCEPTION 'canonical expiry';END IF;
 r:=scc.provider_customer_rows(b,sb,jsonb_build_object('action','customerRows','providerId',pr,'due','ALL'));IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'ownerName' IS DISTINCT FROM 'Company Fixture' THEN RAISE EXCEPTION 'provider linked row %',r;END IF;
 RAISE NOTICE 'PASS M82 existing company claim, recipient/ownership period, replay, no duplicate, correct canonical expiry';
END $test$;
ROLLBACK;