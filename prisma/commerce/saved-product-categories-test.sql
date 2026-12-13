-- Staged native acceptance for Commerce #55; execute with existing isolated schema suite
-- only after the category migration is integrated in the coordinated order.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000151'),('00000000-0000-4000-8000-000000000152');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000151','00000000-0000-4000-8000-000000000151'),('10000000-0000-4000-8000-000000000152','00000000-0000-4000-8000-000000000152');
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE u uuid:='00000000-0000-4000-8000-000000000151';s uuid:='10000000-0000-4000-8000-000000000151';
 v uuid:='00000000-0000-4000-8000-000000000152';t uuid:='10000000-0000-4000-8000-000000000152';
 cid text:='c5500000-0000-4000-8000-000000000001';bid text:='c5500000-0000-4000-8000-000000000002';
 r jsonb; p jsonb; q jsonb; url text:='https://shopee.co.th/product/123/456';
BEGIN
 IF scc.identity_admit(u,s)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(v,t)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture admission';END IF;
 p:=jsonb_build_object('action','categoryCreate','requestId',cid,'name','Oil','iconKey','car');
 r:=scc.a11_saved_products(u,s,p);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'categories')<>1 OR r->'categories'->0->>'id' IS DISTINCT FROM cid OR jsonb_array_length(r->'items')<>0 THEN RAISE EXCEPTION 'empty category';END IF;
 r:=scc.a11_saved_products(u,s,p);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'categories')<>1 THEN RAISE EXCEPTION 'create retry';END IF;
 IF scc.a11_saved_products(u,s,p||'{"name":"Different"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'changed replay';END IF;
 IF scc.a11_saved_products(u,s,p||'{"requestId":"c5500000-0000-4000-8000-000000000005","name":" oil "}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'normalized duplicate';END IF;
 IF scc.a11_saved_products(u,s,p||'{"requestId":"c5500000-0000-4000-8000-000000000006","iconKey":"invalid"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'invalid icon';END IF;
 IF scc.a11_saved_products(v,t,p)->>'status' IS DISTINCT FROM 'conflict' OR scc.a11_saved_products(u,t,p)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign create';END IF;
 IF jsonb_array_length(scc.a11_saved_products(v,t,'{"action":"list"}')->'categories')<>0 THEN RAISE EXCEPTION 'private list';END IF;
 r:=scc.a11_saved_products(u,s,jsonb_build_object('action','save','requestId',bid,'url',url,'scope','PERSONAL'));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->>'categoryId' IS NOT NULL THEN RAISE EXCEPTION 'uncategorized save';END IF;
 q:=jsonb_build_object('action','edit','id',bid,'expectedRevision',1,'title','Fixture','category','Oil','scope','PERSONAL');
 r:=scc.a11_saved_products(u,s,q);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->>'categoryId' IS DISTINCT FROM cid THEN RAISE EXCEPTION 'attach';END IF;
 r:=scc.a11_saved_products(u,s,jsonb_build_object('action','click','id',bid,'requestId','c5500000-0000-4000-8000-000000000003'));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'reorder'->>'effectiveUrl' IS DISTINCT FROM url OR r->'items'->0->>'clickCount' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'original fallback';END IF;
 q:=jsonb_build_object('action','categoryEdit','id',cid,'expectedRevision',1,'name','Engine','iconKey','wrench');
 IF scc.a11_saved_products(v,t,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign rename';END IF;
 r:=scc.a11_saved_products(u,s,q);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->>'category' IS DISTINCT FROM 'Engine' OR r->'items'->0->>'categoryId' IS DISTINCT FROM cid OR r->'categories'->0->>'iconKey' IS DISTINCT FROM 'wrench' THEN RAISE EXCEPTION 'rename';END IF;
 IF scc.a11_saved_products(u,s,q)->>'status' IS DISTINCT FROM 'ready' OR scc.a11_saved_products(u,s,q||'{"name":"stale"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'rename retry/revision';END IF;
 q:=jsonb_build_object('action','categoryRemove','id',cid,'expectedRevision',2);
 IF scc.a11_saved_products(v,t,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign delete';END IF;
 r:=scc.a11_saved_products(u,s,q);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'categories')<>0 OR jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'id' IS DISTINCT FROM bid OR r->'items'->0->>'categoryId' IS NOT NULL OR r->'items'->0->>'url' IS DISTINCT FROM url OR r->'items'->0->>'clickCount' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'detach preserve';END IF;
 r:=scc.a11_saved_products(u,s,'{"action":"export"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->>'originalUrl' IS DISTINCT FROM url OR jsonb_array_length(r->'items'->0->'events')<>1 THEN RAISE EXCEPTION 'export preserve';END IF;
 BEGIN PERFORM 1 FROM scc."SavedProductCategory";RAISE EXCEPTION 'direct read accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF has_function_privilege('anon','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.commerce_saved_products_m18(uuid,uuid,jsonb)','EXECUTE') OR has_table_privilege('scc_app_login','scc."SavedProductCategory"','INSERT') THEN RAISE EXCEPTION 'category ACL';END IF;
END $t$;
ROLLBACK;
