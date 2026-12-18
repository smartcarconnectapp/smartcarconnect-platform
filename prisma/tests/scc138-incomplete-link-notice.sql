BEGIN;
DO $test$
DECLARE os uuid:=gen_random_uuid(); ms uuid:=gen_random_uuid(); xs uuid:=gen_random_uuid();
  ot uuid:=gen_random_uuid(); mt uuid:=gen_random_uuid(); xt uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
  old_url text:='https://th.shp.ee/testIncomplete'; new_url text:='https://shopee.co.th/product/12345/123456789'; req jsonb; out jsonb; rev int;
BEGIN
 IF current_database()<>'scc' THEN RAISE EXCEPTION 'isolated fixture only'; END IF;
 INSERT INTO auth.users(id) VALUES(os),(ms),(xs);
 INSERT INTO auth.sessions(id,user_id) VALUES(ot,os),(mt,ms),(xt,xs);
 PERFORM scc.identity_admit(os,ot); PERFORM scc.identity_admit(ms,mt); PERFORM scc.identity_admit(xs,xt);
 INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT gen_random_uuid(),id,'OWNER','ACTIVE',statement_timestamp()-interval '1 second',statement_timestamp() FROM scc."AppUser" WHERE "authSubject"=os;
 INSERT INTO scc."SavedProduct"(id,"userId","originalUrl",scope,title,"updatedAt")
 SELECT CASE WHEN "authSubject"=ms THEN a ELSE b END,id,old_url,'UNCLASSIFIED','Retain me',now() FROM scc."AppUser" WHERE "authSubject" IN (ms,xs);
 req:=jsonb_build_object('action','c01ReportIncomplete','id',a,'sourceUrl',old_url);
 IF scc.c01_saved_link_binding(ms,mt,req)->>'status' IS DISTINCT FROM 'denied'
 OR scc.c01_saved_link_binding(os,mt,req)->>'status' IS DISTINCT FROM 'denied'
 OR scc.c01_saved_link_binding(os,ot,req||jsonb_build_object('sourceUrl',new_url))->>'status' IS DISTINCT FROM 'conflict'
 OR scc.c01_saved_link_binding(os,ot,req)->>'status' IS DISTINCT FROM 'ready'
 OR scc.c01_saved_link_binding(os,ot,req)->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'report admission or retry'; END IF;
 out:=scc.a11_saved_products(ms,mt,'{"action":"list"}');
 IF out#>>'{items,0,linkIncomplete}' IS DISTINCT FROM 'true' OR out#>>'{items,0,id}' IS DISTINCT FROM a::text
 OR scc.a11_saved_products(xs,xt,'{"action":"list"}')#>>'{items,0,linkIncomplete}' IS NOT NULL
 THEN RAISE EXCEPTION 'owner-only notice isolation'; END IF;
 IF scc.a11_saved_products(ms,mt,jsonb_build_object('action','click','id',a,'requestId',gen_random_uuid()))->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'flagged link can still be opened'; END IF;
 rev:=(out#>>'{items,0,revision}')::int;
 out:=scc.a11_saved_products(ms,mt,jsonb_build_object('action','edit','id',a,'expectedRevision',rev,'title','Retain me','category','','scope','UNCLASSIFIED','url',new_url));
 IF out->>'status' IS DISTINCT FROM 'ready' OR out#>>'{items,0,linkIncomplete}' IS NOT NULL
 OR out#>>'{items,0,id}' IS DISTINCT FROM a::text OR out#>>'{items,0,url}' IS DISTINCT FROM new_url
 OR out#>>'{items,0,title}' IS DISTINCT FROM 'Retain me'
 THEN RAISE EXCEPTION 'owner correction did not preserve item and clear notice: %',out; END IF;
 IF scc.c01_saved_link_binding(os,ot,req)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'stale report affected new URL'; END IF;
END $test$;
ROLLBACK;
