\set ON_ERROR_STOP on
BEGIN;
DO $fixture$
DECLARE
 t timestamptz(3):=clock_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); wrong_period uuid:=gen_random_uuid();
 route384 jsonb; route385 jsonb; setup jsonb; result jsonb; started timestamptz; checksum double precision;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'loopback only'; END IF;
 IF EXISTS(
  SELECT oid,proacl,proowner,proconfig FROM route_shape_before
  EXCEPT SELECT oid,proacl,proowner,proconfig FROM pg_proc WHERE oid='scc.owner_route_watch(uuid,uuid,uuid,uuid,uuid,text,jsonb)'::regprocedure
 ) THEN RAISE EXCEPTION 'retained function identity, privileges or search path changed'; END IF;
 INSERT INTO auth.users(id) VALUES(subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','route shape fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '2 days',t);
 SELECT jsonb_agg(jsonb_build_array(15.700000+(i%2)*0.000500,100.100000+i*0.000200) ORDER BY i) INTO route384 FROM generate_series(0,383) i;
 route385:=route384||'[[15.700000,100.176800]]'::jsonb;
 setup:=jsonb_build_object('action','configure','revision',0,'mode','routine','route',route384,'toleranceMeters',120);
 IF scc.owner_route_watch(subj,sid,v,wrong_period,g,'PERSONAL',setup)->>'status' IS DISTINCT FROM 'denied'
  OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup||jsonb_build_object('route',route385))->>'status' IS DISTINCT FROM 'invalid'
  OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup||jsonb_build_object('route',jsonb_set(route384,'{383}','[17,110]')))->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'wrong period, overflow or excessive segment accepted'; END IF;
 result:=scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup);
 IF result->>'revision' IS DISTINCT FROM '1' OR result->'route' IS DISTINCT FROM route384
  OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"read"}')->'route' IS DISTINCT FROM route384
  OR EXISTS(SELECT 1 FROM scc.route_watch_run)
 THEN RAISE EXCEPTION '384-point route did not persist exactly or started monitoring'; END IF;
 IF scc.route_watch_distance(15.7005,100.1766,route384)>0.01
  OR scc.route_watch_distance(15.74,100.1766,route384)<3000
 THEN RAISE EXCEPTION 'last segment or distant point distance wrong'; END IF;
 started:=clock_timestamp();
 SELECT sum(scc.route_watch_distance(15.73+(i%17)*0.000012,100.166+i*0.000002,route384))
  INTO checksum FROM generate_series(1,200) AS i;
 IF checksum IS NULL OR checksum<=0 THEN RAISE EXCEPTION 'corridor benchmark did not execute'; END IF;
 RAISE NOTICE 'M58 full shape, 200 evaluations, % ms total', round((extract(epoch FROM clock_timestamp()-started)*1000)::numeric,1);
END $fixture$;
ROLLBACK;
SELECT 'M58_EXACT_SHAPE_LIMIT_AND_CLOSED_ACL_PASS';
