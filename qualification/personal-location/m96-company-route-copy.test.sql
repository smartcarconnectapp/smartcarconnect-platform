\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE t timestamptz:=statement_timestamp(); os uuid:=gen_random_uuid(); ose uuid:=gen_random_uuid(); ds uuid:=gen_random_uuid(); dse uuid:=gen_random_uuid();
 o uuid:=gen_random_uuid(); driver uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); org uuid:=gen_random_uuid();
 otherg uuid:=gen_random_uuid(); otherorg uuid:=gen_random_uuid(); personalg uuid:=gen_random_uuid();
 v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); v2 uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid(); oldp uuid:=gen_random_uuid();
 v3 uuid:=gen_random_uuid(); p3 uuid:=gen_random_uuid(); v4 uuid:=gen_random_uuid(); p4 uuid:=gen_random_uuid();
 src uuid; foreign_src uuid; personal_src uuid; old_src uuid; unverified uuid; new_id uuid; original uuid;
 r jsonb; checksum text; cfg uuid; target_revision uuid; fixture_id uuid; ix int; j int; extra_v uuid; extra_p uuid; page_after uuid; first_ids jsonb;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(os),(ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(ose,os),(dse,ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,os,t),(driver,ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','copy company',o,t),(otherg,'ORGANIZATION','other company',o,t),(personalg,'PERSONAL','personal',o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(org,g,'Company copy fixture','ACTIVE',t),(otherorg,otherg,'Other company','ACTIVE',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),g,o,'OWNER',t-interval '1 hour',o,t),(gen_random_uuid(),g,driver,'DRIVER',t-interval '1 hour',o,t),(gen_random_uuid(),otherg,o,'OWNER',t-interval '1 hour',o,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),personalg,o,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES(v,g,'Truck target',t),(v2,g,'Truck source',t),(v3,otherg,'Other company vehicle',t),(v4,personalg,'Personal car',t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 hour',t),(p2,v2,g,t-interval '1 hour',t),(p3,v3,otherg,t-interval '1 hour',t),(p4,v4,personalg,t-interval '1 hour',t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","endedAt","updatedAt") VALUES(oldp,v2,g,t-interval '2 days',t-interval '2 hours',t);
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v2,p2,'Hotel delivery','[[15,100],[15.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO src;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v3,p3,'other company route','[[15,100],[15.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO foreign_src;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v4,p4,'personal route','[[15,100],[15.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO personal_src;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v2,oldp,'old ownership route','[[15,100],[15.01,100]]',t-interval '1 day',t-interval '23 hours',0) RETURNING id INTO old_src;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v2,p2,'legacy unverified','[[15,100],[15.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO unverified;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v,p,'Current target route','[[16,100],[16.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO original;
 -- Existing M95 inserts with two values are still compatible with nullable metadata.
 INSERT INTO scc.gps_routine_verified_route VALUES(src,t),(foreign_src,t),(personal_src,t),(old_src,t),(original,t);
 IF scc.gps_routine_policy_owner_v1(os,ose,v,p,org,'COMPANY',true,jsonb_build_object('action','set','routeId',original,'toleranceMeters',350))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'target config fixture';END IF;
 IF scc.gps_routine_policy_owner_v1(os,ose,v2,p2,org,'COMPANY',true,jsonb_build_object('action','set','routeId',src,'toleranceMeters',250))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'source config fixture';END IF;
 SELECT revision INTO target_revision FROM scc.gps_routine_policy WHERE period_id=p;
 SELECT revision INTO cfg FROM scc.gps_routine_policy WHERE period_id=p2;
 r:=scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY','{"action":"company-list","search":"","after":null}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'routes')<>1 OR r#>>'{routes,0,id}' IS DISTINCT FROM src::text OR r#>>'{routes,0,vehicleLabel}' IS DISTINCT FROM 'Truck source' OR r->>'hasMore' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'list leak/omission %',r;END IF;
 IF r#>'{routes,0,alignment}' IS NOT NULL THEN RAISE EXCEPTION 'list leaked geometry';END IF;
 IF jsonb_array_length(scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY','{"action":"company-list","search":"not found","after":null}')->'routes')<>0 THEN RAISE EXCEPTION 'search';END IF;
 IF scc.gps_routine_company_copy_v1(ds,dse,v,p,org,'COMPANY','{"action":"company-list","search":"","after":null}')->>'status' IS DISTINCT FROM 'denied' OR
 scc.gps_routine_company_copy_v1(os,dse,v,p,org,'COMPANY','{"action":"company-list","search":"","after":null}')->>'status' IS DISTINCT FROM 'denied' OR
 scc.gps_routine_company_copy_v1(os,ose,v4,p4,personalg,'PERSONAL','{"action":"company-list","search":"","after":null}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'identity boundary';END IF;
 FOREACH fixture_id IN ARRAY ARRAY[foreign_src,personal_src,old_src,unverified,original] LOOP
  IF scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-preview','sourceRouteId',fixture_id))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign/old/unverified/current target source allowed';END IF;
 END LOOP;
 r:=scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-preview','sourceRouteId',src));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'alignment' IS DISTINCT FROM '[[15,100],[15.01,100]]'::jsonb THEN RAISE EXCEPTION 'preview %',r;END IF;
 checksum:=r->>'shapeChecksum';
 IF scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-copy','sourceRouteId',src,'name','Copy','shapeChecksum',repeat('a',64)))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'stale checksum accepted';END IF;
 r:=scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-copy','sourceRouteId',src,'name','Copy','shapeChecksum',checksum));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'copy failed %',r;END IF;
 new_id:=(r#>>'{savedRoute,id}')::uuid;
 IF new_id=src OR NOT EXISTS(SELECT FROM scc.gps_routine_verified_route q JOIN scc.owner_routine_route_draft d ON d.id=q.draft_id JOIN scc.owner_routine_route_draft source ON source.id=src WHERE q.draft_id=new_id AND q.copied_from_draft_id=src AND d.vehicle_id=v AND d.period_id=p AND d.alignment=source.alignment AND d.source_started_at=source.source_started_at AND d.source_ended_at=source.source_ended_at) THEN RAISE EXCEPTION 'copy provenance';END IF;
 IF NOT EXISTS(SELECT FROM scc.gps_routine_policy WHERE period_id=p AND draft_id=original AND tolerance_m=350 AND revision=target_revision) OR
 NOT EXISTS(SELECT FROM scc.gps_routine_policy WHERE period_id=p2 AND draft_id=src AND tolerance_m=250 AND revision=cfg) OR EXISTS(SELECT FROM scc.gps_routine_share) THEN RAISE EXCEPTION 'copy changed monitoring';END IF;
 IF scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-copy','sourceRouteId',src,'name','Copy','shapeChecksum',checksum))->>'status' IS DISTINCT FROM 'name_exists' THEN RAISE EXCEPTION 'duplicate name';END IF;
 IF scc.gps_routine_policy_owner_v1(os,ose,v,p,org,'COMPANY',true,jsonb_build_object('action','set','routeId',new_id,'toleranceMeters',200))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M95 cannot independently activate copy';END IF;
 -- Bounded list even for a fleet, with stable cursor and no duplicate page entries.
 FOR ix IN 1..3 LOOP
  extra_v:=gen_random_uuid();extra_p:=gen_random_uuid();
  INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES(extra_v,g,'Fleet source '||ix,t);
  INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(extra_p,extra_v,g,t-interval '1 hour',t);
  FOR j IN 1..18 LOOP
   INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count)
   VALUES(extra_v,extra_p,'Fleet route '||j,'[[15,100],[15.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO fixture_id;
   INSERT INTO scc.gps_routine_verified_route(draft_id,verified_at) VALUES(fixture_id,t);
  END LOOP;
 END LOOP;
 r:=scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY','{"action":"company-list","search":"","after":null}');
 IF jsonb_array_length(r->'routes')<>50 OR r->>'hasMore' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'first page bound';END IF;
 SELECT jsonb_agg(q->>'id') INTO first_ids FROM jsonb_array_elements(r->'routes') q;
 page_after:=(r->>'nextAfter')::uuid;
 r:=scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-list','search','','after',page_after));
 IF jsonb_array_length(r->'routes')<>5 OR r->>'hasMore' IS DISTINCT FROM 'false' OR EXISTS(SELECT FROM jsonb_array_elements(r->'routes') q WHERE first_ids ? (q->>'id')) THEN RAISE EXCEPTION 'second page overlap or missing';END IF;
 FOR j IN 1..18 LOOP
  INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count)
  VALUES(v,p,'Target fixture '||j,'[[15,100],[15.01,100]]',t-interval '50 minutes',t-interval '40 minutes',0) RETURNING id INTO fixture_id;
  INSERT INTO scc.gps_routine_verified_route(draft_id,verified_at) VALUES(fixture_id,t);
 END LOOP;
 IF scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-copy','sourceRouteId',src,'name','Beyond cap','shapeChecksum',checksum))->>'status' IS DISTINCT FROM 'route_limit' THEN RAISE EXCEPTION 'route cap exceeded';END IF;
 -- Source authority can end later; copied geometry stays independent.
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=t WHERE id=p2;
 IF scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY',jsonb_build_object('action','company-copy','sourceRouteId',src,'name','Revoked source','shapeChecksum',checksum))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'copy after ownership ended';END IF;
 IF NOT EXISTS(SELECT FROM scc.gps_routine_verified_route WHERE draft_id=new_id) THEN RAISE EXCEPTION 'copy lost after source ended';END IF;
 IF has_function_privilege('scc_app_login','scc.gps_routine_company_copy_v1(uuid,uuid,uuid,uuid,uuid,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'runtime open before release';END IF;
 UPDATE scc."FleetMembership" SET status='REVOKED',"revokedAt"=t WHERE "garageId"=g AND "userId"=o;
 IF scc.gps_routine_company_copy_v1(os,ose,v,p,org,'COMPANY','{"action":"company-list","search":"","after":null}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked owner access';END IF;
 RAISE NOTICE 'M96 company-only copy/current ownership, verified source, explicit preview/checksum, independent monitoring, role boundaries, stale source, existing M95 compatibility PASS';
END $test$;
ROLLBACK;