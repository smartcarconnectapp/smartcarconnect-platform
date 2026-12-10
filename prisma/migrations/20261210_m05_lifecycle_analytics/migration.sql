-- Lifecycle analytics: no live telemetry or feature activation.
BEGIN;

CREATE TYPE "scc"."CareTriggerState" AS ENUM ('UPCOMING', 'DUE', 'UNKNOWN');

CREATE TYPE "scc"."CareEligibility" AS ENUM ('UNKNOWN', 'ELIGIBLE', 'INELIGIBLE');

CREATE TYPE "scc"."CareEngagementKind" AS ENUM ('CLICK', 'SAVE', 'DISMISS', 'HANDOFF', 'FEEDBACK');

CREATE TYPE "scc"."CareOutcomeKind" AS ENUM ('PURCHASE', 'SERVICE_COMPLETION', 'CARE_COMPLETION');

CREATE TYPE "scc"."CareOutcomeState" AS ENUM ('REPORTED', 'CONFIRMED', 'CANCELLED', 'REFUNDED', 'REVERSED', 'UNKNOWN');

CREATE TYPE "scc"."CareAttributionKind" AS ENUM ('PLATFORM_TRACKED', 'OUTSIDE_PLATFORM', 'USER_REPORTED', 'UNKNOWN');

CREATE TYPE "scc"."CareOutcomeSource" AS ENUM ('AFFILIATE_ORDER_LINE', 'INSURANCE_REFERRAL', 'SERVICE_BOOKING', 'SERVICE_RECORD', 'RENEWAL', 'USER_REPORT');

