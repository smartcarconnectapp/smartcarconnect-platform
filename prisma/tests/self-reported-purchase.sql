BEGIN;
DO $test$
DECLARE member_subject uuid:=gen_random_uuid(); member_session uuid:=gen_random_uuid(); other_subject uuid:=gen_random_uuid(); other_session uuid:=gen_random_uuid(); saved uuid:=gen_random_uuid(); visit uuid:=gen_random_uuid(); purchase uuid:=gen_random_uuid();
 p jsonb; event_count integer;
BEGIN
 IF current_database()<>'scc' THEN RAISE EXCEPTION 'isolated fixture only'; END IF;
 INSERT INTO auth.users(id) VALUES(member_subject),(other_subject);
 INSERT INTO auth.sessions(id,user_id) VALUES(member_session,member_subject),(other_session,other_subject);
 PERFORM scc.identity_admit(member_subject,member_session); PERFORM scc.identity_admit(other_subject,other_session);
 p:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','save','requestId',saved,'url','https://shopee.co.th/product/12345/987654321','scope','UNCLASSIFIED'));
 IF p->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture save %',p->>'status'; END IF;
 p:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','click','id',saved,'requestId',visit,'preferOriginal',false));
 IF p#>>'{items,0,clickCount}' IS DISTINCT FROM '1' OR p#>>'{items,0,purchaseCount}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'visit recorded as purchase'; END IF;
 p:=scc.a11_saved_products(other_subject,other_session,jsonb_build_object('action','confirmPurchase','id',saved,'requestId',purchase));
 IF p->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign purchase accepted'; END IF;
 p:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','confirmPurchase','id',saved,'requestId',purchase));
 IF p#>>'{items,0,purchaseCount}' IS DISTINCT FROM '1' OR p#>>'{items,0,lastPurchase}' IS NULL THEN RAISE EXCEPTION 'manual purchase missing'; END IF;
 p:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','confirmPurchase','id',saved,'requestId',purchase));
 IF p#>>'{items,0,purchaseCount}' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'retry duplicated purchase'; END IF;
 SELECT count(*) INTO event_count FROM scc."SavedProductEvent" e JOIN scc."SavedProduct" i ON i.id=e."savedProductId" JOIN scc."AppUser" u ON u.id=i."userId"
 WHERE i.id=saved AND u."authSubject"=member_subject AND e."occurredAt" IS NOT NULL
 AND ((e.id=visit AND e.kind='REORDER_CLICK') OR (e.id=purchase AND e.kind='PURCHASE_CONFIRMED'));
 IF event_count<>2 THEN RAISE EXCEPTION 'expected distinct events, owner identity, item and time'; END IF;
END $test$;
ROLLBACK;
