-- A00 additive insurance schema, no activation or seed data.
BEGIN;

CREATE TYPE "scc"."InsurancePartnerKind" AS ENUM ('INSURER', 'BROKER', 'OTHER');

CREATE TYPE "scc"."InsuranceAgreementState" AS ENUM ('DRAFT', 'AUTHORIZED', 'SUSPENDED', 'ENDED');

CREATE TYPE "scc"."InsuranceQuoteState" AS ENUM ('DRAFT', 'AVAILABLE', 'WITHDRAWN', 'EXPIRED');

CREATE TYPE "scc"."InsuranceRequestState" AS ENUM ('DRAFT', 'REQUESTED', 'COMPLETED', 'CANCELLED');

CREATE TYPE "scc"."InsuranceReferralState" AS ENUM ('DRAFT', 'REFERRED', 'CONVERTED', 'CANCELLED');

CREATE TYPE "scc"."InsuranceCommissionState" AS ENUM ('ESTIMATED', 'PENDING', 'APPROVED', 'REVERSED');

CREATE TABLE "scc"."InsuranceCommercePartner" (
  "id" UUID NOT NULL,
  "code" TEXT NOT NULL,
  "displayName" TEXT NOT NULL,
  "kind" "scc"."InsurancePartnerKind" NOT NULL DEFAULT 'OTHER',
  "providerId" UUID,
  "licenseReference" TEXT,
  "licenseScope" TEXT,
  "licenseExpiresOn" DATE,
  "licenseEvidenceId" UUID,
  "licenseVerifiedAt" TIMESTAMPTZ(3),
  "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceCommercePartner_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceCommercePartner_code_key" ON "scc"."InsuranceCommercePartner" ("code");

CREATE INDEX "InsuranceCommercePartner_status_licenseExpiresOn_idx" ON "scc"."InsuranceCommercePartner" ("status", "licenseExpiresOn");

CREATE TABLE "scc"."InsurancePartnerAgreement" (
  "id" UUID NOT NULL,
  "partnerId" UUID NOT NULL,
  "version" INTEGER NOT NULL,
  "channel" TEXT NOT NULL,
  "state" "scc"."InsuranceAgreementState" NOT NULL DEFAULT 'DRAFT',
  "effectiveFrom" DATE,
  "effectiveTo" DATE,
  "evidenceId" UUID,
  "authorizedById" UUID,
  "authorizedAt" TIMESTAMPTZ(3),
  "quoteDistributionAllowed" BOOLEAN NOT NULL DEFAULT false,
  "referralAllowed" BOOLEAN NOT NULL DEFAULT false,
  "dataSharingAllowed" BOOLEAN NOT NULL DEFAULT false,
  "remunerationAllowed" BOOLEAN NOT NULL DEFAULT false,
  "remunerationTerms" TEXT,
  "approvedLandingUrl" TEXT,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsurancePartnerAgreement_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsurancePartnerAgreement_partnerId_version_key" ON "scc"."InsurancePartnerAgreement" ("partnerId", "version");

CREATE UNIQUE INDEX "InsurancePartnerAgreement_id_partnerId_key" ON "scc"."InsurancePartnerAgreement" ("id", "partnerId");

CREATE INDEX "InsurancePartnerAgreement_partnerId_state_effectiveTo_idx" ON "scc"."InsurancePartnerAgreement" ("partnerId", "state", "effectiveTo");

CREATE TABLE "scc"."InsurancePlan" (
  "id" UUID NOT NULL,
  "providerId" UUID NOT NULL,
  "code" TEXT NOT NULL,
  "version" INTEGER NOT NULL,
  "type" "scc"."VehicleComplianceType" NOT NULL,
  "name" TEXT NOT NULL,
  "coverageClass" TEXT,
  "terms" JSONB NOT NULL,
  "evidenceId" UUID NOT NULL,
  "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
  "effectiveFrom" DATE,
  "effectiveTo" DATE,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsurancePlan_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsurancePlan_providerId_code_version_key" ON "scc"."InsurancePlan" ("providerId", "code", "version");

CREATE UNIQUE INDEX "InsurancePlan_id_type_key" ON "scc"."InsurancePlan" ("id", "type");

CREATE INDEX "InsurancePlan_type_status_idx" ON "scc"."InsurancePlan" ("type", "status");

CREATE TABLE "scc"."InsuranceQuoteRequest" (
  "id" UUID NOT NULL,
  "vehicleId" UUID NOT NULL,
  "periodId" UUID NOT NULL,
  "requesterId" UUID NOT NULL,
  "type" "scc"."VehicleComplianceType" NOT NULL,
  "desiredStartOn" DATE,
  "renewalExpiryId" UUID,
  "coverageNeeds" JSONB,
  "state" "scc"."InsuranceRequestState" NOT NULL DEFAULT 'DRAFT',
  "idempotencyKey" TEXT NOT NULL,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceQuoteRequest_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceQuoteRequest_requesterId_idempotencyKey_key" ON "scc"."InsuranceQuoteRequest" ("requesterId", "idempotencyKey");

CREATE UNIQUE INDEX "InsuranceQuoteRequest_id_vehicleId_periodId_type_requ_de64ba8a" ON "scc"."InsuranceQuoteRequest" ("id", "vehicleId", "periodId", "type", "requesterId");

CREATE UNIQUE INDEX "InsuranceQuoteRequest_id_type_key" ON "scc"."InsuranceQuoteRequest" ("id", "type");

CREATE INDEX "InsuranceQuoteRequest_vehicleId_periodId_state_idx" ON "scc"."InsuranceQuoteRequest" ("vehicleId", "periodId", "state");

CREATE TABLE "scc"."InsuranceQuote" (
  "id" UUID NOT NULL,
  "requestId" UUID NOT NULL,
  "partnerId" UUID NOT NULL,
  "agreementId" UUID NOT NULL,
  "planId" UUID NOT NULL,
  "type" "scc"."VehicleComplianceType" NOT NULL,
  "externalQuoteKey" TEXT NOT NULL,
  "premium" DECIMAL(18,2) NOT NULL,
  "currency" CHAR(3) NOT NULL DEFAULT 'THB',
  "insuredAmount" DECIMAL(18,2),
  "deductible" DECIMAL(18,2),
  "coverageFrom" DATE,
  "coverageTo" DATE,
  "observedAt" TIMESTAMPTZ(3) NOT NULL,
  "expiresAt" TIMESTAMPTZ(3) NOT NULL,
  "termsSnapshot" JSONB NOT NULL,
  "evidenceId" UUID NOT NULL,
  "state" "scc"."InsuranceQuoteState" NOT NULL DEFAULT 'DRAFT',
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceQuote_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceQuote_partnerId_externalQuoteKey_key" ON "scc"."InsuranceQuote" ("partnerId", "externalQuoteKey");

CREATE UNIQUE INDEX "InsuranceQuote_id_requestId_key" ON "scc"."InsuranceQuote" ("id", "requestId");

CREATE UNIQUE INDEX "InsuranceQuote_id_requestId_partnerId_agreementId_key" ON "scc"."InsuranceQuote" ("id", "requestId", "partnerId", "agreementId");

CREATE INDEX "InsuranceQuote_requestId_state_expiresAt_idx" ON "scc"."InsuranceQuote" ("requestId", "state", "expiresAt");

CREATE TABLE "scc"."InsuranceComparisonSession" (
  "id" UUID NOT NULL,
  "requestId" UUID NOT NULL,
  "criteriaVersion" TEXT NOT NULL,
  "criteria" JSONB NOT NULL,
  "evaluatedAt" TIMESTAMPTZ(3) NOT NULL,
  "marketScopeNote" TEXT NOT NULL,
  "commercialDisclosureVersion" TEXT NOT NULL,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceComparisonSession_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceComparisonSession_id_requestId_key" ON "scc"."InsuranceComparisonSession" ("id", "requestId");

CREATE INDEX "InsuranceComparisonSession_requestId_evaluatedAt_idx" ON "scc"."InsuranceComparisonSession" ("requestId", "evaluatedAt");

CREATE TABLE "scc"."InsuranceComparisonItem" (
  "id" UUID NOT NULL,
  "sessionId" UUID NOT NULL,
  "requestId" UUID NOT NULL,
  "quoteId" UUID NOT NULL,
  "rank" INTEGER NOT NULL,
  "rationale" TEXT NOT NULL,
  "limitations" TEXT,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceComparisonItem_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceComparisonItem_sessionId_rank_key" ON "scc"."InsuranceComparisonItem" ("sessionId", "rank");

CREATE UNIQUE INDEX "InsuranceComparisonItem_sessionId_quoteId_key" ON "scc"."InsuranceComparisonItem" ("sessionId", "quoteId");

CREATE TABLE "scc"."InsuranceReferral" (
  "id" UUID NOT NULL,
  "requestId" UUID NOT NULL,
  "quoteId" UUID NOT NULL,
  "partnerId" UUID NOT NULL,
  "agreementId" UUID NOT NULL,
  "requesterId" UUID NOT NULL,
  "vehicleId" UUID NOT NULL,
  "periodId" UUID NOT NULL,
  "type" "scc"."VehicleComplianceType" NOT NULL,
  "consentId" UUID,
  "sharesPersonalData" BOOLEAN NOT NULL DEFAULT false,
  "trackingCode" TEXT NOT NULL,
  "disclosureVersion" TEXT NOT NULL,
  "state" "scc"."InsuranceReferralState" NOT NULL DEFAULT 'DRAFT',
  "referredAt" TIMESTAMPTZ(3),
  "convertedAt" TIMESTAMPTZ(3),
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceReferral_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceReferral_trackingCode_key" ON "scc"."InsuranceReferral" ("trackingCode");

CREATE UNIQUE INDEX "InsuranceReferral_id_partnerId_agreementId_key" ON "scc"."InsuranceReferral" ("id", "partnerId", "agreementId");

CREATE INDEX "InsuranceReferral_requesterId_state_idx" ON "scc"."InsuranceReferral" ("requesterId", "state");

CREATE INDEX "InsuranceReferral_partnerId_state_idx" ON "scc"."InsuranceReferral" ("partnerId", "state");

CREATE TABLE "scc"."InsuranceCommissionEvent" (
  "id" UUID NOT NULL,
  "referralId" UUID NOT NULL,
  "partnerId" UUID NOT NULL,
  "agreementId" UUID NOT NULL,
  "externalEventKey" TEXT NOT NULL,
  "state" "scc"."InsuranceCommissionState" NOT NULL,
  "amount" DECIMAL(18,2) NOT NULL,
  "currency" CHAR(3) NOT NULL DEFAULT 'THB',
  "occurredAt" TIMESTAMPTZ(3) NOT NULL,
  "reversesEventId" UUID,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceCommissionEvent_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceCommissionEvent_partnerId_externalEventKey_key" ON "scc"."InsuranceCommissionEvent" ("partnerId", "externalEventKey");

CREATE UNIQUE INDEX "InsuranceCommissionEvent_id_partnerId_currency_key" ON "scc"."InsuranceCommissionEvent" ("id", "partnerId", "currency");

CREATE UNIQUE INDEX "InsuranceCommissionEvent_id_referralId_partnerId_agre_bd75b0fd" ON "scc"."InsuranceCommissionEvent" ("id", "referralId", "partnerId", "agreementId", "currency");

CREATE INDEX "InsuranceCommissionEvent_partnerId_state_occurredAt_idx" ON "scc"."InsuranceCommissionEvent" ("partnerId", "state", "occurredAt");

CREATE TABLE "scc"."InsuranceCommissionPayout" (
  "id" UUID NOT NULL,
  "partnerId" UUID NOT NULL,
  "externalPayoutKey" TEXT NOT NULL,
  "amount" DECIMAL(18,2) NOT NULL,
  "currency" CHAR(3) NOT NULL DEFAULT 'THB',
  "status" "scc"."PayoutStatus" NOT NULL,
  "paidAt" TIMESTAMPTZ(3),
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsuranceCommissionPayout_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsuranceCommissionPayout_partnerId_externalPayoutKey_key" ON "scc"."InsuranceCommissionPayout" ("partnerId", "externalPayoutKey");

CREATE UNIQUE INDEX "InsuranceCommissionPayout_id_partnerId_currency_key" ON "scc"."InsuranceCommissionPayout" ("id", "partnerId", "currency");

CREATE INDEX "InsuranceCommissionPayout_partnerId_status_paidAt_idx" ON "scc"."InsuranceCommissionPayout" ("partnerId", "status", "paidAt");

CREATE TABLE "scc"."InsurancePayoutAllocation" (
  "id" UUID NOT NULL,
  "payoutId" UUID NOT NULL,
  "commissionEventId" UUID NOT NULL,
  "partnerId" UUID NOT NULL,
  "amount" DECIMAL(18,2) NOT NULL,
  "currency" CHAR(3) NOT NULL DEFAULT 'THB',
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "InsurancePayoutAllocation_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "InsurancePayoutAllocation_payoutId_commissionEventId_key" ON "scc"."InsurancePayoutAllocation" ("payoutId", "commissionEventId");

ALTER TABLE "scc"."InsuranceCommercePartner" ADD CONSTRAINT "InsuranceCommercePartner_providerId_fkey" FOREIGN KEY ("providerId") REFERENCES "scc"."InsuranceProvider" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceCommercePartner" ADD CONSTRAINT "InsuranceCommercePartner_licenseEvidenceId_fkey" FOREIGN KEY ("licenseEvidenceId") REFERENCES "scc"."EvidenceSource" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePartnerAgreement" ADD CONSTRAINT "InsurancePartnerAgreement_partnerId_fkey" FOREIGN KEY ("partnerId") REFERENCES "scc"."InsuranceCommercePartner" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePartnerAgreement" ADD CONSTRAINT "InsurancePartnerAgreement_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePartnerAgreement" ADD CONSTRAINT "InsurancePartnerAgreement_authorizedById_fkey" FOREIGN KEY ("authorizedById") REFERENCES "scc"."PlatformOperator" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePlan" ADD CONSTRAINT "InsurancePlan_providerId_fkey" FOREIGN KEY ("providerId") REFERENCES "scc"."InsuranceProvider" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePlan" ADD CONSTRAINT "InsurancePlan_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "InsuranceQuoteRequest_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "InsuranceQuoteRequest_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "InsuranceQuoteRequest_requesterId_fkey" FOREIGN KEY ("requesterId") REFERENCES "scc"."AppUser" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "InsuranceQuoteRequest_renewalExpiryId_fkey" FOREIGN KEY ("renewalExpiryId") REFERENCES "scc"."VehicleDocumentExpiry" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "InsuranceQuote_requestId_fkey" FOREIGN KEY ("requestId") REFERENCES "scc"."InsuranceQuoteRequest" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "InsuranceQuote_partnerId_fkey" FOREIGN KEY ("partnerId") REFERENCES "scc"."InsuranceCommercePartner" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "InsuranceQuote_agreementId_fkey" FOREIGN KEY ("agreementId") REFERENCES "scc"."InsurancePartnerAgreement" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "InsuranceQuote_planId_fkey" FOREIGN KEY ("planId") REFERENCES "scc"."InsurancePlan" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "InsuranceQuote_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceComparisonSession" ADD CONSTRAINT "InsuranceComparisonSession_requestId_fkey" FOREIGN KEY ("requestId") REFERENCES "scc"."InsuranceQuoteRequest" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceComparisonItem" ADD CONSTRAINT "InsuranceComparisonItem_sessionId_fkey" FOREIGN KEY ("sessionId") REFERENCES "scc"."InsuranceComparisonSession" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceComparisonItem" ADD CONSTRAINT "InsuranceComparisonItem_requestId_fkey" FOREIGN KEY ("requestId") REFERENCES "scc"."InsuranceQuoteRequest" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceComparisonItem" ADD CONSTRAINT "InsuranceComparisonItem_quoteId_fkey" FOREIGN KEY ("quoteId") REFERENCES "scc"."InsuranceQuote" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_requestId_fkey" FOREIGN KEY ("requestId") REFERENCES "scc"."InsuranceQuoteRequest" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_quoteId_fkey" FOREIGN KEY ("quoteId") REFERENCES "scc"."InsuranceQuote" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_partnerId_fkey" FOREIGN KEY ("partnerId") REFERENCES "scc"."InsuranceCommercePartner" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_agreementId_fkey" FOREIGN KEY ("agreementId") REFERENCES "scc"."InsurancePartnerAgreement" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_requesterId_fkey" FOREIGN KEY ("requesterId") REFERENCES "scc"."AppUser" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "InsuranceReferral_consentId_fkey" FOREIGN KEY ("consentId") REFERENCES "scc"."Consent" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "InsuranceCommissionEvent_referralId_fkey" FOREIGN KEY ("referralId") REFERENCES "scc"."InsuranceReferral" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "InsuranceCommissionEvent_partnerId_fkey" FOREIGN KEY ("partnerId") REFERENCES "scc"."InsuranceCommercePartner" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "InsuranceCommissionEvent_agreementId_fkey" FOREIGN KEY ("agreementId") REFERENCES "scc"."InsurancePartnerAgreement" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "InsuranceCommissionEvent_reversesEventId_fkey" FOREIGN KEY ("reversesEventId") REFERENCES "scc"."InsuranceCommissionEvent" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsuranceCommissionPayout" ADD CONSTRAINT "InsuranceCommissionPayout_partnerId_fkey" FOREIGN KEY ("partnerId") REFERENCES "scc"."InsuranceCommercePartner" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePayoutAllocation" ADD CONSTRAINT "InsurancePayoutAllocation_payoutId_fkey" FOREIGN KEY ("payoutId") REFERENCES "scc"."InsuranceCommissionPayout" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePayoutAllocation" ADD CONSTRAINT "InsurancePayoutAllocation_commissionEventId_fkey" FOREIGN KEY ("commissionEventId") REFERENCES "scc"."InsuranceCommissionEvent" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."InsurancePayoutAllocation" ADD CONSTRAINT "InsurancePayoutAllocation_partnerId_fkey" FOREIGN KEY ("partnerId") REFERENCES "scc"."InsuranceCommercePartner" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE UNIQUE INDEX "consent_id_user_key" ON "scc"."Consent" ("id", "userId");

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "fk_iqr_period" FOREIGN KEY ("periodId", "vehicleId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "fk_iqr_expiry" FOREIGN KEY ("renewalExpiryId", "vehicleId", "periodId", "type") REFERENCES "scc"."VehicleDocumentExpiry" ("id", "vehicleId", "periodId", "type") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "fk_iq_request_type" FOREIGN KEY ("requestId", "type") REFERENCES "scc"."InsuranceQuoteRequest" ("id", "type") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "fk_iq_plan_type" FOREIGN KEY ("planId", "type") REFERENCES "scc"."InsurancePlan" ("id", "type") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "fk_iq_agreement_partner" FOREIGN KEY ("agreementId", "partnerId") REFERENCES "scc"."InsurancePartnerAgreement" ("id", "partnerId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceComparisonItem" ADD CONSTRAINT "fk_ici_session" FOREIGN KEY ("sessionId", "requestId") REFERENCES "scc"."InsuranceComparisonSession" ("id", "requestId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceComparisonItem" ADD CONSTRAINT "fk_ici_quote" FOREIGN KEY ("quoteId", "requestId") REFERENCES "scc"."InsuranceQuote" ("id", "requestId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "fk_ir_request" FOREIGN KEY ("requestId", "vehicleId", "periodId", "type", "requesterId") REFERENCES "scc"."InsuranceQuoteRequest" ("id", "vehicleId", "periodId", "type", "requesterId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "fk_ir_quote" FOREIGN KEY ("quoteId", "requestId", "partnerId", "agreementId") REFERENCES "scc"."InsuranceQuote" ("id", "requestId", "partnerId", "agreementId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "fk_ir_consent" FOREIGN KEY ("consentId", "requesterId") REFERENCES "scc"."Consent" ("id", "userId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "fk_ice_referral" FOREIGN KEY ("referralId", "partnerId", "agreementId") REFERENCES "scc"."InsuranceReferral" ("id", "partnerId", "agreementId") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "fk_ice_reverse" FOREIGN KEY ("reversesEventId", "referralId", "partnerId", "agreementId", "currency") REFERENCES "scc"."InsuranceCommissionEvent" ("id", "referralId", "partnerId", "agreementId", "currency") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsurancePayoutAllocation" ADD CONSTRAINT "fk_ialloc_payout" FOREIGN KEY ("payoutId", "partnerId", "currency") REFERENCES "scc"."InsuranceCommissionPayout" ("id", "partnerId", "currency") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsurancePayoutAllocation" ADD CONSTRAINT "fk_ialloc_event" FOREIGN KEY ("commissionEventId", "partnerId", "currency") REFERENCES "scc"."InsuranceCommissionEvent" ("id", "partnerId", "currency") ON DELETE RESTRICT;

ALTER TABLE "scc"."InsuranceCommercePartner" ADD CONSTRAINT "ck_icp_license" CHECK ("status" <> 'ACTIVE' OR ("licenseReference" IS NOT NULL AND "licenseScope" IS NOT NULL AND "licenseEvidenceId" IS NOT NULL AND "licenseVerifiedAt" IS NOT NULL));

ALTER TABLE "scc"."InsurancePartnerAgreement" ADD CONSTRAINT "ck_iag_version" CHECK ("version" > 0 AND ("effectiveFrom" IS NULL OR "effectiveTo" IS NULL OR "effectiveFrom" <= "effectiveTo"));

ALTER TABLE "scc"."InsurancePartnerAgreement" ADD CONSTRAINT "ck_iag_authorized" CHECK ("state" <> 'AUTHORIZED' OR ("effectiveFrom" IS NOT NULL AND "evidenceId" IS NOT NULL AND "authorizedById" IS NOT NULL AND "authorizedAt" IS NOT NULL AND (NOT "referralAllowed" OR "approvedLandingUrl" IS NOT NULL) AND (NOT "remunerationAllowed" OR "remunerationTerms" IS NOT NULL)));

ALTER TABLE "scc"."InsurancePlan" ADD CONSTRAINT "ck_ip_type" CHECK ("type" IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') AND "version" > 0 AND ("effectiveFrom" IS NULL OR "effectiveTo" IS NULL OR "effectiveFrom" <= "effectiveTo"));

ALTER TABLE "scc"."InsuranceQuoteRequest" ADD CONSTRAINT "ck_iqr_type" CHECK ("type" IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE'));

ALTER TABLE "scc"."InsuranceQuote" ADD CONSTRAINT "ck_iq_amount_dates" CHECK ("premium" >= 0 AND ("insuredAmount" IS NULL OR "insuredAmount" >= 0) AND ("deductible" IS NULL OR "deductible" >= 0) AND "expiresAt" > "observedAt" AND ("coverageFrom" IS NULL OR "coverageTo" IS NULL OR "coverageFrom" <= "coverageTo"));

ALTER TABLE "scc"."InsuranceComparisonItem" ADD CONSTRAINT "ck_ici_rank" CHECK ("rank" > 0);

ALTER TABLE "scc"."InsuranceReferral" ADD CONSTRAINT "ck_ir_consent" CHECK ((NOT "sharesPersonalData" OR "consentId" IS NOT NULL) AND length(trim("disclosureVersion")) > 0 AND ("state" NOT IN ('REFERRED','CONVERTED') OR "referredAt" IS NOT NULL) AND ("state" <> 'CONVERTED' OR ("convertedAt" IS NOT NULL AND "convertedAt" >= "referredAt")));

ALTER TABLE "scc"."InsuranceCommissionEvent" ADD CONSTRAINT "ck_ice_reversal" CHECK (("state" = 'REVERSED' AND "amount" < 0 AND "reversesEventId" IS NOT NULL AND "reversesEventId" <> "id") OR ("state" <> 'REVERSED' AND "amount" >= 0 AND "reversesEventId" IS NULL));

ALTER TABLE "scc"."InsuranceCommissionPayout" ADD CONSTRAINT "ck_icpay_amount" CHECK ("amount" > 0 AND ("status" <> 'PAID' OR "paidAt" IS NOT NULL));

ALTER TABLE "scc"."InsurancePayoutAllocation" ADD CONSTRAINT "ck_ialloc_amount" CHECK ("amount" > 0);

COMMIT;
