
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000371'),('00000000-0000-4000-8000-000000000372'),('00000000-0000-4000-8000-000000000373');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000371','00000000-0000-4000-8000-000000000371'),('10000000-0000-4000-8000-000000000372','00000000-0000-4000-8000-000000000372'),('10000000-0000-4000-8000-000000000373','00000000-0000-4000-8000-000000000373');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000371'; b uuid:='00000000-0000-4000-8000-000000000372'; z uuid:='00000000-0000-4000-8000-000000000373'; sa uuid:='10000000-0000-4000-8000-000000000371'; sb uuid:='10000000-0000-4000-8000-000000000372'; sz uuid:='10000000-0000-4000-8000-000000000373'; o uuid:='20000000-0000-4000-8000-000000000371'; v uuid:='30000000-0000-4000-8000-000000000371'; i uuid:='40000000-0000-4000-8000-000000000371'; ass uuid:='50000000-0000-4000-8000-000000000371'; code uuid; mid uuid; r jsonb; q jsonb; base jsonb;
BEGIN
 PERFORM scc.identity_admit(a,sa); code:=(scc.identity_admit(b,sb)->>'accountId')::uuid;PERFORM scc.identity_admit(z,sz);
 base:=jsonb_build_object('organizationId',o);
 IF scc.a17_fleet(a,sa,base||'{"action":"register","name":"Fleet fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company registration'; END IF;
 IF scc.a17_fleet(a,sa,base||'{"action":"register","name":"Fleet fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company retry'; END IF;
 q:=base||jsonb_build_object('action','addVehicle','vehicleId',v,'make','Fixture','model','Car');
 IF scc.a17_fleet(a,sa,q)->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(z,sz,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'canonical vehicle admission';END IF;
 r:=scc.a17_fleet(a,sa,base||jsonb_build_object('action','invite','recipientCode',code,'invitationId',i,'role','DRIVER'));
 mid:=(r->>'id')::uuid;
 IF r->>'status' IS DISTINCT FROM 'ready' OR mid IS NULL THEN RAISE EXCEPTION 'invite %',r;END IF;
 IF scc.a17_fleet(b,sb,base||'{"action":"vehicles"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'pending access';END IF;
 q:=base||jsonb_build_object('action','accept','invitationId',i);
 IF scc.a17_fleet(z,sz,q)->>'status' IS DISTINCT FROM 'denied' OR scc.a17_fleet(b,sb,q)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'targeted acceptance';END IF;
 IF jsonb_array_length(scc.a17_fleet(b,sb,base||'{"action":"vehicles"}')->'vehicles')<>0 THEN RAISE EXCEPTION 'unassigned driver';END IF;
 q:=base||jsonb_build_object('action','assign','membershipId',mid,'vehicleId',v,'assignmentId',ass);
 IF scc.a17_fleet(b,sb,q)->>'status' IS DISTINCT FROM 'denied' OR scc.a17_fleet(a,sa,q)->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(a,sa,q)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'assignment authority/replay';END IF;
 IF jsonb_array_length(scc.a17_fleet(b,sb,base||'{"action":"vehicles"}')->'vehicles')<>1 OR scc.a17_fleet(b,sb,base||'{"action":"members"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver projection';END IF;
 q:=jsonb_build_object('action','fuel','requestId','60000000-0000-4000-8000-000000000371','occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','100','odometerKm','1234');
 IF scc.personal_usage(b,sb,v,q)->>'status' IS DISTINCT FROM 'ready' OR scc.personal_usage(b,sb,v,q)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'driver canonical fuel/retry';END IF;
 IF scc.personal_usage(b,sb,v,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver history privacy';END IF;
 q:=jsonb_build_object('action','record','requestId','70000000-0000-4000-8000-000000000371','performedAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','Driver service fixture','payments',jsonb_build_array(jsonb_build_object('id','71000000-0000-4000-8000-000000000371','mode','new','amount','25.50','category','MAINTENANCE','paidAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))));
 r:=scc.personal_services(b,sb,v,q);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'recordId' IS DISTINCT FROM '70000000-0000-4000-8000-000000000371' OR r->'entries'<>'[]'::jsonb OR r->'eligible'<>'[]'::jsonb THEN RAISE EXCEPTION 'driver service privacy/receipt';END IF;
 IF scc.personal_services(b,sb,v,q)->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'driver service retry';END IF;
 IF scc.personal_services(b,sb,v,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' OR scc.personal_services(z,sz,v,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver service read or foreign access';END IF;
 IF scc.personal_services(b,sb,v,q||'{"requestId":"70000000-0000-4000-8000-000000000372","performedAt":"2000-01-01T00:00:00Z"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'service outside assignment';END IF;
 r:=scc.personal_services(a,sa,v,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'entries')<>1 THEN RAISE EXCEPTION 'owner company service history';END IF;
 IF scc.a17_fleet(a,sa,base||jsonb_build_object('action','revoke','membershipId',mid))->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(b,sb,base||'{"action":"vehicles"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoke';END IF;
 IF scc.personal_services(b,sb,v,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked service replay';END IF;
END $test$;
RESET ROLE;
DO $native$
BEGIN
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id='30000000-0000-4000-8000-000000000371')<>1 OR (SELECT count(*) FROM scc."FleetDriverAssignment" WHERE id='50000000-0000-4000-8000-000000000371' AND "revokedAt" IS NOT NULL)<>1 THEN RAISE EXCEPTION 'canonical identity/provenance';END IF;
 IF (SELECT count(*) FROM scc."Expense" WHERE id='60000000-0000-4000-8000-000000000371' AND "driverAssignmentId"='50000000-0000-4000-8000-000000000371' AND amount=100)<>1 OR (SELECT count(*) FROM scc."OdometerRecord" WHERE id='60000000-0000-4000-8000-000000000371' AND "driverAssignmentId"='50000000-0000-4000-8000-000000000371')<>1 OR (SELECT count(*) FROM scc."FuelRecord" WHERE "expenseId"='60000000-0000-4000-8000-000000000371')<>1 THEN RAISE EXCEPTION 'driver canonical provenance';END IF;
 IF (SELECT count(*) FROM scc."ServiceRecord" WHERE id='70000000-0000-4000-8000-000000000371' AND "driverAssignmentId"='50000000-0000-4000-8000-000000000371')<>1 OR (SELECT count(*) FROM scc."Expense" WHERE id='71000000-0000-4000-8000-000000000371' AND "driverAssignmentId"='50000000-0000-4000-8000-000000000371' AND amount=25.50 AND kind='SERVICE')<>1 OR (SELECT count(*) FROM scc."ServiceExpenseLink" WHERE "serviceRecordId"='70000000-0000-4000-8000-000000000371' AND "expenseId"='71000000-0000-4000-8000-000000000371')<>1 THEN RAISE EXCEPTION 'canonical service and expense provenance';END IF;
 IF has_function_privilege('scc_app_login','scc.a17_record_scope(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'private scope ACL';END IF;
 IF has_function_privilege('authenticated','scc.a17_fleet(uuid,uuid,jsonb)','EXECUTE') OR has_table_privilege('scc_app_login','scc."FleetMembership"','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'fleet ACL';END IF;
 RAISE NOTICE 'PASS A17 initial organization membership and driver assignment';
END $native$;
ROLLBACK;
