BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000831'),('00000000-0000-4000-8000-000000000832'),('00000000-0000-4000-8000-000000000833');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000831','00000000-0000-4000-8000-000000000831'),('10000000-0000-4000-8000-000000000832','00000000-0000-4000-8000-000000000832'),('10000000-0000-4000-8000-000000000833','00000000-0000-4000-8000-000000000833');
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000831'; b uuid:='00000000-0000-4000-8000-000000000832'; z uuid:='00000000-0000-4000-8000-000000000833'; sa uuid:='10000000-0000-4000-8000-000000000831'; sb uuid:='10000000-0000-4000-8000-000000000832'; sz uuid:='10000000-0000-4000-8000-000000000833'; pr uuid:='20000000-0000-4000-8000-000000000831'; i uuid:='30000000-0000-4000-8000-000000000831'; au uuid; q jsonb; r jsonb; today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid; PERFORM scc.identity_admit(b,sb);PERFORM scc.identity_admit(z,sz);
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Station'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','draft','providerId',pr,'intakeId',i,'vehicleName','Nick 123 Province','model','Special model','ownerName','Actual Owner','customerGroup','Group A','taxExpiresOn',today-4))->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'draft';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','DUE90','query','Special model');
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>1 THEN RAISE EXCEPTION 'overdue/model omitted';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',i,'recipientCode',au))->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'invite';END IF;
 r:=jsonb_build_object('action','updateDates','intakeId',i,'taxExpiresOn',today+365);
 IF scc.a16_intake(z,sz,r)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign renewal';END IF;
 IF scc.a16_intake(b,sb,r)->>'state' IS DISTINCT FROM 'DRAFT' OR scc.a16_intake(b,sb,r)->>'state' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'renewal/replay';END IF;
 IF jsonb_array_length(scc.a16_intake(a,sa,'{"action":"inbox"}')->'intakes')<>0 OR jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>0 THEN RAISE EXCEPTION 'stale invitation or due';END IF;
 IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=i) OR (SELECT count(*) FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=i)<>0 THEN RAISE EXCEPTION 'provisional created canonical facts';END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','invite','intakeId',i,'recipientCode',au))->>'state' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'reinvite';END IF;
 IF scc.a16_intake(a,sa,jsonb_build_object('action','claim','intakeId',i,'newVehicle',true,'importDates',true,'categories','["BASIC","COMPLIANCE"]'::jsonb))->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'claim';END IF;
 r:=scc.provider_customer_rows(b,sb,q||'{"due":"ALL"}');
 IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'ownerName' IS DISTINCT FROM 'Actual Owner' THEN RAISE EXCEPTION 'linked owner label/group %',r;END IF;
 IF scc.a16_intake(b,sb,jsonb_build_object('action','updateDates','intakeId',i,'taxExpiresOn',today+2))->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'claimed intake mutation';END IF;
 RAISE NOTICE 'PASS M83 overdue visibility, long nickname/model search, provisional renewal, stale invite invalidated, canonical owner label';
END $test$;
ROLLBACK;