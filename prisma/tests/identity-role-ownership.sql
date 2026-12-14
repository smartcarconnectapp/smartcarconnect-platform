-- Disposable CI only: exercise the actual non-BYPASSRLS ownership boundary.
ALTER SCHEMA scc OWNER TO scc_migration_login;
ALTER TABLE scc."AppUser" OWNER TO scc_migration_login;
ALTER TABLE scc."UserPreference" OWNER TO scc_migration_login;
ALTER TABLE scc."ExportRequest" OWNER TO scc_migration_login;
ALTER TABLE scc."DeletionRequest" OWNER TO scc_migration_login;
ALTER FUNCTION scc.identity_admit(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.identity_account_request(uuid,uuid,text) OWNER TO scc_migration_login;
DO $owner$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected fixture owner privilege'; END IF;
END $owner$;

ALTER TABLE scc."Garage" OWNER TO scc_migration_login;
ALTER TABLE scc."GarageMembership" OWNER TO scc_migration_login;
ALTER TABLE scc."Vehicle" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleOwnershipPeriod" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) OWNER TO scc_migration_login;

ALTER TABLE scc."VehiclePrivateIdentifier" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleMake" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleModel" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleVariant" OWNER TO scc_migration_login;
ALTER TABLE scc."Engine" OWNER TO scc_migration_login;
ALTER TABLE scc."EvidenceSource" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb) OWNER TO scc_migration_login;

