BEGIN;
DO $test$
DECLARE u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); other uuid:=gen_random_uuid(); os uuid:=gen_random_uuid();
 product uuid:=gen_random_uuid(); other_product uuid:=gen_random_uuid(); p jsonb; c text; foreign_report uuid:=gen_random_uuid();
BEGIN
 IF current_database()<>'scc' THEN RAISE EXCEPTION 'isolated fixture only'; END IF;
 INSERT INTO auth.users(id) VALUES(u),(other);
 INSERT INTO auth.sessions(id,user_id) VALUES(s,u),(os,other);
 PERFORM scc.identity_admit(u,s); PERFORM scc.identity_admit(other,os);
 p:=scc.a11_saved_products(u,s,'{"action":"purchaseHistory"}');
 IF p#>>'{purchaseReports,total}' IS DISTINCT FROM '0' OR p#>'{purchaseReports,rows}' IS DISTINCT FROM '[]'::jsonb THEN
  RAISE EXCEPTION 'empty history incorrect'; END IF;
 p:=scc.a11_saved_products(u,s,jsonb_build_object('action','save','requestId',product,'url','https://shopee.co.th/product/12345/987654321','scope','UNCLASSIFIED'));
 IF p->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'save fixture failed: %',p->>'status'; END IF;
 p:=scc.a11_saved_products(other,os,jsonb_build_object('action','save','requestId',other_product,'url','https://shopee.co.th/product/12345/987654322','scope','UNCLASSIFIED'));
 IF p->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second fixture failed: %',p->>'status'; END IF;
 UPDATE scc."SavedProduct" SET title='fixture product' WHERE id=product;
 INSERT INTO scc."SavedProductEvent"(id,"savedProductId",kind,"occurredAt")
 SELECT gen_random_uuid(),product,'PURCHASE_CONFIRMED','2026-12-17 13:01+07'::timestamptz FROM generate_series(1,27);
 INSERT INTO scc."SavedProductEvent"(id,"savedProductId",kind,"occurredAt") VALUES
  (gen_random_uuid(),product,'REORDER_CLICK','2026-12-18 01:01+07'),(foreign_report,other_product,'PURCHASE_CONFIRMED','2026-12-18 01:01+07');
 p:=scc.a11_saved_products(u,s,'{"action":"purchaseHistory"}');
 c:=p#>>'{purchaseReports,nextCursor}';
 IF p#>>'{purchaseReports,total}' IS DISTINCT FROM '27'
   OR jsonb_array_length(p#>'{purchaseReports,rows}') IS DISTINCT FROM 25 OR c IS NULL
   OR EXISTS(SELECT 1 FROM jsonb_array_elements(p#>'{purchaseReports,rows}') r WHERE
      r->>'title' IS DISTINCT FROM 'fixture product' OR r->>'reportedAt' IS NULL OR r?'url' OR r?'userId' OR r?'cashback')
 THEN RAISE EXCEPTION 'history excluded or exposed wrong data'; END IF;
 p:=scc.a11_saved_products(u,s,jsonb_build_object('action','purchaseHistory','before',c));
 IF p#>>'{purchaseReports,total}' IS DISTINCT FROM '27'
   OR jsonb_array_length(p#>'{purchaseReports,rows}') IS DISTINCT FROM 2
   OR p#>'{purchaseReports,nextCursor}' IS DISTINCT FROM 'null'::jsonb
   OR EXISTS(SELECT 1 FROM jsonb_array_elements(p#>'{purchaseReports,rows}') r WHERE (r->>'id')::uuid>=c::uuid)
 THEN RAISE EXCEPTION 'history cursor incorrect for same-time events'; END IF;
 p:=scc.a11_saved_products(u,s,jsonb_build_object('action','purchaseHistory','before',foreign_report));
 IF p->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'foreign cursor visible'; END IF;
 p:=scc.a11_saved_products(other,os,'{"action":"purchaseHistory"}');
 IF p#>>'{purchaseReports,total}' IS DISTINCT FROM '1' OR p#>>'{purchaseReports,rows,0,id}' IS DISTINCT FROM foreign_report::text THEN
  RAISE EXCEPTION 'foreign history not isolated'; END IF;
 p:=scc.a11_saved_products(u,os,'{"action":"purchaseHistory"}');
 IF p->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign session allowed'; END IF;
 p:=scc.a11_saved_products(u,s,'{"action":"purchaseHistory","userId":"other"}');
 IF p->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'caller ownership accepted'; END IF;
END $test$;
ROLLBACK;