CREATE TABLE "scc"."CareOpportunity" (
  "id" UUID NOT NULL,
  "vehicleId" UUID NOT NULL,
  "periodId" UUID NOT NULL,
  "scheduleId" UUID,
  "expiryId" UUID,
  "cycleKey" TEXT NOT NULL,
  "triggerState" "scc"."CareTriggerState" NOT NULL,
  "eligibility" "scc"."CareEligibility" NOT NULL DEFAULT 'UNKNOWN',
  "triggerVersion" TEXT NOT NULL,
  "dueOn" DATE,
  "dueKm" INTEGER,
  "detectedAt" TIMESTAMPTZ(3) NOT NULL,
  "actualDueAt" TIMESTAMPTZ(3),
  "observationWindowEndsAt" TIMESTAMPTZ(3),
  "eligibilityReasonCode" TEXT,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "CareOpportunity_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "CareOpportunity_vehicleId_periodId_cycleKey_key" ON "scc"."CareOpportunity" ("vehicleId", "periodId", "cycleKey");

CREATE UNIQUE INDEX "CareOpportunity_id_vehicleId_periodId_key" ON "scc"."CareOpportunity" ("id", "vehicleId", "periodId");

CREATE INDEX "CareOpportunity_triggerState_eligibility_actualDueAt_idx" ON "scc"."CareOpportunity" ("triggerState", "eligibility", "actualDueAt");

CREATE INDEX "CareOpportunity_vehicleId_periodId_detectedAt_idx" ON "scc"."CareOpportunity" ("vehicleId", "periodId", "detectedAt");

CREATE TABLE "scc"."RecommendationExposure" (
  "id" UUID NOT NULL,
  "opportunityId" UUID NOT NULL,
  "vehicleId" UUID NOT NULL,
  "periodId" UUID NOT NULL,
  "recommendationId" UUID,
  "recommendationItemId" UUID,
  "insuranceRequestId" UUID,
  "insuranceComparisonItemId" UUID,
  "serviceOfferingId" UUID,
  "eventKey" TEXT NOT NULL,
  "presentedAt" TIMESTAMPTZ(3) NOT NULL,
  "recordedAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "rankingVersion" TEXT NOT NULL,
  "position" INTEGER NOT NULL,
  "channel" TEXT NOT NULL,
  "displayedAmount" DECIMAL(18,2),
  "currency" CHAR(3),
  "presentationVersion" TEXT NOT NULL,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "RecommendationExposure_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "RecommendationExposure_eventKey_key" ON "scc"."RecommendationExposure" ("eventKey");

CREATE UNIQUE INDEX "RecommendationExposure_id_opportunityId_key" ON "scc"."RecommendationExposure" ("id", "opportunityId");

CREATE INDEX "RecommendationExposure_opportunityId_presentedAt_idx" ON "scc"."RecommendationExposure" ("opportunityId", "presentedAt");

CREATE INDEX "RecommendationExposure_rankingVersion_presentedAt_idx" ON "scc"."RecommendationExposure" ("rankingVersion", "presentedAt");

CREATE TABLE "scc"."RecommendationEngagementEvent" (
  "id" UUID NOT NULL,
  "exposureId" UUID NOT NULL,
  "opportunityId" UUID NOT NULL,
  "eventKey" TEXT NOT NULL,
  "kind" "scc"."CareEngagementKind" NOT NULL,
  "occurredAt" TIMESTAMPTZ(3) NOT NULL,
  "recordedAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "reasonCode" TEXT,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "RecommendationEngagementEvent_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "RecommendationEngagementEvent_eventKey_key" ON "scc"."RecommendationEngagementEvent" ("eventKey");

CREATE INDEX "RecommendationEngagementEvent_opportunityId_kind_occurredAt_idx" ON "scc"."RecommendationEngagementEvent" ("opportunityId", "kind", "occurredAt");

CREATE TABLE "scc"."CareOutcome" (
  "id" UUID NOT NULL,
  "opportunityId" UUID NOT NULL,
  "vehicleId" UUID NOT NULL,
  "periodId" UUID NOT NULL,
  "exposureId" UUID,
  "affiliateOrderLineId" UUID,
  "insuranceReferralId" UUID,
  "serviceBookingId" UUID,
  "serviceRecordId" UUID,
  "renewalExpiryId" UUID,
  "source" "scc"."CareOutcomeSource" NOT NULL,
  "kind" "scc"."CareOutcomeKind" NOT NULL,
  "state" "scc"."CareOutcomeState" NOT NULL,
  "attribution" "scc"."CareAttributionKind" NOT NULL DEFAULT 'UNKNOWN',
  "eventKey" TEXT NOT NULL,
  "sourceCorrelationKey" TEXT NOT NULL,
  "attributionVersion" TEXT NOT NULL,
  "evidenceKey" TEXT,
  "occurredAt" TIMESTAMPTZ(3) NOT NULL,
  "observedAt" TIMESTAMPTZ(3) NOT NULL,
  "supersedesOutcomeId" UUID,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "CareOutcome_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "CareOutcome_eventKey_key" ON "scc"."CareOutcome" ("eventKey");

CREATE UNIQUE INDEX "CareOutcome_id_opportunityId_key" ON "scc"."CareOutcome" ("id", "opportunityId");

CREATE INDEX "CareOutcome_opportunityId_state_kind_idx" ON "scc"."CareOutcome" ("opportunityId", "state", "kind");

CREATE INDEX "CareOutcome_source_sourceCorrelationKey_observedAt_idx" ON "scc"."CareOutcome" ("source", "sourceCorrelationKey", "observedAt");

CREATE INDEX "CareOutcome_exposureId_idx" ON "scc"."CareOutcome" ("exposureId");

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "CareOpportunity_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "CareOpportunity_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "CareOpportunity_scheduleId_fkey" FOREIGN KEY ("scheduleId") REFERENCES "scc"."VehicleMaintenanceSchedule" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "CareOpportunity_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_opportunityId_fkey" FOREIGN KEY ("opportunityId") REFERENCES "scc"."CareOpportunity" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_recommendationId_fkey" FOREIGN KEY ("recommendationId") REFERENCES "scc"."Recommendation" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_recommendationItemId_fkey" FOREIGN KEY ("recommendationItemId") REFERENCES "scc"."RecommendationItem" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_insuranceRequestId_fkey" FOREIGN KEY ("insuranceRequestId") REFERENCES "scc"."InsuranceQuoteRequest" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_insuranceComparisonItemId_fkey" FOREIGN KEY ("insuranceComparisonItemId") REFERENCES "scc"."InsuranceComparisonItem" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "RecommendationExposure_serviceOfferingId_fkey" FOREIGN KEY ("serviceOfferingId") REFERENCES "scc"."ServiceOffering" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationEngagementEvent" ADD CONSTRAINT "RecommendationEngagementEvent_exposureId_fkey" FOREIGN KEY ("exposureId") REFERENCES "scc"."RecommendationExposure" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."RecommendationEngagementEvent" ADD CONSTRAINT "RecommendationEngagementEvent_opportunityId_fkey" FOREIGN KEY ("opportunityId") REFERENCES "scc"."CareOpportunity" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_opportunityId_fkey" FOREIGN KEY ("opportunityId") REFERENCES "scc"."CareOpportunity" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_exposureId_fkey" FOREIGN KEY ("exposureId") REFERENCES "scc"."RecommendationExposure" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_affiliateOrderLineId_fkey" FOREIGN KEY ("affiliateOrderLineId") REFERENCES "scc"."AffiliateOrderLine" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_insuranceReferralId_fkey" FOREIGN KEY ("insuranceReferralId") REFERENCES "scc"."InsuranceReferral" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_serviceBookingId_fkey" FOREIGN KEY ("serviceBookingId") REFERENCES "scc"."ServiceBooking" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_renewalExpiryId_fkey" FOREIGN KEY ("renewalExpiryId") REFERENCES "scc"."VehicleDocumentExpiry" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "CareOutcome_supersedesOutcomeId_fkey" FOREIGN KEY ("supersedesOutcomeId") REFERENCES "scc"."CareOutcome" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE UNIQUE INDEX "recommendation_id_vehicle_period_key" ON "scc"."Recommendation" ("id", "vehicleId", "periodId");

CREATE UNIQUE INDEX "recommendation_item_id_parent_key" ON "scc"."RecommendationItem" ("id", "recommendationId");

CREATE UNIQUE INDEX "insurance_request_id_vehicle_period_key" ON "scc"."InsuranceQuoteRequest" ("id", "vehicleId", "periodId");

CREATE UNIQUE INDEX "insurance_comparison_item_id_request_key" ON "scc"."InsuranceComparisonItem" ("id", "requestId");

CREATE UNIQUE INDEX "insurance_referral_id_vehicle_period_key" ON "scc"."InsuranceReferral" ("id", "vehicleId", "periodId");

CREATE UNIQUE INDEX "service_booking_id_vehicle_period_key" ON "scc"."ServiceBooking" ("id", "vehicleId", "periodId");

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "fk_care_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "fk_care_schedule_scope" FOREIGN KEY ("scheduleId", "vehicleId", "periodId") REFERENCES "scc"."VehicleMaintenanceSchedule" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "fk_care_expiry_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId") REFERENCES "scc"."VehicleDocumentExpiry" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOpportunity" ADD CONSTRAINT "ck_care_trigger" CHECK (num_nonnulls("scheduleId","expiryId") = 1 AND ("dueKm" IS NULL OR "dueKm" >= 0) AND ("triggerState" <> 'DUE' OR "actualDueAt" IS NOT NULL) AND ("triggerState" = 'UNKNOWN' OR num_nonnulls("dueOn","dueKm") >= 1) AND ("observationWindowEndsAt" IS NULL OR "actualDueAt" IS NULL OR "observationWindowEndsAt" >= "actualDueAt"));

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "fk_exposure_opportunity_scope" FOREIGN KEY ("opportunityId", "vehicleId", "periodId") REFERENCES "scc"."CareOpportunity" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "fk_exposure_rec_scope" FOREIGN KEY ("recommendationId", "vehicleId", "periodId") REFERENCES "scc"."Recommendation" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "fk_exposure_rec_item" FOREIGN KEY ("recommendationItemId", "recommendationId") REFERENCES "scc"."RecommendationItem" ("id", "recommendationId") ON DELETE RESTRICT;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "fk_exposure_insurance_scope" FOREIGN KEY ("insuranceRequestId", "vehicleId", "periodId") REFERENCES "scc"."InsuranceQuoteRequest" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "fk_exposure_insurance_item" FOREIGN KEY ("insuranceComparisonItemId", "insuranceRequestId") REFERENCES "scc"."InsuranceComparisonItem" ("id", "requestId") ON DELETE RESTRICT;

ALTER TABLE "scc"."RecommendationExposure" ADD CONSTRAINT "ck_exposure_target" CHECK (num_nonnulls("recommendationItemId","insuranceComparisonItemId","serviceOfferingId") = 1 AND ("recommendationId" IS NULL) = ("recommendationItemId" IS NULL) AND ("insuranceRequestId" IS NULL) = ("insuranceComparisonItemId" IS NULL) AND position > 0 AND ("displayedAmount" IS NULL) = (currency IS NULL) AND ("displayedAmount" IS NULL OR "displayedAmount" >= 0) AND "recordedAt" >= "presentedAt");

ALTER TABLE "scc"."RecommendationEngagementEvent" ADD CONSTRAINT "fk_engagement_exposure_scope" FOREIGN KEY ("exposureId", "opportunityId") REFERENCES "scc"."RecommendationExposure" ("id", "opportunityId") ON DELETE RESTRICT;

ALTER TABLE "scc"."RecommendationEngagementEvent" ADD CONSTRAINT "ck_engagement_times" CHECK ("recordedAt" >= "occurredAt");

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_opportunity_scope" FOREIGN KEY ("opportunityId", "vehicleId", "periodId") REFERENCES "scc"."CareOpportunity" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_exposure_scope" FOREIGN KEY ("exposureId", "opportunityId") REFERENCES "scc"."RecommendationExposure" ("id", "opportunityId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_insuranceReferralId_scope" FOREIGN KEY ("insuranceReferralId", "vehicleId", "periodId") REFERENCES "scc"."InsuranceReferral" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_serviceBookingId_scope" FOREIGN KEY ("serviceBookingId", "vehicleId", "periodId") REFERENCES "scc"."ServiceBooking" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_serviceRecordId_scope" FOREIGN KEY ("serviceRecordId", "vehicleId", "periodId") REFERENCES "scc"."ServiceRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_renewalExpiryId_scope" FOREIGN KEY ("renewalExpiryId", "vehicleId", "periodId") REFERENCES "scc"."VehicleDocumentExpiry" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "fk_outcome_supersedes" FOREIGN KEY ("supersedesOutcomeId", "opportunityId") REFERENCES "scc"."CareOutcome" ("id", "opportunityId") ON DELETE RESTRICT;

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "ck_outcome_source" CHECK ((source='USER_REPORT' AND num_nonnulls("affiliateOrderLineId","insuranceReferralId","serviceBookingId","serviceRecordId","renewalExpiryId")=0) OR (num_nonnulls("affiliateOrderLineId","insuranceReferralId","serviceBookingId","serviceRecordId","renewalExpiryId")=1 AND ((source='AFFILIATE_ORDER_LINE' AND "affiliateOrderLineId" IS NOT NULL) OR (source='INSURANCE_REFERRAL' AND "insuranceReferralId" IS NOT NULL) OR (source='SERVICE_BOOKING' AND "serviceBookingId" IS NOT NULL) OR (source='SERVICE_RECORD' AND "serviceRecordId" IS NOT NULL) OR (source='RENEWAL' AND "renewalExpiryId" IS NOT NULL))));

ALTER TABLE "scc"."CareOutcome" ADD CONSTRAINT "ck_outcome_attribution" CHECK (("attribution" <> 'PLATFORM_TRACKED' OR ("exposureId" IS NOT NULL AND "evidenceKey" IS NOT NULL AND source <> 'USER_REPORT')) AND (source <> 'USER_REPORT' OR state <> 'CONFIRMED') AND ("supersedesOutcomeId" IS NULL OR "supersedesOutcomeId" <> id) AND "observedAt" >= "occurredAt");

ALTER TABLE "scc"."CareOpportunity" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE "scc"."CareOpportunity" FROM PUBLIC;
ALTER TABLE "scc"."RecommendationExposure" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE "scc"."RecommendationExposure" FROM PUBLIC;
ALTER TABLE "scc"."RecommendationEngagementEvent" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE "scc"."RecommendationEngagementEvent" FROM PUBLIC;
ALTER TABLE "scc"."CareOutcome" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE "scc"."CareOutcome" FROM PUBLIC;
DO $$
DECLARE r text; t text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=r) THEN
   FOREACH t IN ARRAY ARRAY['CareOpportunity','RecommendationExposure','RecommendationEngagementEvent','CareOutcome'] LOOP
    EXECUTE format('REVOKE ALL ON TABLE scc.%I FROM %I',t,r);
   END LOOP;
  END IF;
 END LOOP;
END $$;

COMMIT;
