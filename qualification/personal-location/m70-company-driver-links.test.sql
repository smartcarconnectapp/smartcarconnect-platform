CREATE FUNCTION scc.link(actor int,op text,token uuid DEFAULT NULL,req uuid DEFAULT NULL,pilot boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$ SELECT scc.vehicle_driver_invitation_link_action(scc.f(actor),scc.f(actor),op,scc.f(3),scc.f(4),token,req,NULL,pilot) $$;
DO $$ DECLARE token uuid; req uuid; gr uuid; r jsonb;
BEGIN
 IF scc.link(34,'create')->>'status' IS DISTINCT FROM 'denied' OR scc.link(32,'create',NULL,NULL,true)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'owner/pilot denial'; END IF;
 token:=(scc.link(32,'create')->>'token')::uuid;
 IF token IS NULL OR scc.link(32,'preview',token)->>'status' IS DISTINCT FROM 'denied' OR scc.link(20,'preview',token)->>'state' IS DISTINCT FROM 'new' THEN RAISE EXCEPTION 'token preview'; END IF;
 IF scc.link(20,'request',token)->>'state' IS DISTINCT FROM 'pending' THEN RAISE EXCEPTION 'request'; END IF;
 req:=(scc.link(32,'list')#>>'{requests,0,requestId}')::uuid;
 IF req IS NULL OR scc.link(34,'approve',NULL,req)->>'status' IS DISTINCT FROM 'denied' OR scc.link(32,'approve',NULL,req)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'approve'; END IF;
 r:=scc.link(20,'preview',token); gr:=(r->>'invitationId')::uuid;
 IF r->>'state' IS DISTINCT FROM 'approved' OR r->>'kind' IS DISTINCT FROM 'COMPANY' OR gr IS NULL
 OR NOT EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant WHERE id=gr AND recipient_id=scc.f(1) AND accepted_at IS NOT NULL AND ends_at IS NULL)
 OR EXISTS(SELECT 1 FROM scc."FleetMembership" WHERE "userId"=scc.f(1))
 OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" WHERE "userId"=scc.f(1))
 THEN RAISE EXCEPTION 'canonical grant or widened authority'; END IF;
 IF scc.link(20,'request',token)->>'invitationId' IS DISTINCT FROM gr::text OR scc.link(32,'approve',NULL,req)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'replay'; END IF;
 IF scc.link(32,'revoke',NULL,req)->>'status' IS DISTINCT FROM 'ready' OR scc.link(20,'preview',token)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoke'; END IF;
 IF EXISTS(SELECT 1 FROM scc.company_vehicle_driver_grant WHERE id=gr AND closed_at IS NULL) THEN RAISE EXCEPTION 'canonical revoke'; END IF;
 IF scc.vehicle_driver_invitation_link_action(scc.f(20),scc.f(20),'list',scc.f(99),scc.f(4),NULL,NULL,NULL,false)->>'status' IS DISTINCT FROM 'legacy' THEN RAISE EXCEPTION 'preservation'; END IF;
END $$;
SELECT 'SCC_M70_COMPANY_DRIVER_LINK_TARGETED_PG_PASS';