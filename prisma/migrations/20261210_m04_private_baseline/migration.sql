-- A00 final private-schema boundary and foundational financial/ownership invariants.
BEGIN;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;
SET LOCAL search_path = pg_catalog, extensions;
ALTER TABLE scc."VehicleOwnershipPeriod"
 ADD CONSTRAINT ownership_no_overlapping_period
 EXCLUDE USING gist ("vehicleId" WITH =, tstzrange("startedAt", "endedAt", '[)') WITH &&);
CREATE UNIQUE INDEX expense_id_kind_key ON scc."Expense" ("id",kind);
ALTER TABLE scc."FuelRecord" ADD COLUMN "expenseKind" scc."ExpenseKind" NOT NULL DEFAULT 'FUEL';
ALTER TABLE scc."FuelRecord" ADD CONSTRAINT "ck_FuelRecord_expense_kind" CHECK ("expenseKind" = 'FUEL');
ALTER TABLE scc."FuelRecord" ADD CONSTRAINT "fk_FuelRecord_expense_kind" FOREIGN KEY ("expenseId","expenseKind") REFERENCES scc."Expense" (id,kind) ON UPDATE RESTRICT ON DELETE RESTRICT;
ALTER TABLE scc."ChargingRecord" ADD COLUMN "expenseKind" scc."ExpenseKind" NOT NULL DEFAULT 'CHARGING';
ALTER TABLE scc."ChargingRecord" ADD CONSTRAINT "ck_ChargingRecord_expense_kind" CHECK ("expenseKind" = 'CHARGING');
ALTER TABLE scc."ChargingRecord" ADD CONSTRAINT "fk_ChargingRecord_expense_kind" FOREIGN KEY ("expenseId","expenseKind") REFERENCES scc."Expense" (id,kind) ON UPDATE RESTRICT ON DELETE RESTRICT;
ALTER TABLE scc."ServiceExpenseLink" ADD COLUMN "expenseKind" scc."ExpenseKind" NOT NULL DEFAULT 'SERVICE';
ALTER TABLE scc."ServiceExpenseLink" ADD CONSTRAINT "ck_ServiceExpenseLink_expense_kind" CHECK ("expenseKind" = 'SERVICE');
ALTER TABLE scc."ServiceExpenseLink" ADD CONSTRAINT "fk_ServiceExpenseLink_expense_kind" FOREIGN KEY ("expenseId","expenseKind") REFERENCES scc."Expense" (id,kind) ON UPDATE RESTRICT ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceExpense" ADD COLUMN "expenseKind" scc."ExpenseKind" NOT NULL DEFAULT 'COMPLIANCE';
ALTER TABLE scc."VehicleComplianceExpense" ADD CONSTRAINT "ck_VehicleComplianceExpense_expense_kind" CHECK ("expenseKind" = 'COMPLIANCE');
ALTER TABLE scc."VehicleComplianceExpense" ADD CONSTRAINT "fk_VehicleComplianceExpense_expense_kind" FOREIGN KEY ("expenseId","expenseKind") REFERENCES scc."Expense" (id,kind) ON UPDATE RESTRICT ON DELETE RESTRICT;
CREATE FUNCTION scc.assert_expense_detail(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,scc AS $$
DECLARE k scc."ExpenseKind"; n integer;
BEGIN
 SELECT kind INTO k FROM scc."Expense" WHERE id=p_id;
 IF NOT FOUND THEN RETURN; END IF;
 SELECT (SELECT count(*) FROM scc."FuelRecord" WHERE "expenseId"=p_id)
      + (SELECT count(*) FROM scc."ChargingRecord" WHERE "expenseId"=p_id)
      + (SELECT count(*) FROM scc."ServiceExpenseLink" WHERE "expenseId"=p_id)
      + (SELECT count(*) FROM scc."VehicleComplianceExpense" WHERE "expenseId"=p_id) INTO n;
 IF (k='GENERAL' AND n<>0) OR (k<>'GENERAL' AND n<>1) THEN
   RAISE EXCEPTION 'expense detail must match expense kind' USING ERRCODE='23514';
 END IF;
END $$;
CREATE FUNCTION scc.check_expense_parent() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,scc AS $$
BEGIN PERFORM scc.assert_expense_detail(NEW.id); RETURN NULL; END $$;
CREATE FUNCTION scc.check_expense_child() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,scc AS $$
BEGIN PERFORM scc.assert_expense_detail(OLD."expenseId"); RETURN NULL; END $$;
CREATE CONSTRAINT TRIGGER expense_detail_required AFTER INSERT OR UPDATE ON scc."Expense"
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scc.check_expense_parent();
CREATE CONSTRAINT TRIGGER expense_detail_preserved AFTER UPDATE OR DELETE ON scc."FuelRecord" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scc.check_expense_child();
CREATE CONSTRAINT TRIGGER expense_detail_preserved AFTER UPDATE OR DELETE ON scc."ChargingRecord" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scc.check_expense_child();
CREATE CONSTRAINT TRIGGER expense_detail_preserved AFTER UPDATE OR DELETE ON scc."ServiceExpenseLink" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scc.check_expense_child();
CREATE CONSTRAINT TRIGGER expense_detail_preserved AFTER UPDATE OR DELETE ON scc."VehicleComplianceExpense" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scc.check_expense_child();
-- Baseline is intentionally closed; no client or runtime feature grants.
REVOKE ALL ON SCHEMA scc FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA scc FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA scc FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA scc FROM PUBLIC;
DO $$
DECLARE t record; r text;
BEGIN
 FOR t IN SELECT tablename FROM pg_tables WHERE schemaname='scc' LOOP
   EXECUTE format('ALTER TABLE scc.%I ENABLE ROW LEVEL SECURITY',t.tablename);
 END LOOP;
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=r) THEN
     EXECUTE format('REVOKE ALL ON SCHEMA scc FROM %I',r);
     EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA scc FROM %I',r);
     EXECUTE format('REVOKE ALL ON ALL SEQUENCES IN SCHEMA scc FROM %I',r);
     EXECUTE format('REVOKE ALL ON ALL FUNCTIONS IN SCHEMA scc FROM %I',r);
     EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA scc REVOKE ALL ON TABLES FROM %I',r);
     EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA scc REVOKE ALL ON SEQUENCES FROM %I',r);
     EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA scc REVOKE ALL ON FUNCTIONS FROM %I',r);
   END IF;
 END LOOP;
END $$;
ALTER DEFAULT PRIVILEGES IN SCHEMA scc REVOKE ALL ON TABLES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA scc REVOKE ALL ON SEQUENCES FROM PUBLIC;
COMMIT;