-- A03: exercise the same non-BYPASSRLS migration owner as actual DEV.
ALTER TABLE scc."OdometerRecord" OWNER TO scc_migration_login;
ALTER TABLE scc."UsageEstimate" OWNER TO scc_migration_login;
ALTER TABLE scc."ExpenseCategory" OWNER TO scc_migration_login;
ALTER TABLE scc."Expense" OWNER TO scc_migration_login;
ALTER TABLE scc."FuelRecord" OWNER TO scc_migration_login;
ALTER TABLE scc."ChargingRecord" OWNER TO scc_migration_login;
ALTER TABLE scc."ServiceExpenseLink" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleComplianceExpense" OWNER TO scc_migration_login;
ALTER FUNCTION scc.assert_expense_detail(uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.check_expense_parent() OWNER TO scc_migration_login;
ALTER FUNCTION scc.check_expense_child() OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_usage(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_expenses(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A05: same restricted owner as DEV.
ALTER TABLE scc."ServiceRecord" OWNER TO scc_migration_login;
ALTER TABLE scc."ServiceLine" OWNER TO scc_migration_login;
ALTER TABLE scc."Warranty" OWNER TO scc_migration_login;
ALTER TABLE scc."MaintenanceTask" OWNER TO scc_migration_login;
ALTER TABLE scc."ServiceTaskCompletion" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_services(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A06 restricted owner parity.
ALTER TABLE scc."MaintenanceRule" OWNER TO scc_migration_login;
ALTER TABLE scc."MaintenanceRuleApplicability" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleMaintenanceSchedule" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleDocumentExpiry" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleTaxRecord" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleInsurancePolicy" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleInspectionRecord" OWNER TO scc_migration_login;
ALTER FUNCTION scc.maintenance_assess(scc."MaintenanceTrigger",date,int,int,int,int,date) OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_maintenance(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A10: actual restricted migration owner parity for new private data.
ALTER TABLE scc."SavedProduct" OWNER TO scc_migration_login;
ALTER TABLE scc."SavedProductEvent" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_saved_products(uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A10 seller/offer uses existing canonical commercial tables and restricted migration owner.
ALTER TABLE scc."Marketplace" OWNER TO scc_migration_login;
ALTER TABLE scc."Seller" OWNER TO scc_migration_login;
ALTER TABLE scc."SellerEvidence" OWNER TO scc_migration_login;
ALTER TABLE scc."Offer" OWNER TO scc_migration_login;
ALTER TABLE scc."CatalogReview" OWNER TO scc_migration_login;
ALTER TABLE scc."FeatureRelease" OWNER TO scc_migration_login;
ALTER TABLE scc."Product" OWNER TO scc_migration_login;
ALTER TABLE scc."PlatformOperator" OWNER TO scc_migration_login;
ALTER TABLE scc."AuditEvent" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a10_offer_digest(uuid,int,uuid,text,text,text,timestamptz) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a10_catalog_offers(uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- Actual DEV owns all 118 baseline tables and A08 matcher through the same restricted owner.
-- Complete matcher dependency parity; no new runtime grants or live ownership changes.
ALTER TABLE scc."Part" OWNER TO scc_migration_login;
ALTER TABLE scc."Manufacturer" OWNER TO scc_migration_login;
ALTER TABLE scc."PartCategory" OWNER TO scc_migration_login;
ALTER TABLE scc."PartCompatibility" OWNER TO scc_migration_login;
ALTER TABLE scc."LubricantRequirement" OWNER TO scc_migration_login;
ALTER TABLE scc."LubricantSpecification" OWNER TO scc_migration_login;
ALTER TABLE scc."PartLubricantSpecification" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_product_matches(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A11 isolated parity with restricted native function/table owner.
ALTER TABLE scc."AffiliateAccount" OWNER TO scc_migration_login;
ALTER TABLE scc."AffiliateLink" OWNER TO scc_migration_login;
ALTER TABLE scc."AffiliateOrder" OWNER TO scc_migration_login;
ALTER TABLE scc."AffiliateOrderLine" OWNER TO scc_migration_login;
ALTER TABLE scc."CommissionEvent" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a11_affiliate_admin(uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A13: mirror the actual restricted owner for family membership and scoped admission.
ALTER TABLE scc."VehicleMembership" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a13_shared_scope(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a13_family(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a13_archive_revoke() OWNER TO scc_migration_login;

-- A14: mirror the restricted private attachment/function owner.
ALTER TABLE scc."Attachment" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER TABLE scc."ExpenseAttachment" OWNER TO scc_migration_login;
ALTER TABLE scc."ServiceAttachment" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleComplianceAttachment" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a14_capture_targets(uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a14_pending_capture(uuid,uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- A16: qualify the same restricted owner on canonical cores and the new relationship boundary.
ALTER TYPE scc."ProviderReadCategory" OWNER TO scc_migration_login;
ALTER TYPE scc."ProviderIntakeState" OWNER TO scc_migration_login;
ALTER TABLE scc."ServiceProvider" OWNER TO scc_migration_login;
ALTER TABLE scc."ServiceLocation" OWNER TO scc_migration_login;
ALTER TABLE scc."ProviderVehicleLink" OWNER TO scc_migration_login;
ALTER TABLE scc."ProviderVehicleIntake" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_provider_link(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_partner_workspace(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_revoke_ended_period() OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_revoke_archived_vehicle() OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_write_scope(uuid,uuid,uuid,scc."ProviderReadCategory") OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_services_core(uuid,uuid,uuid,jsonb,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_maintenance_core(uuid,uuid,uuid,jsonb,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_partner_write(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a16_intake(uuid,uuid,jsonb) OWNER TO scc_migration_login;

-- Commerce M26: exercise actual restricted-owner parity for the new category writer and M18 dependency chain.
ALTER TABLE scc."SavedProductCategory" OWNER TO scc_migration_login;
ALTER FUNCTION scc.commerce_saved_category_sync() OWNER TO scc_migration_login;
ALTER FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) OWNER TO scc_migration_login;
DO $commerce_owner$ DECLARE r record;BEGIN
 FOR r IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND left(p.proname,4)='a11_' LOOP
  EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',r.signature);
 END LOOP;
END $commerce_owner$;

ALTER TABLE scc."CommerceComparisonGroup" OWNER TO scc_migration_login;
ALTER TABLE scc."CommerceComparableOffer" OWNER TO scc_migration_login;
ALTER FUNCTION scc.commerce_comparison_digest(uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.commerce_comparison_members(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.commerce_compare_options(uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;

ALTER FUNCTION scc.commerce_central_admin_m18(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.commerce_offer_evidence(uuid,uuid) OWNER TO scc_migration_login;

-- A17 restricted owner parity in disposable native qualification.
ALTER TYPE scc."FleetRole" OWNER TO scc_migration_login;
ALTER TABLE scc."FleetOrganization" OWNER TO scc_migration_login;
ALTER TABLE scc."FleetMembership" OWNER TO scc_migration_login;
ALTER TABLE scc."FleetDriverAssignment" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a17_fleet(uuid,uuid,jsonb) OWNER TO scc_migration_login;

ALTER FUNCTION scc.a17_record_scope(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a17_vehicle_owner_admission(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a17_capture_targets(uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;

-- Mixed-use link restricted owner parity.
ALTER TABLE scc."FleetVehicleUse" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a17_use_current(uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a17_mixed_vehicle_use(uuid,uuid,jsonb) OWNER TO scc_migration_login;

ALTER FUNCTION scc.a17_mixed_record_scope(uuid,uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a17_assignment_owned_context() OWNER TO scc_migration_login;

-- PA02: restricted owner parity for explicit member public submission and consent.
ALTER TABLE scc."Consent" OWNER TO scc_migration_login;
ALTER TABLE scc."CommerceListingSubmission" OWNER TO scc_migration_login;

ALTER TABLE scc."CommerceOwnerPushSubscription" OWNER TO scc_migration_login;
ALTER TABLE scc."CommerceOwnerPushNotice" OWNER TO scc_migration_login;

ALTER TABLE scc."CommerceCentralCategory" OWNER TO scc_migration_login;

-- M30A helpers are installed by native Prisma replay and exercised under actual DEV-equivalent owner.
ALTER FUNCTION scc.pa02_auto_intake_active(uuid,timestamptz) OWNER TO scc_migration_login;
ALTER FUNCTION scc.pa02_listing_permission(uuid,text,timestamptz,timestamptz) OWNER TO scc_migration_login;
ALTER FUNCTION scc.pa02_auto_capture(uuid,text,timestamptz,boolean) OWNER TO scc_migration_login;
