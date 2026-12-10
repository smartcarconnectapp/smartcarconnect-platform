-- CreateSchema
CREATE SCHEMA IF NOT EXISTS "scc";

-- CreateEnum
CREATE TYPE "scc"."UserStatus" AS ENUM ('ACTIVE', 'DISABLED', 'DELETED');

-- CreateEnum
CREATE TYPE "scc"."GarageKind" AS ENUM ('PERSONAL', 'FAMILY', 'ORGANIZATION');

-- CreateEnum
CREATE TYPE "scc"."AccessRole" AS ENUM ('OWNER', 'EDITOR', 'VIEWER');

-- CreateEnum
CREATE TYPE "scc"."MembershipStatus" AS ENUM ('ACTIVE', 'REVOKED');

-- CreateEnum
CREATE TYPE "scc"."CatalogStatus" AS ENUM ('DRAFT', 'ACTIVE', 'RETIRED');

-- CreateEnum
CREATE TYPE "scc"."VehicleStatus" AS ENUM ('ACTIVE', 'ARCHIVED', 'TRANSFERRED');

-- CreateEnum
CREATE TYPE "scc"."ObservationSource" AS ENUM ('MANUAL', 'RECEIPT', 'IMPORT', 'SENSOR', 'CALCULATED');

-- CreateEnum
CREATE TYPE "scc"."VerificationStatus" AS ENUM ('UNVERIFIED', 'VERIFIED', 'REJECTED');

-- CreateEnum
CREATE TYPE "scc"."ExpenseKind" AS ENUM ('GENERAL', 'FUEL', 'CHARGING', 'SERVICE', 'COMPLIANCE');

-- CreateEnum
CREATE TYPE "scc"."RecordStatus" AS ENUM ('ACTIVE', 'VOIDED', 'ARCHIVED');

-- CreateEnum
CREATE TYPE "scc"."CostComponent" AS ENUM ('PRINCIPAL', 'INTEREST', 'OTHER');

-- CreateEnum
CREATE TYPE "scc"."PartKind" AS ENUM ('OEM', 'AFTERMARKET', 'UNKNOWN');

-- CreateEnum
CREATE TYPE "scc"."ServiceLineType" AS ENUM ('PART', 'LABOR', 'OTHER');

-- CreateEnum
CREATE TYPE "scc"."MaintenanceTrigger" AS ENUM ('DISTANCE', 'TIME', 'EITHER', 'CONDITION');

-- CreateEnum
CREATE TYPE "scc"."MaintenanceState" AS ENUM ('UNKNOWN', 'NOT_DUE', 'DUE_SOON', 'DUE', 'INSPECT');

-- CreateEnum
CREATE TYPE "scc"."NotificationChannel" AS ENUM ('IN_APP', 'WEB_PUSH', 'LINE', 'EMAIL');

-- CreateEnum
CREATE TYPE "scc"."ReminderState" AS ENUM ('PENDING', 'SENT', 'CANCELLED');

-- CreateEnum
CREATE TYPE "scc"."DeliveryState" AS ENUM ('PENDING', 'SENT', 'FAILED');

-- CreateEnum
CREATE TYPE "scc"."OfferAvailability" AS ENUM ('UNKNOWN', 'AVAILABLE', 'UNAVAILABLE');

-- CreateEnum
CREATE TYPE "scc"."CommissionStatus" AS ENUM ('ESTIMATED', 'PENDING', 'APPROVED', 'REVERSED', 'PAID');

-- CreateEnum
CREATE TYPE "scc"."PayoutStatus" AS ENUM ('PENDING', 'PAID', 'REVERSED');

-- CreateEnum
CREATE TYPE "scc"."ExtractionKind" AS ENUM ('RECEIPT', 'ODOMETER', 'VOICE');

-- CreateEnum
CREATE TYPE "scc"."ExtractionState" AS ENUM ('PENDING', 'REVIEWED', 'ACCEPTED', 'REJECTED', 'FAILED');

-- CreateEnum
CREATE TYPE "scc"."BookingStatus" AS ENUM ('REQUESTED', 'CONFIRMED', 'CANCELLED', 'COMPLETED');

-- CreateEnum
CREATE TYPE "scc"."TransferState" AS ENUM ('DRAFT', 'PENDING', 'ACCEPTED', 'COMPLETED', 'CANCELLED', 'EXPIRED');

-- CreateEnum
CREATE TYPE "scc"."RequestState" AS ENUM ('PENDING', 'PROCESSING', 'COMPLETED', 'FAILED', 'CANCELLED');

-- CreateEnum
CREATE TYPE "scc"."PlatformOperatorState" AS ENUM ('INVITED', 'ACTIVE', 'SUSPENDED', 'REVOKED');

-- CreateEnum
CREATE TYPE "scc"."PlatformAuthorityKind" AS ENUM ('OWNER', 'STAFF');

-- CreateEnum
CREATE TYPE "scc"."PlatformAssignmentState" AS ENUM ('ACTIVE', 'REVOKED');

-- CreateEnum
CREATE TYPE "scc"."PlatformTransferState" AS ENUM ('PENDING', 'ACCEPTED', 'COMPLETED', 'CANCELLED', 'EXPIRED');

-- CreateEnum
CREATE TYPE "scc"."PlatformEnvironment" AS ENUM ('DEV', 'STAGING', 'PRODUCTION');

-- CreateEnum
CREATE TYPE "scc"."PlatformReleaseState" AS ENUM ('DRAFT', 'SCHEDULED', 'ACTIVE', 'PAUSED', 'RETIRED');

-- CreateEnum
CREATE TYPE "scc"."PlatformReviewState" AS ENUM ('PENDING', 'APPROVED', 'REJECTED', 'WITHDRAWN');

-- CreateEnum
CREATE TYPE "scc"."SupportCaseState" AS ENUM ('OPEN', 'IN_PROGRESS', 'RESOLVED', 'CLOSED');

-- CreateEnum
CREATE TYPE "scc"."SupportAccessScope" AS ENUM ('VEHICLE_METADATA', 'SERVICE_HISTORY', 'EXPENSE_SUMMARY', 'ATTACHMENT_METADATA');

-- CreateEnum
CREATE TYPE "scc"."SupportGrantState" AS ENUM ('PENDING', 'ACTIVE', 'REVOKED');

-- CreateEnum
CREATE TYPE "scc"."PlatformCostState" AS ENUM ('DRAFT', 'INCURRED', 'PAID', 'VOIDED');

-- CreateEnum
CREATE TYPE "scc"."PlatformIncidentState" AS ENUM ('OPEN', 'INVESTIGATING', 'MITIGATED', 'RESOLVED');

-- CreateEnum
CREATE TYPE "scc"."PlatformContentState" AS ENUM ('DRAFT', 'PUBLISHED', 'ARCHIVED');

-- CreateEnum
CREATE TYPE "scc"."VehicleComplianceType" AS ENUM ('ROAD_TAX', 'COMPULSORY_INSURANCE', 'VOLUNTARY_INSURANCE', 'INSPECTION', 'OTHER');

-- CreateEnum
CREATE TYPE "scc"."VehicleInspectionOutcome" AS ENUM ('UNKNOWN', 'PASSED', 'FAILED');

-- CreateTable
CREATE TABLE "scc"."AppUser" (
    "id" UUID NOT NULL,
    "authSubject" UUID,
    "displayName" TEXT,
    "locale" TEXT NOT NULL DEFAULT 'th-TH',
    "status" "scc"."UserStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "AppUser_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."UserPreference" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "lastVehicleId" UUID,
    "timezone" TEXT NOT NULL DEFAULT 'Asia/Bangkok',
    "locale" TEXT NOT NULL DEFAULT 'th-TH',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "UserPreference_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Consent" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "purpose" TEXT NOT NULL,
    "policyVersion" TEXT NOT NULL,
    "grantedAt" TIMESTAMPTZ(3) NOT NULL,
    "revokedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Consent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Garage" (
    "id" UUID NOT NULL,
    "kind" "scc"."GarageKind" NOT NULL,
    "name" TEXT NOT NULL,
    "createdById" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Garage_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."GarageMembership" (
    "id" UUID NOT NULL,
    "garageId" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "role" "scc"."AccessRole" NOT NULL,
    "status" "scc"."MembershipStatus" NOT NULL DEFAULT 'ACTIVE',
    "revokedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "GarageMembership_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleMake" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleMake_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleModel" (
    "id" UUID NOT NULL,
    "makeId" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleModel_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Engine" (
    "id" UUID NOT NULL,
    "makeId" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "fuelType" TEXT,
    "displacementCc" INTEGER,
    "description" TEXT,
    "evidenceId" UUID,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Engine_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleVariant" (
    "id" UUID NOT NULL,
    "modelId" UUID NOT NULL,
    "engineId" UUID,
    "code" TEXT NOT NULL,
    "market" TEXT NOT NULL,
    "yearFrom" INTEGER,
    "yearTo" INTEGER,
    "transmission" TEXT,
    "drivetrain" TEXT,
    "bodyType" TEXT,
    "energyType" TEXT,
    "evidenceId" UUID,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleVariant_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Vehicle" (
    "id" UUID NOT NULL,
    "garageId" UUID NOT NULL,
    "makeId" UUID,
    "modelId" UUID,
    "variantId" UUID,
    "modelYear" INTEGER,
    "nickname" TEXT,
    "status" "scc"."VehicleStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Vehicle_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehiclePrivateIdentifier" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "registrationCiphertext" TEXT,
    "vinCiphertext" TEXT,
    "keyVersion" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehiclePrivateIdentifier_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleMembership" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "role" "scc"."AccessRole" NOT NULL,
    "status" "scc"."MembershipStatus" NOT NULL DEFAULT 'ACTIVE',
    "revokedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleMembership_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleOwnershipPeriod" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "garageId" UUID NOT NULL,
    "startedAt" TIMESTAMPTZ(3) NOT NULL,
    "endedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleOwnershipPeriod_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."OdometerRecord" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "occurredAt" TIMESTAMPTZ(3) NOT NULL,
    "valueKm" INTEGER NOT NULL,
    "source" "scc"."ObservationSource" NOT NULL,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "recordedById" UUID NOT NULL,
    "correctionOfId" UUID,
    "idempotencyKey" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "OdometerRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."UsageEstimate" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "baselineRecordId" UUID NOT NULL,
    "estimatedAt" TIMESTAMPTZ(3) NOT NULL,
    "estimatedKm" INTEGER NOT NULL,
    "method" TEXT NOT NULL,
    "methodVersion" TEXT NOT NULL,
    "confidence" DECIMAL(5,4),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "UsageEstimate_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ExpenseCategory" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "parentId" UUID,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ExpenseCategory_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Expense" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "categoryId" UUID NOT NULL,
    "occurredAt" TIMESTAMPTZ(3) NOT NULL,
    "amount" DECIMAL(18,2) NOT NULL,
    "currency" CHAR(3) NOT NULL DEFAULT 'THB',
    "kind" "scc"."ExpenseKind" NOT NULL DEFAULT 'GENERAL',
    "note" TEXT,
    "recordedById" UUID NOT NULL,
    "status" "scc"."RecordStatus" NOT NULL DEFAULT 'ACTIVE',
    "idempotencyKey" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Expense_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ExpenseCostBreakdown" (
    "id" UUID NOT NULL,
    "expenseId" UUID NOT NULL,
    "kind" "scc"."CostComponent" NOT NULL,
    "amount" DECIMAL(18,2) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ExpenseCostBreakdown_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."FuelRecord" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expenseId" UUID NOT NULL,
    "odometerRecordId" UUID,
    "fuelType" TEXT,
    "litres" DECIMAL(12,4),
    "unitPrice" DECIMAL(12,4),
    "fullTank" BOOLEAN,
    "station" TEXT,
    "quantitySource" "scc"."ObservationSource",
    "note" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "FuelRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ChargingRecord" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expenseId" UUID NOT NULL,
    "odometerRecordId" UUID,
    "kWh" DECIMAL(12,4),
    "unitPrice" DECIMAL(12,4),
    "station" TEXT,
    "chargingMode" TEXT,
    "quantitySource" "scc"."ObservationSource",
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ChargingRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."EvidenceSource" (
    "id" UUID NOT NULL,
    "title" TEXT NOT NULL,
    "publisher" TEXT,
    "reference" TEXT NOT NULL,
    "observedAt" TIMESTAMPTZ(3) NOT NULL,
    "version" TEXT,
    "rightsNote" TEXT,
    "reviewStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "EvidenceSource_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Manufacturer" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Manufacturer_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PartCategory" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "parentId" UUID,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PartCategory_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Part" (
    "id" UUID NOT NULL,
    "manufacturerId" UUID NOT NULL,
    "categoryId" UUID NOT NULL,
    "partCode" TEXT NOT NULL,
    "normalizedCode" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "kind" "scc"."PartKind" NOT NULL,
    "specVersion" TEXT,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Part_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."OEMReference" (
    "id" UUID NOT NULL,
    "partId" UUID NOT NULL,
    "manufacturerId" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "evidenceId" UUID NOT NULL,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "OEMReference_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PartCrossReference" (
    "id" UUID NOT NULL,
    "fromPartId" UUID NOT NULL,
    "toPartId" UUID NOT NULL,
    "relationType" TEXT NOT NULL,
    "evidenceId" UUID NOT NULL,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PartCrossReference_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PartCompatibility" (
    "id" UUID NOT NULL,
    "partId" UUID NOT NULL,
    "variantId" UUID NOT NULL,
    "evidenceId" UUID NOT NULL,
    "conditions" TEXT,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "verifiedAt" TIMESTAMPTZ(3),
    "validFrom" DATE,
    "validTo" DATE,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PartCompatibility_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."LubricantSpecification" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "fluidType" TEXT NOT NULL,
    "viscosity" TEXT,
    "standard" TEXT,
    "description" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "LubricantSpecification_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."MaintenanceTask" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "MaintenanceTask_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."LubricantRequirement" (
    "id" UUID NOT NULL,
    "variantId" UUID NOT NULL,
    "taskId" UUID NOT NULL,
    "specificationId" UUID NOT NULL,
    "evidenceId" UUID NOT NULL,
    "quantity" DECIMAL(12,4),
    "unit" TEXT NOT NULL,
    "condition" TEXT,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "LubricantRequirement_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PartLubricantSpecification" (
    "id" UUID NOT NULL,
    "partId" UUID NOT NULL,
    "specificationId" UUID NOT NULL,
    "evidenceId" UUID NOT NULL,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PartLubricantSpecification_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceProvider" (
    "id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "organizationGarageId" UUID,
    "verificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceProvider_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceLocation" (
    "id" UUID NOT NULL,
    "providerId" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "address" TEXT,
    "region" TEXT,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceLocation_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceRecord" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "performedAt" TIMESTAMPTZ(3) NOT NULL,
    "workType" TEXT NOT NULL,
    "odometerRecordId" UUID,
    "providerLocationId" UUID,
    "summary" TEXT,
    "recordedById" UUID NOT NULL,
    "status" "scc"."RecordStatus" NOT NULL DEFAULT 'ACTIVE',
    "idempotencyKey" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceLine" (
    "id" UUID NOT NULL,
    "serviceRecordId" UUID NOT NULL,
    "lineType" "scc"."ServiceLineType" NOT NULL,
    "partId" UUID,
    "description" TEXT NOT NULL,
    "quantity" DECIMAL(12,4),
    "unitCost" DECIMAL(18,2),
    "currency" CHAR(3),
    "brandSnapshot" TEXT,
    "codeSnapshot" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceLine_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceExpenseLink" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "serviceRecordId" UUID NOT NULL,
    "expenseId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceExpenseLink_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Warranty" (
    "id" UUID NOT NULL,
    "serviceRecordId" UUID,
    "serviceLineId" UUID,
    "startsOn" DATE,
    "endsOn" DATE,
    "terms" TEXT,
    "providerRef" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Warranty_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."MaintenanceRule" (
    "id" UUID NOT NULL,
    "taskId" UUID NOT NULL,
    "revision" INTEGER NOT NULL,
    "evidenceId" UUID NOT NULL,
    "effectiveFrom" DATE,
    "effectiveTo" DATE,
    "kmInterval" INTEGER,
    "monthInterval" INTEGER,
    "triggerType" "scc"."MaintenanceTrigger" NOT NULL,
    "conditionNotes" TEXT,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "MaintenanceRule_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."MaintenanceRuleApplicability" (
    "id" UUID NOT NULL,
    "ruleId" UUID NOT NULL,
    "variantId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "MaintenanceRuleApplicability_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceTaskCompletion" (
    "id" UUID NOT NULL,
    "serviceRecordId" UUID NOT NULL,
    "taskId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceTaskCompletion_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleMaintenanceSchedule" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "taskId" UUID NOT NULL,
    "ruleId" UUID,
    "lastServiceRecordId" UUID,
    "lastOdometerRecordId" UUID,
    "dueDate" DATE,
    "dueKm" INTEGER,
    "state" "scc"."MaintenanceState" NOT NULL DEFAULT 'UNKNOWN',
    "calculationVersion" TEXT NOT NULL,
    "computedAt" TIMESTAMPTZ(3) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleMaintenanceSchedule_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Attachment" (
    "id" UUID NOT NULL,
    "ownerUserId" UUID NOT NULL,
    "vehicleId" UUID,
    "periodId" UUID,
    "storageObjectKey" TEXT NOT NULL,
    "contentType" TEXT NOT NULL,
    "sizeBytes" BIGINT NOT NULL,
    "checksum" TEXT,
    "status" "scc"."RecordStatus" NOT NULL DEFAULT 'ACTIVE',
    "retentionClass" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Attachment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleDocumentExpiry" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "type" "scc"."VehicleComplianceType" NOT NULL,
    "expiresOn" DATE,
    "evidenceAttachmentId" UUID,
    "status" "scc"."RecordStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,
    "recordedById" UUID,
    "effectiveFrom" DATE,
    "supersedesId" UUID,
    "note" TEXT,

    CONSTRAINT "VehicleDocumentExpiry_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."NotificationPreference" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "category" TEXT NOT NULL,
    "channel" "scc"."NotificationChannel" NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT false,
    "quietStart" TEXT,
    "quietEnd" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "NotificationPreference_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Reminder" (
    "id" UUID NOT NULL,
    "vehicleId" UUID,
    "periodId" UUID,
    "scheduleId" UUID,
    "expiryId" UUID,
    "recipientId" UUID NOT NULL,
    "dueAt" TIMESTAMPTZ(3) NOT NULL,
    "state" "scc"."ReminderState" NOT NULL DEFAULT 'PENDING',
    "dedupeKey" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Reminder_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."NotificationDelivery" (
    "id" UUID NOT NULL,
    "reminderId" UUID NOT NULL,
    "channel" "scc"."NotificationChannel" NOT NULL,
    "attempt" INTEGER NOT NULL,
    "status" "scc"."DeliveryState" NOT NULL,
    "providerMessageId" TEXT,
    "sentAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "NotificationDelivery_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."KitTemplate" (
    "id" UUID NOT NULL,
    "taskId" UUID NOT NULL,
    "version" INTEGER NOT NULL,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "KitTemplate_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."KitRequirement" (
    "id" UUID NOT NULL,
    "templateId" UUID NOT NULL,
    "partCategoryId" UUID,
    "partId" UUID,
    "specificationId" UUID,
    "quantity" DECIMAL(12,4),
    "unit" TEXT NOT NULL,
    "requiredFlag" BOOLEAN NOT NULL DEFAULT true,
    "condition" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "KitRequirement_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."KitApplicability" (
    "id" UUID NOT NULL,
    "templateId" UUID NOT NULL,
    "variantId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "KitApplicability_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Marketplace" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Marketplace_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Seller" (
    "id" UUID NOT NULL,
    "marketplaceId" UUID NOT NULL,
    "externalSellerId" TEXT NOT NULL,
    "displayName" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Seller_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Product" (
    "id" UUID NOT NULL,
    "manufacturerId" UUID,
    "title" TEXT NOT NULL,
    "partId" UUID,
    "partEvidenceId" UUID,
    "partVerificationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Product_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Offer" (
    "id" UUID NOT NULL,
    "marketplaceId" UUID NOT NULL,
    "sellerId" UUID NOT NULL,
    "productId" UUID NOT NULL,
    "externalItemId" TEXT NOT NULL,
    "externalVariantKey" TEXT NOT NULL DEFAULT '',
    "currency" CHAR(3) NOT NULL,
    "url" TEXT NOT NULL,
    "availability" "scc"."OfferAvailability" NOT NULL DEFAULT 'UNKNOWN',
    "observedAt" TIMESTAMPTZ(3) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Offer_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PriceSnapshot" (
    "id" UUID NOT NULL,
    "offerId" UUID NOT NULL,
    "observedAt" TIMESTAMPTZ(3) NOT NULL,
    "price" DECIMAL(18,2) NOT NULL,
    "shipping" DECIMAL(18,2),
    "currency" CHAR(3) NOT NULL,
    "source" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PriceSnapshot_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."SellerEvidence" (
    "id" UUID NOT NULL,
    "sellerId" UUID NOT NULL,
    "evidenceId" UUID NOT NULL,
    "status" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "SellerEvidence_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Recommendation" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "templateId" UUID NOT NULL,
    "evaluatedAt" TIMESTAMPTZ(3) NOT NULL,
    "evidenceId" UUID,
    "status" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Recommendation_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."RecommendationItem" (
    "id" UUID NOT NULL,
    "recommendationId" UUID NOT NULL,
    "templateId" UUID NOT NULL,
    "requirementId" UUID NOT NULL,
    "partId" UUID,
    "offerId" UUID,
    "quantity" DECIMAL(12,4),
    "rationale" TEXT,
    "status" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "RecommendationItem_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."AffiliateAccount" (
    "id" UUID NOT NULL,
    "marketplaceId" UUID NOT NULL,
    "externalAccountRef" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "channelAuthorizationStatus" "scc"."VerificationStatus" NOT NULL DEFAULT 'UNVERIFIED',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "AffiliateAccount_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."AffiliateLink" (
    "id" UUID NOT NULL,
    "accountId" UUID NOT NULL,
    "marketplaceId" UUID NOT NULL,
    "offerId" UUID NOT NULL,
    "shortUrl" TEXT NOT NULL,
    "opaqueTrackingCode" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "AffiliateLink_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ClickEvent" (
    "id" UUID NOT NULL,
    "linkId" UUID NOT NULL,
    "occurredAt" TIMESTAMPTZ(3) NOT NULL,
    "anonymousCorrelation" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ClickEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."AffiliateOrder" (
    "id" UUID NOT NULL,
    "accountId" UUID NOT NULL,
    "marketplaceId" UUID NOT NULL,
    "externalOrderId" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "observedAt" TIMESTAMPTZ(3) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "AffiliateOrder_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."AffiliateOrderLine" (
    "id" UUID NOT NULL,
    "orderId" UUID NOT NULL,
    "accountId" UUID NOT NULL,
    "marketplaceId" UUID NOT NULL,
    "externalLineId" TEXT NOT NULL,
    "offerId" UUID,
    "eligibleAmount" DECIMAL(18,2),
    "currency" CHAR(3) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "AffiliateOrderLine_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."CommissionEvent" (
    "id" UUID NOT NULL,
    "orderLineId" UUID NOT NULL,
    "accountId" UUID NOT NULL,
    "providerEventKey" TEXT NOT NULL,
    "status" "scc"."CommissionStatus" NOT NULL,
    "amount" DECIMAL(18,2) NOT NULL,
    "currency" CHAR(3) NOT NULL,
    "occurredAt" TIMESTAMPTZ(3) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "CommissionEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."AffiliatePayout" (
    "id" UUID NOT NULL,
    "accountId" UUID NOT NULL,
    "externalPayoutId" TEXT NOT NULL,
    "currency" CHAR(3) NOT NULL,
    "paidAt" TIMESTAMPTZ(3),
    "amount" DECIMAL(18,2) NOT NULL,
    "status" "scc"."PayoutStatus" NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "AffiliatePayout_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PayoutAllocation" (
    "id" UUID NOT NULL,
    "payoutId" UUID NOT NULL,
    "commissionEventId" UUID NOT NULL,
    "accountId" UUID NOT NULL,
    "currency" CHAR(3) NOT NULL,
    "amount" DECIMAL(18,2) NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PayoutAllocation_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ExpenseAttachment" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expenseId" UUID NOT NULL,
    "attachmentId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ExpenseAttachment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceAttachment" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "serviceRecordId" UUID NOT NULL,
    "attachmentId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceAttachment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."Receipt" (
    "id" UUID NOT NULL,
    "attachmentId" UUID NOT NULL,
    "status" "scc"."RecordStatus" NOT NULL DEFAULT 'ACTIVE',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "Receipt_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ExtractionResult" (
    "id" UUID NOT NULL,
    "attachmentId" UUID NOT NULL,
    "receiptId" UUID,
    "kind" "scc"."ExtractionKind" NOT NULL,
    "engine" TEXT NOT NULL,
    "engineVersion" TEXT NOT NULL,
    "proposedPayload" JSONB,
    "confidence" DECIMAL(5,4),
    "status" "scc"."ExtractionState" NOT NULL DEFAULT 'PENDING',
    "reviewedById" UUID,
    "reviewedAt" TIMESTAMPTZ(3),
    "idempotencyKey" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ExtractionResult_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceOffering" (
    "id" UUID NOT NULL,
    "locationId" UUID NOT NULL,
    "taskId" UUID,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceOffering_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ServiceBooking" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "locationId" UUID NOT NULL,
    "offeringId" UUID,
    "requestedById" UUID NOT NULL,
    "scheduledAt" TIMESTAMPTZ(3),
    "timezone" TEXT NOT NULL DEFAULT 'Asia/Bangkok',
    "status" "scc"."BookingStatus" NOT NULL DEFAULT 'REQUESTED',
    "idempotencyKey" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ServiceBooking_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."BookingStatusEvent" (
    "id" UUID NOT NULL,
    "bookingId" UUID NOT NULL,
    "status" "scc"."BookingStatus" NOT NULL,
    "occurredAt" TIMESTAMPTZ(3) NOT NULL,
    "actorId" UUID,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "BookingStatusEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleTransfer" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "fromOwnerId" UUID NOT NULL,
    "targetAccountId" UUID,
    "state" "scc"."TransferState" NOT NULL DEFAULT 'DRAFT',
    "expiresAt" TIMESTAMPTZ(3),
    "approvedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleTransfer_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."TransferServiceDisclosure" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "transferId" UUID NOT NULL,
    "serviceRecordId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "TransferServiceDisclosure_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."TransferOdometerDisclosure" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "transferId" UUID NOT NULL,
    "odometerRecordId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "TransferOdometerDisclosure_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ExportRequest" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "scope" TEXT NOT NULL,
    "state" "scc"."RequestState" NOT NULL DEFAULT 'PENDING',
    "requestedAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "completedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ExportRequest_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."DeletionRequest" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "scope" TEXT NOT NULL,
    "state" "scc"."RequestState" NOT NULL DEFAULT 'PENDING',
    "requestedAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "completedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "DeletionRequest_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."AuditEvent" (
    "id" UUID NOT NULL,
    "actorId" UUID,
    "action" TEXT NOT NULL,
    "entityType" TEXT NOT NULL,
    "entityRef" TEXT,
    "occurredAt" TIMESTAMPTZ(3) NOT NULL,
    "requestId" TEXT,
    "safeMetadata" JSONB,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,
    "platformOperatorId" UUID,

    CONSTRAINT "AuditEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ImportBatch" (
    "id" UUID NOT NULL,
    "source" TEXT NOT NULL,
    "externalBatchKey" TEXT NOT NULL,
    "observedAt" TIMESTAMPTZ(3) NOT NULL,
    "status" "scc"."RequestState" NOT NULL DEFAULT 'PENDING',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ImportBatch_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."ImportRowResult" (
    "id" UUID NOT NULL,
    "batchId" UUID NOT NULL,
    "rowKey" TEXT NOT NULL,
    "status" "scc"."RequestState" NOT NULL,
    "failureReason" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "ImportRowResult_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformOperator" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "authorityKind" "scc"."PlatformAuthorityKind" NOT NULL DEFAULT 'STAFF',
    "status" "scc"."PlatformOperatorState" NOT NULL DEFAULT 'INVITED',
    "activatedAt" TIMESTAMPTZ(3),
    "revokedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformOperator_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformRole" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "description" TEXT,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformRole_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformPermission" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformPermission_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformRolePermission" (
    "id" UUID NOT NULL,
    "roleId" UUID NOT NULL,
    "permissionId" UUID NOT NULL,
    "grantedById" UUID NOT NULL,
    "revokedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformRolePermission_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformRoleAssignment" (
    "id" UUID NOT NULL,
    "operatorId" UUID NOT NULL,
    "roleId" UUID NOT NULL,
    "grantedById" UUID NOT NULL,
    "revokedById" UUID,
    "state" "scc"."PlatformAssignmentState" NOT NULL DEFAULT 'ACTIVE',
    "startsAt" TIMESTAMPTZ(3) NOT NULL,
    "expiresAt" TIMESTAMPTZ(3),
    "revokedAt" TIMESTAMPTZ(3),
    "reason" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformRoleAssignment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformOwnershipTransfer" (
    "id" UUID NOT NULL,
    "fromOperatorId" UUID NOT NULL,
    "toOperatorId" UUID NOT NULL,
    "state" "scc"."PlatformTransferState" NOT NULL DEFAULT 'PENDING',
    "expiresAt" TIMESTAMPTZ(3) NOT NULL,
    "acceptedAt" TIMESTAMPTZ(3),
    "completedAt" TIMESTAMPTZ(3),
    "reason" TEXT NOT NULL,
    "requestKey" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformOwnershipTransfer_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformSetting" (
    "id" UUID NOT NULL,
    "key" TEXT NOT NULL,
    "environment" "scc"."PlatformEnvironment" NOT NULL,
    "version" INTEGER NOT NULL,
    "value" JSONB NOT NULL,
    "state" "scc"."PlatformContentState" NOT NULL DEFAULT 'DRAFT',
    "changedById" UUID NOT NULL,
    "publishedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformSetting_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."FeatureRelease" (
    "id" UUID NOT NULL,
    "featureKey" TEXT NOT NULL,
    "environment" "scc"."PlatformEnvironment" NOT NULL,
    "version" INTEGER NOT NULL,
    "state" "scc"."PlatformReleaseState" NOT NULL DEFAULT 'DRAFT',
    "rolloutPercent" INTEGER NOT NULL DEFAULT 0,
    "startsAt" TIMESTAMPTZ(3),
    "endsAt" TIMESTAMPTZ(3),
    "changedById" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "FeatureRelease_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."CatalogReview" (
    "id" UUID NOT NULL,
    "vehicleVariantId" UUID,
    "partId" UUID,
    "partCompatibilityId" UUID,
    "maintenanceRuleId" UUID,
    "kitTemplateId" UUID,
    "sellerId" UUID,
    "productId" UUID,
    "offerId" UUID,
    "serviceProviderId" UUID,
    "evidenceId" UUID NOT NULL,
    "reviewerId" UUID NOT NULL,
    "state" "scc"."PlatformReviewState" NOT NULL DEFAULT 'PENDING',
    "targetDigest" TEXT NOT NULL,
    "reason" TEXT NOT NULL,
    "decidedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "CatalogReview_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."SupportCase" (
    "id" UUID NOT NULL,
    "requesterId" UUID NOT NULL,
    "assignedOperatorId" UUID,
    "subject" TEXT NOT NULL,
    "state" "scc"."SupportCaseState" NOT NULL DEFAULT 'OPEN',
    "category" TEXT NOT NULL,
    "resolvedAt" TIMESTAMPTZ(3),
    "closedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "SupportCase_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."SupportAccessGrant" (
    "id" UUID NOT NULL,
    "caseId" UUID NOT NULL,
    "requesterId" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "operatorId" UUID NOT NULL,
    "approvedByUserId" UUID,
    "revokedById" UUID,
    "scope" "scc"."SupportAccessScope" NOT NULL,
    "state" "scc"."SupportGrantState" NOT NULL DEFAULT 'PENDING',
    "reason" TEXT NOT NULL,
    "startsAt" TIMESTAMPTZ(3) NOT NULL,
    "expiresAt" TIMESTAMPTZ(3) NOT NULL,
    "approvedAt" TIMESTAMPTZ(3),
    "revokedAt" TIMESTAMPTZ(3),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "SupportAccessGrant_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformOperatingCost" (
    "id" UUID NOT NULL,
    "category" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "amount" DECIMAL(18,2) NOT NULL,
    "currency" CHAR(3) NOT NULL DEFAULT 'THB',
    "incurredOn" DATE NOT NULL,
    "paidOn" DATE,
    "state" "scc"."PlatformCostState" NOT NULL DEFAULT 'DRAFT',
    "externalReference" TEXT,
    "idempotencyKey" TEXT NOT NULL,
    "recordedById" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformOperatingCost_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformIncident" (
    "id" UUID NOT NULL,
    "title" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "severity" INTEGER NOT NULL,
    "state" "scc"."PlatformIncidentState" NOT NULL DEFAULT 'OPEN',
    "detectedAt" TIMESTAMPTZ(3) NOT NULL,
    "resolvedAt" TIMESTAMPTZ(3),
    "assignedOperatorId" UUID,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformIncident_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."PlatformContent" (
    "id" UUID NOT NULL,
    "key" TEXT NOT NULL,
    "locale" TEXT NOT NULL,
    "version" INTEGER NOT NULL,
    "title" TEXT NOT NULL,
    "body" TEXT NOT NULL,
    "state" "scc"."PlatformContentState" NOT NULL DEFAULT 'DRAFT',
    "publishedAt" TIMESTAMPTZ(3),
    "changedById" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "PlatformContent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleTaxRecord" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expiryId" UUID NOT NULL,
    "type" "scc"."VehicleComplianceType" NOT NULL DEFAULT 'ROAD_TAX',
    "paidOn" DATE,
    "taxYear" INTEGER,
    "officeName" TEXT,
    "note" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleTaxRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."InsuranceProvider" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "InsuranceProvider_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleInsurancePolicy" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expiryId" UUID NOT NULL,
    "type" "scc"."VehicleComplianceType" NOT NULL,
    "providerId" UUID,
    "providerNameSnapshot" TEXT,
    "planName" TEXT,
    "policyNumberCiphertext" TEXT,
    "keyVersion" TEXT,
    "insuredAmount" DECIMAL(18,2),
    "deductible" DECIMAL(18,2),
    "currency" CHAR(3),
    "coverageNotes" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleInsurancePolicy_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleInspectionRecord" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expiryId" UUID NOT NULL,
    "type" "scc"."VehicleComplianceType" NOT NULL DEFAULT 'INSPECTION',
    "inspectedOn" DATE,
    "outcome" "scc"."VehicleInspectionOutcome" NOT NULL DEFAULT 'UNKNOWN',
    "stationName" TEXT,
    "note" TEXT,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleInspectionRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleComplianceExpense" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expiryId" UUID NOT NULL,
    "expenseId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleComplianceExpense_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scc"."VehicleComplianceAttachment" (
    "id" UUID NOT NULL,
    "vehicleId" UUID NOT NULL,
    "periodId" UUID NOT NULL,
    "expiryId" UUID NOT NULL,
    "attachmentId" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(3) NOT NULL,

    CONSTRAINT "VehicleComplianceAttachment_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "AppUser_authSubject_key" ON "scc"."AppUser"("authSubject");

-- CreateIndex
CREATE UNIQUE INDEX "UserPreference_userId_key" ON "scc"."UserPreference"("userId");

-- CreateIndex
CREATE INDEX "Consent_userId_purpose_grantedAt_idx" ON "scc"."Consent"("userId", "purpose", "grantedAt");

-- CreateIndex
CREATE INDEX "GarageMembership_userId_status_idx" ON "scc"."GarageMembership"("userId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "GarageMembership_garageId_userId_key" ON "scc"."GarageMembership"("garageId", "userId");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleMake_code_key" ON "scc"."VehicleMake"("code");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleModel_makeId_code_key" ON "scc"."VehicleModel"("makeId", "code");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleModel_id_makeId_key" ON "scc"."VehicleModel"("id", "makeId");

-- CreateIndex
CREATE UNIQUE INDEX "Engine_makeId_code_key" ON "scc"."Engine"("makeId", "code");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleVariant_modelId_market_code_key" ON "scc"."VehicleVariant"("modelId", "market", "code");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleVariant_id_modelId_key" ON "scc"."VehicleVariant"("id", "modelId");

-- CreateIndex
CREATE INDEX "Vehicle_garageId_status_idx" ON "scc"."Vehicle"("garageId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "VehiclePrivateIdentifier_vehicleId_key" ON "scc"."VehiclePrivateIdentifier"("vehicleId");

-- CreateIndex
CREATE INDEX "VehicleMembership_userId_status_idx" ON "scc"."VehicleMembership"("userId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleMembership_vehicleId_userId_key" ON "scc"."VehicleMembership"("vehicleId", "userId");

-- CreateIndex
CREATE INDEX "VehicleOwnershipPeriod_vehicleId_startedAt_idx" ON "scc"."VehicleOwnershipPeriod"("vehicleId", "startedAt");

-- CreateIndex
CREATE INDEX "VehicleOwnershipPeriod_garageId_startedAt_idx" ON "scc"."VehicleOwnershipPeriod"("garageId", "startedAt");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleOwnershipPeriod_id_vehicleId_key" ON "scc"."VehicleOwnershipPeriod"("id", "vehicleId");

-- CreateIndex
CREATE INDEX "OdometerRecord_vehicleId_periodId_occurredAt_idx" ON "scc"."OdometerRecord"("vehicleId", "periodId", "occurredAt");

-- CreateIndex
CREATE UNIQUE INDEX "OdometerRecord_id_vehicleId_periodId_key" ON "scc"."OdometerRecord"("id", "vehicleId", "periodId");

-- CreateIndex
CREATE INDEX "UsageEstimate_vehicleId_periodId_estimatedAt_idx" ON "scc"."UsageEstimate"("vehicleId", "periodId", "estimatedAt");

-- CreateIndex
CREATE UNIQUE INDEX "ExpenseCategory_code_key" ON "scc"."ExpenseCategory"("code");

-- CreateIndex
CREATE INDEX "Expense_vehicleId_periodId_occurredAt_idx" ON "scc"."Expense"("vehicleId", "periodId", "occurredAt");

-- CreateIndex
CREATE INDEX "Expense_categoryId_occurredAt_idx" ON "scc"."Expense"("categoryId", "occurredAt");

-- CreateIndex
CREATE UNIQUE INDEX "Expense_id_vehicleId_periodId_key" ON "scc"."Expense"("id", "vehicleId", "periodId");

-- CreateIndex
CREATE UNIQUE INDEX "ExpenseCostBreakdown_expenseId_kind_key" ON "scc"."ExpenseCostBreakdown"("expenseId", "kind");

-- CreateIndex
CREATE UNIQUE INDEX "FuelRecord_expenseId_key" ON "scc"."FuelRecord"("expenseId");

-- CreateIndex
CREATE UNIQUE INDEX "ChargingRecord_expenseId_key" ON "scc"."ChargingRecord"("expenseId");

-- CreateIndex
CREATE UNIQUE INDEX "Manufacturer_code_key" ON "scc"."Manufacturer"("code");

-- CreateIndex
CREATE UNIQUE INDEX "PartCategory_code_key" ON "scc"."PartCategory"("code");

-- CreateIndex
CREATE INDEX "Part_categoryId_status_idx" ON "scc"."Part"("categoryId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "Part_manufacturerId_normalizedCode_key" ON "scc"."Part"("manufacturerId", "normalizedCode");

-- CreateIndex
CREATE UNIQUE INDEX "OEMReference_partId_manufacturerId_code_key" ON "scc"."OEMReference"("partId", "manufacturerId", "code");

-- CreateIndex
CREATE UNIQUE INDEX "PartCrossReference_fromPartId_toPartId_relationType_evidenc_key" ON "scc"."PartCrossReference"("fromPartId", "toPartId", "relationType", "evidenceId");

-- CreateIndex
CREATE INDEX "PartCompatibility_variantId_verificationStatus_idx" ON "scc"."PartCompatibility"("variantId", "verificationStatus");

-- CreateIndex
CREATE UNIQUE INDEX "PartCompatibility_partId_variantId_evidenceId_key" ON "scc"."PartCompatibility"("partId", "variantId", "evidenceId");

-- CreateIndex
CREATE UNIQUE INDEX "LubricantSpecification_code_key" ON "scc"."LubricantSpecification"("code");

-- CreateIndex
CREATE UNIQUE INDEX "MaintenanceTask_code_key" ON "scc"."MaintenanceTask"("code");

-- CreateIndex
CREATE UNIQUE INDEX "LubricantRequirement_variantId_taskId_specificationId_evide_key" ON "scc"."LubricantRequirement"("variantId", "taskId", "specificationId", "evidenceId");

-- CreateIndex
CREATE UNIQUE INDEX "PartLubricantSpecification_partId_specificationId_evidenceI_key" ON "scc"."PartLubricantSpecification"("partId", "specificationId", "evidenceId");

-- CreateIndex
CREATE INDEX "ServiceLocation_providerId_status_idx" ON "scc"."ServiceLocation"("providerId", "status");

-- CreateIndex
CREATE INDEX "ServiceRecord_vehicleId_periodId_performedAt_idx" ON "scc"."ServiceRecord"("vehicleId", "periodId", "performedAt");

-- CreateIndex
CREATE UNIQUE INDEX "ServiceRecord_id_vehicleId_periodId_key" ON "scc"."ServiceRecord"("id", "vehicleId", "periodId");

-- CreateIndex
CREATE INDEX "ServiceLine_serviceRecordId_idx" ON "scc"."ServiceLine"("serviceRecordId");

-- CreateIndex
CREATE UNIQUE INDEX "ServiceExpenseLink_expenseId_key" ON "scc"."ServiceExpenseLink"("expenseId");

-- CreateIndex
CREATE INDEX "ServiceExpenseLink_serviceRecordId_idx" ON "scc"."ServiceExpenseLink"("serviceRecordId");

-- CreateIndex
CREATE INDEX "Warranty_endsOn_idx" ON "scc"."Warranty"("endsOn");

-- CreateIndex
CREATE UNIQUE INDEX "MaintenanceRule_taskId_revision_key" ON "scc"."MaintenanceRule"("taskId", "revision");

-- CreateIndex
CREATE UNIQUE INDEX "MaintenanceRule_id_taskId_key" ON "scc"."MaintenanceRule"("id", "taskId");

-- CreateIndex
CREATE INDEX "MaintenanceRuleApplicability_variantId_idx" ON "scc"."MaintenanceRuleApplicability"("variantId");

-- CreateIndex
CREATE UNIQUE INDEX "MaintenanceRuleApplicability_ruleId_variantId_key" ON "scc"."MaintenanceRuleApplicability"("ruleId", "variantId");

-- CreateIndex
CREATE UNIQUE INDEX "ServiceTaskCompletion_serviceRecordId_taskId_key" ON "scc"."ServiceTaskCompletion"("serviceRecordId", "taskId");

-- CreateIndex
CREATE INDEX "VehicleMaintenanceSchedule_dueDate_state_idx" ON "scc"."VehicleMaintenanceSchedule"("dueDate", "state");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleMaintenanceSchedule_vehicleId_periodId_taskId_key" ON "scc"."VehicleMaintenanceSchedule"("vehicleId", "periodId", "taskId");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleMaintenanceSchedule_id_vehicleId_periodId_key" ON "scc"."VehicleMaintenanceSchedule"("id", "vehicleId", "periodId");

-- CreateIndex
CREATE UNIQUE INDEX "Attachment_storageObjectKey_key" ON "scc"."Attachment"("storageObjectKey");

-- CreateIndex
CREATE INDEX "Attachment_ownerUserId_status_idx" ON "scc"."Attachment"("ownerUserId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleDocumentExpiry_supersedesId_key" ON "scc"."VehicleDocumentExpiry"("supersedesId");

-- CreateIndex
CREATE INDEX "VehicleDocumentExpiry_vehicleId_periodId_expiresOn_idx" ON "scc"."VehicleDocumentExpiry"("vehicleId", "periodId", "expiresOn");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleDocumentExpiry_id_vehicleId_periodId_type_key" ON "scc"."VehicleDocumentExpiry"("id", "vehicleId", "periodId", "type");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleDocumentExpiry_id_vehicleId_periodId_key" ON "scc"."VehicleDocumentExpiry"("id", "vehicleId", "periodId");

-- CreateIndex
CREATE UNIQUE INDEX "NotificationPreference_userId_category_channel_key" ON "scc"."NotificationPreference"("userId", "category", "channel");

-- CreateIndex
CREATE UNIQUE INDEX "Reminder_dedupeKey_key" ON "scc"."Reminder"("dedupeKey");

-- CreateIndex
CREATE INDEX "Reminder_recipientId_state_dueAt_idx" ON "scc"."Reminder"("recipientId", "state", "dueAt");

-- CreateIndex
CREATE UNIQUE INDEX "NotificationDelivery_reminderId_channel_attempt_key" ON "scc"."NotificationDelivery"("reminderId", "channel", "attempt");

-- CreateIndex
CREATE UNIQUE INDEX "KitTemplate_taskId_version_key" ON "scc"."KitTemplate"("taskId", "version");

-- CreateIndex
CREATE INDEX "KitRequirement_templateId_idx" ON "scc"."KitRequirement"("templateId");

-- CreateIndex
CREATE UNIQUE INDEX "KitRequirement_id_templateId_key" ON "scc"."KitRequirement"("id", "templateId");

-- CreateIndex
CREATE UNIQUE INDEX "KitApplicability_templateId_variantId_key" ON "scc"."KitApplicability"("templateId", "variantId");

-- CreateIndex
CREATE UNIQUE INDEX "Marketplace_code_key" ON "scc"."Marketplace"("code");

-- CreateIndex
CREATE UNIQUE INDEX "Seller_marketplaceId_externalSellerId_key" ON "scc"."Seller"("marketplaceId", "externalSellerId");

-- CreateIndex
CREATE UNIQUE INDEX "Seller_id_marketplaceId_key" ON "scc"."Seller"("id", "marketplaceId");

-- CreateIndex
CREATE INDEX "Product_partId_idx" ON "scc"."Product"("partId");

-- CreateIndex
CREATE INDEX "Offer_productId_availability_idx" ON "scc"."Offer"("productId", "availability");

-- CreateIndex
CREATE UNIQUE INDEX "Offer_marketplaceId_sellerId_externalItemId_externalVariant_key" ON "scc"."Offer"("marketplaceId", "sellerId", "externalItemId", "externalVariantKey");

-- CreateIndex
CREATE UNIQUE INDEX "Offer_id_marketplaceId_key" ON "scc"."Offer"("id", "marketplaceId");

-- CreateIndex
CREATE INDEX "PriceSnapshot_offerId_observedAt_idx" ON "scc"."PriceSnapshot"("offerId", "observedAt");

-- CreateIndex
CREATE UNIQUE INDEX "SellerEvidence_sellerId_evidenceId_key" ON "scc"."SellerEvidence"("sellerId", "evidenceId");

-- CreateIndex
CREATE INDEX "Recommendation_vehicleId_periodId_evaluatedAt_idx" ON "scc"."Recommendation"("vehicleId", "periodId", "evaluatedAt");

-- CreateIndex
CREATE UNIQUE INDEX "Recommendation_id_templateId_key" ON "scc"."Recommendation"("id", "templateId");

-- CreateIndex
CREATE INDEX "RecommendationItem_recommendationId_idx" ON "scc"."RecommendationItem"("recommendationId");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateAccount_marketplaceId_externalAccountRef_key" ON "scc"."AffiliateAccount"("marketplaceId", "externalAccountRef");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateAccount_id_marketplaceId_key" ON "scc"."AffiliateAccount"("id", "marketplaceId");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateLink_opaqueTrackingCode_key" ON "scc"."AffiliateLink"("opaqueTrackingCode");

-- CreateIndex
CREATE INDEX "AffiliateLink_offerId_status_idx" ON "scc"."AffiliateLink"("offerId", "status");

-- CreateIndex
CREATE INDEX "ClickEvent_linkId_occurredAt_idx" ON "scc"."ClickEvent"("linkId", "occurredAt");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateOrder_accountId_externalOrderId_key" ON "scc"."AffiliateOrder"("accountId", "externalOrderId");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateOrder_id_accountId_marketplaceId_key" ON "scc"."AffiliateOrder"("id", "accountId", "marketplaceId");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateOrderLine_orderId_externalLineId_key" ON "scc"."AffiliateOrderLine"("orderId", "externalLineId");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliateOrderLine_id_accountId_currency_key" ON "scc"."AffiliateOrderLine"("id", "accountId", "currency");

-- CreateIndex
CREATE INDEX "CommissionEvent_accountId_status_occurredAt_idx" ON "scc"."CommissionEvent"("accountId", "status", "occurredAt");

-- CreateIndex
CREATE UNIQUE INDEX "CommissionEvent_accountId_providerEventKey_key" ON "scc"."CommissionEvent"("accountId", "providerEventKey");

-- CreateIndex
CREATE UNIQUE INDEX "CommissionEvent_id_accountId_currency_key" ON "scc"."CommissionEvent"("id", "accountId", "currency");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliatePayout_accountId_externalPayoutId_key" ON "scc"."AffiliatePayout"("accountId", "externalPayoutId");

-- CreateIndex
CREATE UNIQUE INDEX "AffiliatePayout_id_accountId_currency_key" ON "scc"."AffiliatePayout"("id", "accountId", "currency");

-- CreateIndex
CREATE UNIQUE INDEX "PayoutAllocation_payoutId_commissionEventId_key" ON "scc"."PayoutAllocation"("payoutId", "commissionEventId");

-- CreateIndex
CREATE UNIQUE INDEX "ExpenseAttachment_expenseId_attachmentId_key" ON "scc"."ExpenseAttachment"("expenseId", "attachmentId");

-- CreateIndex
CREATE UNIQUE INDEX "ServiceAttachment_serviceRecordId_attachmentId_key" ON "scc"."ServiceAttachment"("serviceRecordId", "attachmentId");

-- CreateIndex
CREATE UNIQUE INDEX "Receipt_attachmentId_key" ON "scc"."Receipt"("attachmentId");

-- CreateIndex
CREATE UNIQUE INDEX "ExtractionResult_idempotencyKey_key" ON "scc"."ExtractionResult"("idempotencyKey");

-- CreateIndex
CREATE INDEX "ExtractionResult_attachmentId_status_idx" ON "scc"."ExtractionResult"("attachmentId", "status");

-- CreateIndex
CREATE INDEX "ServiceOffering_locationId_status_idx" ON "scc"."ServiceOffering"("locationId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "ServiceOffering_id_locationId_key" ON "scc"."ServiceOffering"("id", "locationId");

-- CreateIndex
CREATE INDEX "ServiceBooking_locationId_scheduledAt_idx" ON "scc"."ServiceBooking"("locationId", "scheduledAt");

-- CreateIndex
CREATE INDEX "ServiceBooking_vehicleId_periodId_status_idx" ON "scc"."ServiceBooking"("vehicleId", "periodId", "status");

-- CreateIndex
CREATE INDEX "BookingStatusEvent_bookingId_occurredAt_idx" ON "scc"."BookingStatusEvent"("bookingId", "occurredAt");

-- CreateIndex
CREATE INDEX "VehicleTransfer_vehicleId_state_idx" ON "scc"."VehicleTransfer"("vehicleId", "state");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleTransfer_id_vehicleId_periodId_key" ON "scc"."VehicleTransfer"("id", "vehicleId", "periodId");

-- CreateIndex
CREATE UNIQUE INDEX "TransferServiceDisclosure_transferId_serviceRecordId_key" ON "scc"."TransferServiceDisclosure"("transferId", "serviceRecordId");

-- CreateIndex
CREATE UNIQUE INDEX "TransferOdometerDisclosure_transferId_odometerRecordId_key" ON "scc"."TransferOdometerDisclosure"("transferId", "odometerRecordId");

-- CreateIndex
CREATE INDEX "ExportRequest_userId_state_idx" ON "scc"."ExportRequest"("userId", "state");

-- CreateIndex
CREATE INDEX "DeletionRequest_userId_state_idx" ON "scc"."DeletionRequest"("userId", "state");

-- CreateIndex
CREATE INDEX "AuditEvent_entityType_entityRef_occurredAt_idx" ON "scc"."AuditEvent"("entityType", "entityRef", "occurredAt");

-- CreateIndex
CREATE UNIQUE INDEX "ImportBatch_source_externalBatchKey_key" ON "scc"."ImportBatch"("source", "externalBatchKey");

-- CreateIndex
CREATE UNIQUE INDEX "ImportRowResult_batchId_rowKey_key" ON "scc"."ImportRowResult"("batchId", "rowKey");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformOperator_userId_key" ON "scc"."PlatformOperator"("userId");

-- CreateIndex
CREATE INDEX "PlatformOperator_authorityKind_status_idx" ON "scc"."PlatformOperator"("authorityKind", "status");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformOperator_id_userId_key" ON "scc"."PlatformOperator"("id", "userId");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformRole_code_key" ON "scc"."PlatformRole"("code");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformPermission_code_key" ON "scc"."PlatformPermission"("code");

-- CreateIndex
CREATE INDEX "PlatformRolePermission_roleId_revokedAt_idx" ON "scc"."PlatformRolePermission"("roleId", "revokedAt");

-- CreateIndex
CREATE INDEX "PlatformRolePermission_permissionId_idx" ON "scc"."PlatformRolePermission"("permissionId");

-- CreateIndex
CREATE INDEX "PlatformRoleAssignment_operatorId_state_expiresAt_idx" ON "scc"."PlatformRoleAssignment"("operatorId", "state", "expiresAt");

-- CreateIndex
CREATE INDEX "PlatformRoleAssignment_roleId_state_idx" ON "scc"."PlatformRoleAssignment"("roleId", "state");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformOwnershipTransfer_requestKey_key" ON "scc"."PlatformOwnershipTransfer"("requestKey");

-- CreateIndex
CREATE INDEX "PlatformOwnershipTransfer_state_expiresAt_idx" ON "scc"."PlatformOwnershipTransfer"("state", "expiresAt");

-- CreateIndex
CREATE INDEX "PlatformSetting_key_environment_state_idx" ON "scc"."PlatformSetting"("key", "environment", "state");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformSetting_key_environment_version_key" ON "scc"."PlatformSetting"("key", "environment", "version");

-- CreateIndex
CREATE INDEX "FeatureRelease_environment_state_idx" ON "scc"."FeatureRelease"("environment", "state");

-- CreateIndex
CREATE UNIQUE INDEX "FeatureRelease_featureKey_environment_version_key" ON "scc"."FeatureRelease"("featureKey", "environment", "version");

-- CreateIndex
CREATE INDEX "CatalogReview_state_createdAt_idx" ON "scc"."CatalogReview"("state", "createdAt");

-- CreateIndex
CREATE INDEX "CatalogReview_reviewerId_createdAt_idx" ON "scc"."CatalogReview"("reviewerId", "createdAt");

-- CreateIndex
CREATE INDEX "SupportCase_requesterId_state_idx" ON "scc"."SupportCase"("requesterId", "state");

-- CreateIndex
CREATE INDEX "SupportCase_assignedOperatorId_state_idx" ON "scc"."SupportCase"("assignedOperatorId", "state");

-- CreateIndex
CREATE UNIQUE INDEX "SupportCase_id_requesterId_key" ON "scc"."SupportCase"("id", "requesterId");

-- CreateIndex
CREATE INDEX "SupportAccessGrant_operatorId_state_expiresAt_idx" ON "scc"."SupportAccessGrant"("operatorId", "state", "expiresAt");

-- CreateIndex
CREATE INDEX "SupportAccessGrant_caseId_state_idx" ON "scc"."SupportAccessGrant"("caseId", "state");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformOperatingCost_idempotencyKey_key" ON "scc"."PlatformOperatingCost"("idempotencyKey");

-- CreateIndex
CREATE INDEX "PlatformOperatingCost_incurredOn_currency_state_idx" ON "scc"."PlatformOperatingCost"("incurredOn", "currency", "state");

-- CreateIndex
CREATE INDEX "PlatformIncident_state_detectedAt_idx" ON "scc"."PlatformIncident"("state", "detectedAt");

-- CreateIndex
CREATE INDEX "PlatformContent_key_locale_state_idx" ON "scc"."PlatformContent"("key", "locale", "state");

-- CreateIndex
CREATE UNIQUE INDEX "PlatformContent_key_locale_version_key" ON "scc"."PlatformContent"("key", "locale", "version");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleTaxRecord_expiryId_key" ON "scc"."VehicleTaxRecord"("expiryId");

-- CreateIndex
CREATE INDEX "VehicleTaxRecord_vehicleId_periodId_paidOn_idx" ON "scc"."VehicleTaxRecord"("vehicleId", "periodId", "paidOn");

-- CreateIndex
CREATE UNIQUE INDEX "InsuranceProvider_code_key" ON "scc"."InsuranceProvider"("code");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleInsurancePolicy_expiryId_key" ON "scc"."VehicleInsurancePolicy"("expiryId");

-- CreateIndex
CREATE INDEX "VehicleInsurancePolicy_vehicleId_periodId_type_idx" ON "scc"."VehicleInsurancePolicy"("vehicleId", "periodId", "type");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleInspectionRecord_expiryId_key" ON "scc"."VehicleInspectionRecord"("expiryId");

-- CreateIndex
CREATE INDEX "VehicleInspectionRecord_vehicleId_periodId_inspectedOn_idx" ON "scc"."VehicleInspectionRecord"("vehicleId", "periodId", "inspectedOn");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleComplianceExpense_expenseId_key" ON "scc"."VehicleComplianceExpense"("expenseId");

-- CreateIndex
CREATE INDEX "VehicleComplianceExpense_expiryId_idx" ON "scc"."VehicleComplianceExpense"("expiryId");

-- CreateIndex
CREATE UNIQUE INDEX "VehicleComplianceAttachment_expiryId_attachmentId_key" ON "scc"."VehicleComplianceAttachment"("expiryId", "attachmentId");

-- AddForeignKey
ALTER TABLE "scc"."UserPreference" ADD CONSTRAINT "UserPreference_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."UserPreference" ADD CONSTRAINT "UserPreference_lastVehicleId_fkey" FOREIGN KEY ("lastVehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Consent" ADD CONSTRAINT "Consent_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Garage" ADD CONSTRAINT "Garage_createdById_fkey" FOREIGN KEY ("createdById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."GarageMembership" ADD CONSTRAINT "GarageMembership_garageId_fkey" FOREIGN KEY ("garageId") REFERENCES "scc"."Garage"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."GarageMembership" ADD CONSTRAINT "GarageMembership_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleModel" ADD CONSTRAINT "VehicleModel_makeId_fkey" FOREIGN KEY ("makeId") REFERENCES "scc"."VehicleMake"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Engine" ADD CONSTRAINT "Engine_makeId_fkey" FOREIGN KEY ("makeId") REFERENCES "scc"."VehicleMake"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Engine" ADD CONSTRAINT "Engine_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleVariant" ADD CONSTRAINT "VehicleVariant_modelId_fkey" FOREIGN KEY ("modelId") REFERENCES "scc"."VehicleModel"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleVariant" ADD CONSTRAINT "VehicleVariant_engineId_fkey" FOREIGN KEY ("engineId") REFERENCES "scc"."Engine"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleVariant" ADD CONSTRAINT "VehicleVariant_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Vehicle" ADD CONSTRAINT "Vehicle_garageId_fkey" FOREIGN KEY ("garageId") REFERENCES "scc"."Garage"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Vehicle" ADD CONSTRAINT "Vehicle_makeId_fkey" FOREIGN KEY ("makeId") REFERENCES "scc"."VehicleMake"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Vehicle" ADD CONSTRAINT "Vehicle_modelId_fkey" FOREIGN KEY ("modelId") REFERENCES "scc"."VehicleModel"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Vehicle" ADD CONSTRAINT "Vehicle_variantId_fkey" FOREIGN KEY ("variantId") REFERENCES "scc"."VehicleVariant"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehiclePrivateIdentifier" ADD CONSTRAINT "VehiclePrivateIdentifier_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMembership" ADD CONSTRAINT "VehicleMembership_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMembership" ADD CONSTRAINT "VehicleMembership_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleOwnershipPeriod" ADD CONSTRAINT "VehicleOwnershipPeriod_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleOwnershipPeriod" ADD CONSTRAINT "VehicleOwnershipPeriod_garageId_fkey" FOREIGN KEY ("garageId") REFERENCES "scc"."Garage"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OdometerRecord" ADD CONSTRAINT "OdometerRecord_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OdometerRecord" ADD CONSTRAINT "OdometerRecord_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OdometerRecord" ADD CONSTRAINT "OdometerRecord_recordedById_fkey" FOREIGN KEY ("recordedById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OdometerRecord" ADD CONSTRAINT "OdometerRecord_correctionOfId_fkey" FOREIGN KEY ("correctionOfId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."UsageEstimate" ADD CONSTRAINT "UsageEstimate_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."UsageEstimate" ADD CONSTRAINT "UsageEstimate_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."UsageEstimate" ADD CONSTRAINT "UsageEstimate_baselineRecordId_fkey" FOREIGN KEY ("baselineRecordId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExpenseCategory" ADD CONSTRAINT "ExpenseCategory_parentId_fkey" FOREIGN KEY ("parentId") REFERENCES "scc"."ExpenseCategory"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Expense" ADD CONSTRAINT "Expense_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Expense" ADD CONSTRAINT "Expense_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Expense" ADD CONSTRAINT "Expense_categoryId_fkey" FOREIGN KEY ("categoryId") REFERENCES "scc"."ExpenseCategory"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Expense" ADD CONSTRAINT "Expense_recordedById_fkey" FOREIGN KEY ("recordedById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExpenseCostBreakdown" ADD CONSTRAINT "ExpenseCostBreakdown_expenseId_fkey" FOREIGN KEY ("expenseId") REFERENCES "scc"."Expense"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."FuelRecord" ADD CONSTRAINT "FuelRecord_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."FuelRecord" ADD CONSTRAINT "FuelRecord_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."FuelRecord" ADD CONSTRAINT "FuelRecord_expenseId_fkey" FOREIGN KEY ("expenseId") REFERENCES "scc"."Expense"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."FuelRecord" ADD CONSTRAINT "FuelRecord_odometerRecordId_fkey" FOREIGN KEY ("odometerRecordId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ChargingRecord" ADD CONSTRAINT "ChargingRecord_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ChargingRecord" ADD CONSTRAINT "ChargingRecord_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ChargingRecord" ADD CONSTRAINT "ChargingRecord_expenseId_fkey" FOREIGN KEY ("expenseId") REFERENCES "scc"."Expense"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ChargingRecord" ADD CONSTRAINT "ChargingRecord_odometerRecordId_fkey" FOREIGN KEY ("odometerRecordId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCategory" ADD CONSTRAINT "PartCategory_parentId_fkey" FOREIGN KEY ("parentId") REFERENCES "scc"."PartCategory"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Part" ADD CONSTRAINT "Part_manufacturerId_fkey" FOREIGN KEY ("manufacturerId") REFERENCES "scc"."Manufacturer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Part" ADD CONSTRAINT "Part_categoryId_fkey" FOREIGN KEY ("categoryId") REFERENCES "scc"."PartCategory"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OEMReference" ADD CONSTRAINT "OEMReference_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OEMReference" ADD CONSTRAINT "OEMReference_manufacturerId_fkey" FOREIGN KEY ("manufacturerId") REFERENCES "scc"."Manufacturer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."OEMReference" ADD CONSTRAINT "OEMReference_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCrossReference" ADD CONSTRAINT "PartCrossReference_fromPartId_fkey" FOREIGN KEY ("fromPartId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCrossReference" ADD CONSTRAINT "PartCrossReference_toPartId_fkey" FOREIGN KEY ("toPartId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCrossReference" ADD CONSTRAINT "PartCrossReference_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCompatibility" ADD CONSTRAINT "PartCompatibility_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCompatibility" ADD CONSTRAINT "PartCompatibility_variantId_fkey" FOREIGN KEY ("variantId") REFERENCES "scc"."VehicleVariant"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartCompatibility" ADD CONSTRAINT "PartCompatibility_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."LubricantRequirement" ADD CONSTRAINT "LubricantRequirement_variantId_fkey" FOREIGN KEY ("variantId") REFERENCES "scc"."VehicleVariant"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."LubricantRequirement" ADD CONSTRAINT "LubricantRequirement_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "scc"."MaintenanceTask"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."LubricantRequirement" ADD CONSTRAINT "LubricantRequirement_specificationId_fkey" FOREIGN KEY ("specificationId") REFERENCES "scc"."LubricantSpecification"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."LubricantRequirement" ADD CONSTRAINT "LubricantRequirement_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartLubricantSpecification" ADD CONSTRAINT "PartLubricantSpecification_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartLubricantSpecification" ADD CONSTRAINT "PartLubricantSpecification_specificationId_fkey" FOREIGN KEY ("specificationId") REFERENCES "scc"."LubricantSpecification"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PartLubricantSpecification" ADD CONSTRAINT "PartLubricantSpecification_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceProvider" ADD CONSTRAINT "ServiceProvider_organizationGarageId_fkey" FOREIGN KEY ("organizationGarageId") REFERENCES "scc"."Garage"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceLocation" ADD CONSTRAINT "ServiceLocation_providerId_fkey" FOREIGN KEY ("providerId") REFERENCES "scc"."ServiceProvider"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceRecord" ADD CONSTRAINT "ServiceRecord_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceRecord" ADD CONSTRAINT "ServiceRecord_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceRecord" ADD CONSTRAINT "ServiceRecord_odometerRecordId_fkey" FOREIGN KEY ("odometerRecordId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceRecord" ADD CONSTRAINT "ServiceRecord_providerLocationId_fkey" FOREIGN KEY ("providerLocationId") REFERENCES "scc"."ServiceLocation"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceRecord" ADD CONSTRAINT "ServiceRecord_recordedById_fkey" FOREIGN KEY ("recordedById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceLine" ADD CONSTRAINT "ServiceLine_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceLine" ADD CONSTRAINT "ServiceLine_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceExpenseLink" ADD CONSTRAINT "ServiceExpenseLink_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceExpenseLink" ADD CONSTRAINT "ServiceExpenseLink_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceExpenseLink" ADD CONSTRAINT "ServiceExpenseLink_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceExpenseLink" ADD CONSTRAINT "ServiceExpenseLink_expenseId_fkey" FOREIGN KEY ("expenseId") REFERENCES "scc"."Expense"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Warranty" ADD CONSTRAINT "Warranty_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Warranty" ADD CONSTRAINT "Warranty_serviceLineId_fkey" FOREIGN KEY ("serviceLineId") REFERENCES "scc"."ServiceLine"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."MaintenanceRule" ADD CONSTRAINT "MaintenanceRule_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "scc"."MaintenanceTask"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."MaintenanceRule" ADD CONSTRAINT "MaintenanceRule_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."MaintenanceRuleApplicability" ADD CONSTRAINT "MaintenanceRuleApplicability_ruleId_fkey" FOREIGN KEY ("ruleId") REFERENCES "scc"."MaintenanceRule"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."MaintenanceRuleApplicability" ADD CONSTRAINT "MaintenanceRuleApplicability_variantId_fkey" FOREIGN KEY ("variantId") REFERENCES "scc"."VehicleVariant"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceTaskCompletion" ADD CONSTRAINT "ServiceTaskCompletion_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceTaskCompletion" ADD CONSTRAINT "ServiceTaskCompletion_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "scc"."MaintenanceTask"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMaintenanceSchedule" ADD CONSTRAINT "VehicleMaintenanceSchedule_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMaintenanceSchedule" ADD CONSTRAINT "VehicleMaintenanceSchedule_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMaintenanceSchedule" ADD CONSTRAINT "VehicleMaintenanceSchedule_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "scc"."MaintenanceTask"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMaintenanceSchedule" ADD CONSTRAINT "VehicleMaintenanceSchedule_ruleId_fkey" FOREIGN KEY ("ruleId") REFERENCES "scc"."MaintenanceRule"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMaintenanceSchedule" ADD CONSTRAINT "VehicleMaintenanceSchedule_lastServiceRecordId_fkey" FOREIGN KEY ("lastServiceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleMaintenanceSchedule" ADD CONSTRAINT "VehicleMaintenanceSchedule_lastOdometerRecordId_fkey" FOREIGN KEY ("lastOdometerRecordId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Attachment" ADD CONSTRAINT "Attachment_ownerUserId_fkey" FOREIGN KEY ("ownerUserId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Attachment" ADD CONSTRAINT "Attachment_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Attachment" ADD CONSTRAINT "Attachment_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleDocumentExpiry" ADD CONSTRAINT "VehicleDocumentExpiry_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleDocumentExpiry" ADD CONSTRAINT "VehicleDocumentExpiry_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleDocumentExpiry" ADD CONSTRAINT "VehicleDocumentExpiry_evidenceAttachmentId_fkey" FOREIGN KEY ("evidenceAttachmentId") REFERENCES "scc"."Attachment"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleDocumentExpiry" ADD CONSTRAINT "VehicleDocumentExpiry_recordedById_fkey" FOREIGN KEY ("recordedById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleDocumentExpiry" ADD CONSTRAINT "VehicleDocumentExpiry_supersedesId_fkey" FOREIGN KEY ("supersedesId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."NotificationPreference" ADD CONSTRAINT "NotificationPreference_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Reminder" ADD CONSTRAINT "Reminder_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Reminder" ADD CONSTRAINT "Reminder_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Reminder" ADD CONSTRAINT "Reminder_scheduleId_fkey" FOREIGN KEY ("scheduleId") REFERENCES "scc"."VehicleMaintenanceSchedule"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Reminder" ADD CONSTRAINT "Reminder_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Reminder" ADD CONSTRAINT "Reminder_recipientId_fkey" FOREIGN KEY ("recipientId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."NotificationDelivery" ADD CONSTRAINT "NotificationDelivery_reminderId_fkey" FOREIGN KEY ("reminderId") REFERENCES "scc"."Reminder"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitTemplate" ADD CONSTRAINT "KitTemplate_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "scc"."MaintenanceTask"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitRequirement" ADD CONSTRAINT "KitRequirement_templateId_fkey" FOREIGN KEY ("templateId") REFERENCES "scc"."KitTemplate"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitRequirement" ADD CONSTRAINT "KitRequirement_partCategoryId_fkey" FOREIGN KEY ("partCategoryId") REFERENCES "scc"."PartCategory"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitRequirement" ADD CONSTRAINT "KitRequirement_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitRequirement" ADD CONSTRAINT "KitRequirement_specificationId_fkey" FOREIGN KEY ("specificationId") REFERENCES "scc"."LubricantSpecification"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitApplicability" ADD CONSTRAINT "KitApplicability_templateId_fkey" FOREIGN KEY ("templateId") REFERENCES "scc"."KitTemplate"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."KitApplicability" ADD CONSTRAINT "KitApplicability_variantId_fkey" FOREIGN KEY ("variantId") REFERENCES "scc"."VehicleVariant"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Seller" ADD CONSTRAINT "Seller_marketplaceId_fkey" FOREIGN KEY ("marketplaceId") REFERENCES "scc"."Marketplace"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Product" ADD CONSTRAINT "Product_manufacturerId_fkey" FOREIGN KEY ("manufacturerId") REFERENCES "scc"."Manufacturer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Product" ADD CONSTRAINT "Product_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Product" ADD CONSTRAINT "Product_partEvidenceId_fkey" FOREIGN KEY ("partEvidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Offer" ADD CONSTRAINT "Offer_marketplaceId_fkey" FOREIGN KEY ("marketplaceId") REFERENCES "scc"."Marketplace"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Offer" ADD CONSTRAINT "Offer_sellerId_fkey" FOREIGN KEY ("sellerId") REFERENCES "scc"."Seller"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Offer" ADD CONSTRAINT "Offer_productId_fkey" FOREIGN KEY ("productId") REFERENCES "scc"."Product"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PriceSnapshot" ADD CONSTRAINT "PriceSnapshot_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "scc"."Offer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SellerEvidence" ADD CONSTRAINT "SellerEvidence_sellerId_fkey" FOREIGN KEY ("sellerId") REFERENCES "scc"."Seller"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SellerEvidence" ADD CONSTRAINT "SellerEvidence_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Recommendation" ADD CONSTRAINT "Recommendation_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Recommendation" ADD CONSTRAINT "Recommendation_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Recommendation" ADD CONSTRAINT "Recommendation_templateId_fkey" FOREIGN KEY ("templateId") REFERENCES "scc"."KitTemplate"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Recommendation" ADD CONSTRAINT "Recommendation_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."RecommendationItem" ADD CONSTRAINT "RecommendationItem_recommendationId_fkey" FOREIGN KEY ("recommendationId") REFERENCES "scc"."Recommendation"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."RecommendationItem" ADD CONSTRAINT "RecommendationItem_templateId_fkey" FOREIGN KEY ("templateId") REFERENCES "scc"."KitTemplate"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."RecommendationItem" ADD CONSTRAINT "RecommendationItem_requirementId_fkey" FOREIGN KEY ("requirementId") REFERENCES "scc"."KitRequirement"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."RecommendationItem" ADD CONSTRAINT "RecommendationItem_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."RecommendationItem" ADD CONSTRAINT "RecommendationItem_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "scc"."Offer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateAccount" ADD CONSTRAINT "AffiliateAccount_marketplaceId_fkey" FOREIGN KEY ("marketplaceId") REFERENCES "scc"."Marketplace"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateLink" ADD CONSTRAINT "AffiliateLink_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "scc"."AffiliateAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateLink" ADD CONSTRAINT "AffiliateLink_marketplaceId_fkey" FOREIGN KEY ("marketplaceId") REFERENCES "scc"."Marketplace"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateLink" ADD CONSTRAINT "AffiliateLink_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "scc"."Offer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ClickEvent" ADD CONSTRAINT "ClickEvent_linkId_fkey" FOREIGN KEY ("linkId") REFERENCES "scc"."AffiliateLink"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateOrder" ADD CONSTRAINT "AffiliateOrder_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "scc"."AffiliateAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateOrder" ADD CONSTRAINT "AffiliateOrder_marketplaceId_fkey" FOREIGN KEY ("marketplaceId") REFERENCES "scc"."Marketplace"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateOrderLine" ADD CONSTRAINT "AffiliateOrderLine_orderId_fkey" FOREIGN KEY ("orderId") REFERENCES "scc"."AffiliateOrder"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateOrderLine" ADD CONSTRAINT "AffiliateOrderLine_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "scc"."AffiliateAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateOrderLine" ADD CONSTRAINT "AffiliateOrderLine_marketplaceId_fkey" FOREIGN KEY ("marketplaceId") REFERENCES "scc"."Marketplace"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliateOrderLine" ADD CONSTRAINT "AffiliateOrderLine_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "scc"."Offer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CommissionEvent" ADD CONSTRAINT "CommissionEvent_orderLineId_fkey" FOREIGN KEY ("orderLineId") REFERENCES "scc"."AffiliateOrderLine"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CommissionEvent" ADD CONSTRAINT "CommissionEvent_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "scc"."AffiliateAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AffiliatePayout" ADD CONSTRAINT "AffiliatePayout_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "scc"."AffiliateAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PayoutAllocation" ADD CONSTRAINT "PayoutAllocation_payoutId_fkey" FOREIGN KEY ("payoutId") REFERENCES "scc"."AffiliatePayout"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PayoutAllocation" ADD CONSTRAINT "PayoutAllocation_commissionEventId_fkey" FOREIGN KEY ("commissionEventId") REFERENCES "scc"."CommissionEvent"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PayoutAllocation" ADD CONSTRAINT "PayoutAllocation_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "scc"."AffiliateAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExpenseAttachment" ADD CONSTRAINT "ExpenseAttachment_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExpenseAttachment" ADD CONSTRAINT "ExpenseAttachment_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExpenseAttachment" ADD CONSTRAINT "ExpenseAttachment_expenseId_fkey" FOREIGN KEY ("expenseId") REFERENCES "scc"."Expense"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExpenseAttachment" ADD CONSTRAINT "ExpenseAttachment_attachmentId_fkey" FOREIGN KEY ("attachmentId") REFERENCES "scc"."Attachment"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceAttachment" ADD CONSTRAINT "ServiceAttachment_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceAttachment" ADD CONSTRAINT "ServiceAttachment_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceAttachment" ADD CONSTRAINT "ServiceAttachment_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceAttachment" ADD CONSTRAINT "ServiceAttachment_attachmentId_fkey" FOREIGN KEY ("attachmentId") REFERENCES "scc"."Attachment"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."Receipt" ADD CONSTRAINT "Receipt_attachmentId_fkey" FOREIGN KEY ("attachmentId") REFERENCES "scc"."Attachment"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExtractionResult" ADD CONSTRAINT "ExtractionResult_attachmentId_fkey" FOREIGN KEY ("attachmentId") REFERENCES "scc"."Attachment"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExtractionResult" ADD CONSTRAINT "ExtractionResult_receiptId_fkey" FOREIGN KEY ("receiptId") REFERENCES "scc"."Receipt"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExtractionResult" ADD CONSTRAINT "ExtractionResult_reviewedById_fkey" FOREIGN KEY ("reviewedById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceOffering" ADD CONSTRAINT "ServiceOffering_locationId_fkey" FOREIGN KEY ("locationId") REFERENCES "scc"."ServiceLocation"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceOffering" ADD CONSTRAINT "ServiceOffering_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "scc"."MaintenanceTask"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceBooking" ADD CONSTRAINT "ServiceBooking_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceBooking" ADD CONSTRAINT "ServiceBooking_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceBooking" ADD CONSTRAINT "ServiceBooking_locationId_fkey" FOREIGN KEY ("locationId") REFERENCES "scc"."ServiceLocation"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceBooking" ADD CONSTRAINT "ServiceBooking_offeringId_fkey" FOREIGN KEY ("offeringId") REFERENCES "scc"."ServiceOffering"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ServiceBooking" ADD CONSTRAINT "ServiceBooking_requestedById_fkey" FOREIGN KEY ("requestedById") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."BookingStatusEvent" ADD CONSTRAINT "BookingStatusEvent_bookingId_fkey" FOREIGN KEY ("bookingId") REFERENCES "scc"."ServiceBooking"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."BookingStatusEvent" ADD CONSTRAINT "BookingStatusEvent_actorId_fkey" FOREIGN KEY ("actorId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTransfer" ADD CONSTRAINT "VehicleTransfer_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTransfer" ADD CONSTRAINT "VehicleTransfer_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTransfer" ADD CONSTRAINT "VehicleTransfer_fromOwnerId_fkey" FOREIGN KEY ("fromOwnerId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTransfer" ADD CONSTRAINT "VehicleTransfer_targetAccountId_fkey" FOREIGN KEY ("targetAccountId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferServiceDisclosure" ADD CONSTRAINT "TransferServiceDisclosure_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferServiceDisclosure" ADD CONSTRAINT "TransferServiceDisclosure_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferServiceDisclosure" ADD CONSTRAINT "TransferServiceDisclosure_transferId_fkey" FOREIGN KEY ("transferId") REFERENCES "scc"."VehicleTransfer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferServiceDisclosure" ADD CONSTRAINT "TransferServiceDisclosure_serviceRecordId_fkey" FOREIGN KEY ("serviceRecordId") REFERENCES "scc"."ServiceRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferOdometerDisclosure" ADD CONSTRAINT "TransferOdometerDisclosure_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferOdometerDisclosure" ADD CONSTRAINT "TransferOdometerDisclosure_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferOdometerDisclosure" ADD CONSTRAINT "TransferOdometerDisclosure_transferId_fkey" FOREIGN KEY ("transferId") REFERENCES "scc"."VehicleTransfer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."TransferOdometerDisclosure" ADD CONSTRAINT "TransferOdometerDisclosure_odometerRecordId_fkey" FOREIGN KEY ("odometerRecordId") REFERENCES "scc"."OdometerRecord"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ExportRequest" ADD CONSTRAINT "ExportRequest_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."DeletionRequest" ADD CONSTRAINT "DeletionRequest_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AuditEvent" ADD CONSTRAINT "AuditEvent_actorId_fkey" FOREIGN KEY ("actorId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."AuditEvent" ADD CONSTRAINT "AuditEvent_platformOperatorId_fkey" FOREIGN KEY ("platformOperatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."ImportRowResult" ADD CONSTRAINT "ImportRowResult_batchId_fkey" FOREIGN KEY ("batchId") REFERENCES "scc"."ImportBatch"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformOperator" ADD CONSTRAINT "PlatformOperator_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRolePermission" ADD CONSTRAINT "PlatformRolePermission_roleId_fkey" FOREIGN KEY ("roleId") REFERENCES "scc"."PlatformRole"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRolePermission" ADD CONSTRAINT "PlatformRolePermission_permissionId_fkey" FOREIGN KEY ("permissionId") REFERENCES "scc"."PlatformPermission"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRolePermission" ADD CONSTRAINT "PlatformRolePermission_grantedById_fkey" FOREIGN KEY ("grantedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRoleAssignment" ADD CONSTRAINT "PlatformRoleAssignment_operatorId_fkey" FOREIGN KEY ("operatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRoleAssignment" ADD CONSTRAINT "PlatformRoleAssignment_roleId_fkey" FOREIGN KEY ("roleId") REFERENCES "scc"."PlatformRole"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRoleAssignment" ADD CONSTRAINT "PlatformRoleAssignment_grantedById_fkey" FOREIGN KEY ("grantedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformRoleAssignment" ADD CONSTRAINT "PlatformRoleAssignment_revokedById_fkey" FOREIGN KEY ("revokedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformOwnershipTransfer" ADD CONSTRAINT "PlatformOwnershipTransfer_fromOperatorId_fkey" FOREIGN KEY ("fromOperatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformOwnershipTransfer" ADD CONSTRAINT "PlatformOwnershipTransfer_toOperatorId_fkey" FOREIGN KEY ("toOperatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformSetting" ADD CONSTRAINT "PlatformSetting_changedById_fkey" FOREIGN KEY ("changedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."FeatureRelease" ADD CONSTRAINT "FeatureRelease_changedById_fkey" FOREIGN KEY ("changedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_vehicleVariantId_fkey" FOREIGN KEY ("vehicleVariantId") REFERENCES "scc"."VehicleVariant"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_partId_fkey" FOREIGN KEY ("partId") REFERENCES "scc"."Part"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_partCompatibilityId_fkey" FOREIGN KEY ("partCompatibilityId") REFERENCES "scc"."PartCompatibility"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_maintenanceRuleId_fkey" FOREIGN KEY ("maintenanceRuleId") REFERENCES "scc"."MaintenanceRule"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_kitTemplateId_fkey" FOREIGN KEY ("kitTemplateId") REFERENCES "scc"."KitTemplate"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_sellerId_fkey" FOREIGN KEY ("sellerId") REFERENCES "scc"."Seller"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_productId_fkey" FOREIGN KEY ("productId") REFERENCES "scc"."Product"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "scc"."Offer"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_serviceProviderId_fkey" FOREIGN KEY ("serviceProviderId") REFERENCES "scc"."ServiceProvider"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_evidenceId_fkey" FOREIGN KEY ("evidenceId") REFERENCES "scc"."EvidenceSource"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."CatalogReview" ADD CONSTRAINT "CatalogReview_reviewerId_fkey" FOREIGN KEY ("reviewerId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportCase" ADD CONSTRAINT "SupportCase_requesterId_fkey" FOREIGN KEY ("requesterId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportCase" ADD CONSTRAINT "SupportCase_assignedOperatorId_fkey" FOREIGN KEY ("assignedOperatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_caseId_fkey" FOREIGN KEY ("caseId") REFERENCES "scc"."SupportCase"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_requesterId_fkey" FOREIGN KEY ("requesterId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_operatorId_fkey" FOREIGN KEY ("operatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_approvedByUserId_fkey" FOREIGN KEY ("approvedByUserId") REFERENCES "scc"."AppUser"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."SupportAccessGrant" ADD CONSTRAINT "SupportAccessGrant_revokedById_fkey" FOREIGN KEY ("revokedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformOperatingCost" ADD CONSTRAINT "PlatformOperatingCost_recordedById_fkey" FOREIGN KEY ("recordedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformIncident" ADD CONSTRAINT "PlatformIncident_assignedOperatorId_fkey" FOREIGN KEY ("assignedOperatorId") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."PlatformContent" ADD CONSTRAINT "PlatformContent_changedById_fkey" FOREIGN KEY ("changedById") REFERENCES "scc"."PlatformOperator"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTaxRecord" ADD CONSTRAINT "VehicleTaxRecord_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTaxRecord" ADD CONSTRAINT "VehicleTaxRecord_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleTaxRecord" ADD CONSTRAINT "VehicleTaxRecord_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInsurancePolicy" ADD CONSTRAINT "VehicleInsurancePolicy_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInsurancePolicy" ADD CONSTRAINT "VehicleInsurancePolicy_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInsurancePolicy" ADD CONSTRAINT "VehicleInsurancePolicy_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInsurancePolicy" ADD CONSTRAINT "VehicleInsurancePolicy_providerId_fkey" FOREIGN KEY ("providerId") REFERENCES "scc"."InsuranceProvider"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInspectionRecord" ADD CONSTRAINT "VehicleInspectionRecord_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInspectionRecord" ADD CONSTRAINT "VehicleInspectionRecord_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleInspectionRecord" ADD CONSTRAINT "VehicleInspectionRecord_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceExpense" ADD CONSTRAINT "VehicleComplianceExpense_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceExpense" ADD CONSTRAINT "VehicleComplianceExpense_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceExpense" ADD CONSTRAINT "VehicleComplianceExpense_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceExpense" ADD CONSTRAINT "VehicleComplianceExpense_expenseId_fkey" FOREIGN KEY ("expenseId") REFERENCES "scc"."Expense"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceAttachment" ADD CONSTRAINT "VehicleComplianceAttachment_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceAttachment" ADD CONSTRAINT "VehicleComplianceAttachment_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceAttachment" ADD CONSTRAINT "VehicleComplianceAttachment_expiryId_fkey" FOREIGN KEY ("expiryId") REFERENCES "scc"."VehicleDocumentExpiry"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scc"."VehicleComplianceAttachment" ADD CONSTRAINT "VehicleComplianceAttachment_attachmentId_fkey" FOREIGN KEY ("attachmentId") REFERENCES "scc"."Attachment"("id") ON DELETE RESTRICT ON UPDATE CASCADE;


-- Native unique constraints for nullable fields (not Prisma compound unique selectors).
ALTER TABLE scc."Attachment" ADD CONSTRAINT "uq_attachment_scope" UNIQUE ("id", "vehicleId", "periodId");
CREATE UNIQUE INDEX "uq_OdometerRecord_vehicle_idempotency" ON scc."OdometerRecord" ("vehicleId", "idempotencyKey") WHERE "idempotencyKey" IS NOT NULL;
CREATE UNIQUE INDEX "uq_Expense_vehicle_idempotency" ON scc."Expense" ("vehicleId", "idempotencyKey") WHERE "idempotencyKey" IS NOT NULL;
CREATE UNIQUE INDEX "uq_ServiceRecord_vehicle_idempotency" ON scc."ServiceRecord" ("vehicleId", "idempotencyKey") WHERE "idempotencyKey" IS NOT NULL;
CREATE UNIQUE INDEX "uq_ServiceBooking_vehicle_idempotency" ON scc."ServiceBooking" ("vehicleId", "idempotencyKey") WHERE "idempotencyKey" IS NOT NULL;
ALTER TABLE scc."OdometerRecord" ADD CONSTRAINT "fk_OdometerRecord_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."OdometerRecord" ADD CONSTRAINT "fk_OdometerRecord_correctionOfId_scope" FOREIGN KEY ("correctionOfId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."UsageEstimate" ADD CONSTRAINT "fk_UsageEstimate_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."UsageEstimate" ADD CONSTRAINT "fk_UsageEstimate_baselineRecordId_scope" FOREIGN KEY ("baselineRecordId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."Expense" ADD CONSTRAINT "fk_Expense_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."FuelRecord" ADD CONSTRAINT "fk_FuelRecord_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."FuelRecord" ADD CONSTRAINT "fk_FuelRecord_expenseId_scope" FOREIGN KEY ("expenseId", "vehicleId", "periodId") REFERENCES scc."Expense" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."FuelRecord" ADD CONSTRAINT "fk_FuelRecord_odometerRecordId_scope" FOREIGN KEY ("odometerRecordId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ChargingRecord" ADD CONSTRAINT "fk_ChargingRecord_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."ChargingRecord" ADD CONSTRAINT "fk_ChargingRecord_expenseId_scope" FOREIGN KEY ("expenseId", "vehicleId", "periodId") REFERENCES scc."Expense" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ChargingRecord" ADD CONSTRAINT "fk_ChargingRecord_odometerRecordId_scope" FOREIGN KEY ("odometerRecordId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceRecord" ADD CONSTRAINT "fk_ServiceRecord_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceRecord" ADD CONSTRAINT "fk_ServiceRecord_odometerRecordId_scope" FOREIGN KEY ("odometerRecordId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceExpenseLink" ADD CONSTRAINT "fk_ServiceExpenseLink_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceExpenseLink" ADD CONSTRAINT "fk_ServiceExpenseLink_expenseId_scope" FOREIGN KEY ("expenseId", "vehicleId", "periodId") REFERENCES scc."Expense" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceExpenseLink" ADD CONSTRAINT "fk_ServiceExpenseLink_serviceRecordId_scope" FOREIGN KEY ("serviceRecordId", "vehicleId", "periodId") REFERENCES scc."ServiceRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleMaintenanceSchedule" ADD CONSTRAINT "fk_VehicleMaintenanceSchedule_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleMaintenanceSchedule" ADD CONSTRAINT "fk_VehicleMaintenanceSchedule_lastServiceRecordId_scope" FOREIGN KEY ("lastServiceRecordId", "vehicleId", "periodId") REFERENCES scc."ServiceRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleMaintenanceSchedule" ADD CONSTRAINT "fk_VehicleMaintenanceSchedule_lastOdometerRecordId_scope" FOREIGN KEY ("lastOdometerRecordId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."Attachment" ADD CONSTRAINT "fk_Attachment_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."Attachment" ADD CONSTRAINT "ck_Attachment_scope_pair" CHECK (("periodId" IS NULL) = ("vehicleId" IS NULL));
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT "fk_VehicleDocumentExpiry_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT "fk_VehicleDocumentExpiry_evidenceAttachmentId_scope" FOREIGN KEY ("evidenceAttachmentId", "vehicleId", "periodId") REFERENCES scc."Attachment" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."Reminder" ADD CONSTRAINT "fk_Reminder_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."Reminder" ADD CONSTRAINT "ck_Reminder_scope_pair" CHECK (("periodId" IS NULL) = ("vehicleId" IS NULL));
ALTER TABLE scc."Reminder" ADD CONSTRAINT "fk_Reminder_scheduleId_scope" FOREIGN KEY ("scheduleId", "vehicleId", "periodId") REFERENCES scc."VehicleMaintenanceSchedule" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."Reminder" ADD CONSTRAINT "fk_Reminder_expiryId_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."Recommendation" ADD CONSTRAINT "fk_Recommendation_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."ExpenseAttachment" ADD CONSTRAINT "fk_ExpenseAttachment_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."ExpenseAttachment" ADD CONSTRAINT "fk_ExpenseAttachment_expenseId_scope" FOREIGN KEY ("expenseId", "vehicleId", "periodId") REFERENCES scc."Expense" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ExpenseAttachment" ADD CONSTRAINT "fk_ExpenseAttachment_attachmentId_scope" FOREIGN KEY ("attachmentId", "vehicleId", "periodId") REFERENCES scc."Attachment" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceAttachment" ADD CONSTRAINT "fk_ServiceAttachment_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceAttachment" ADD CONSTRAINT "fk_ServiceAttachment_serviceRecordId_scope" FOREIGN KEY ("serviceRecordId", "vehicleId", "periodId") REFERENCES scc."ServiceRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceAttachment" ADD CONSTRAINT "fk_ServiceAttachment_attachmentId_scope" FOREIGN KEY ("attachmentId", "vehicleId", "periodId") REFERENCES scc."Attachment" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceBooking" ADD CONSTRAINT "fk_ServiceBooking_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleTransfer" ADD CONSTRAINT "fk_VehicleTransfer_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."TransferServiceDisclosure" ADD CONSTRAINT "fk_TransferServiceDisclosure_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."TransferServiceDisclosure" ADD CONSTRAINT "fk_TransferServiceDisclosure_serviceRecordId_scope" FOREIGN KEY ("serviceRecordId", "vehicleId", "periodId") REFERENCES scc."ServiceRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."TransferServiceDisclosure" ADD CONSTRAINT "fk_TransferServiceDisclosure_transferId_scope" FOREIGN KEY ("transferId", "vehicleId", "periodId") REFERENCES scc."VehicleTransfer" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."TransferOdometerDisclosure" ADD CONSTRAINT "fk_TransferOdometerDisclosure_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."TransferOdometerDisclosure" ADD CONSTRAINT "fk_TransferOdometerDisclosure_odometerRecordId_scope" FOREIGN KEY ("odometerRecordId", "vehicleId", "periodId") REFERENCES scc."OdometerRecord" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."TransferOdometerDisclosure" ADD CONSTRAINT "fk_TransferOdometerDisclosure_transferId_scope" FOREIGN KEY ("transferId", "vehicleId", "periodId") REFERENCES scc."VehicleTransfer" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."Vehicle" ADD CONSTRAINT "fk_vehicle_model_make" FOREIGN KEY ("modelId", "makeId") REFERENCES scc."VehicleModel" ("id", "makeId") ON DELETE RESTRICT;
ALTER TABLE scc."Vehicle" ADD CONSTRAINT "fk_vehicle_variant_model" FOREIGN KEY ("variantId", "modelId") REFERENCES scc."VehicleVariant" ("id", "modelId") ON DELETE RESTRICT;
ALTER TABLE scc."Vehicle" ADD CONSTRAINT "ck_vehicle_master_chain" CHECK (("modelId" IS NULL OR "makeId" IS NOT NULL) AND ("variantId" IS NULL OR "modelId" IS NOT NULL));
ALTER TABLE scc."Offer" ADD CONSTRAINT "fk_offer_seller_market" FOREIGN KEY ("sellerId", "marketplaceId") REFERENCES scc."Seller" ("id", "marketplaceId") ON DELETE RESTRICT;
ALTER TABLE scc."AffiliateLink" ADD CONSTRAINT "fk_link_account_market" FOREIGN KEY ("accountId", "marketplaceId") REFERENCES scc."AffiliateAccount" ("id", "marketplaceId") ON DELETE RESTRICT;
ALTER TABLE scc."AffiliateLink" ADD CONSTRAINT "fk_link_offer_market" FOREIGN KEY ("offerId", "marketplaceId") REFERENCES scc."Offer" ("id", "marketplaceId") ON DELETE RESTRICT;
ALTER TABLE scc."AffiliateOrder" ADD CONSTRAINT "fk_order_account_market" FOREIGN KEY ("accountId", "marketplaceId") REFERENCES scc."AffiliateAccount" ("id", "marketplaceId") ON DELETE RESTRICT;
ALTER TABLE scc."AffiliateOrderLine" ADD CONSTRAINT "fk_line_order_scope" FOREIGN KEY ("orderId", "accountId", "marketplaceId") REFERENCES scc."AffiliateOrder" ("id", "accountId", "marketplaceId") ON DELETE RESTRICT;
ALTER TABLE scc."AffiliateOrderLine" ADD CONSTRAINT "fk_line_offer_market" FOREIGN KEY ("offerId", "marketplaceId") REFERENCES scc."Offer" ("id", "marketplaceId") ON DELETE RESTRICT;
ALTER TABLE scc."CommissionEvent" ADD CONSTRAINT "fk_commission_line_currency" FOREIGN KEY ("orderLineId", "accountId", "currency") REFERENCES scc."AffiliateOrderLine" ("id", "accountId", "currency") ON DELETE RESTRICT;
ALTER TABLE scc."PayoutAllocation" ADD CONSTRAINT "fk_allocation_payout_scope" FOREIGN KEY ("payoutId", "accountId", "currency") REFERENCES scc."AffiliatePayout" ("id", "accountId", "currency") ON DELETE RESTRICT;
ALTER TABLE scc."PayoutAllocation" ADD CONSTRAINT "fk_allocation_commission_scope" FOREIGN KEY ("commissionEventId", "accountId", "currency") REFERENCES scc."CommissionEvent" ("id", "accountId", "currency") ON DELETE RESTRICT;
ALTER TABLE scc."RecommendationItem" ADD CONSTRAINT "fk_recitem_template" FOREIGN KEY ("recommendationId", "templateId") REFERENCES scc."Recommendation" ("id", "templateId") ON DELETE RESTRICT;
ALTER TABLE scc."RecommendationItem" ADD CONSTRAINT "fk_recitem_requirement" FOREIGN KEY ("requirementId", "templateId") REFERENCES scc."KitRequirement" ("id", "templateId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleMaintenanceSchedule" ADD CONSTRAINT "fk_schedule_rule_task" FOREIGN KEY ("ruleId", "taskId") REFERENCES scc."MaintenanceRule" ("id", "taskId") ON DELETE RESTRICT;
ALTER TABLE scc."ServiceBooking" ADD CONSTRAINT "fk_booking_offering_location" FOREIGN KEY ("offeringId", "locationId") REFERENCES scc."ServiceOffering" ("id", "locationId") ON DELETE RESTRICT;
ALTER TABLE scc."OdometerRecord" ADD CONSTRAINT "odometer_nonnegative" CHECK ("valueKm" >= 0);
ALTER TABLE scc."UsageEstimate" ADD CONSTRAINT "estimate_nonnegative" CHECK ("estimatedKm" >= 0 AND ("confidence" IS NULL OR "confidence" BETWEEN 0 AND 1));
ALTER TABLE scc."Expense" ADD CONSTRAINT "expense_positive" CHECK ("amount" > 0);
ALTER TABLE scc."ExpenseCostBreakdown" ADD CONSTRAINT "breakdown_nonnegative" CHECK ("amount" >= 0);
ALTER TABLE scc."FuelRecord" ADD CONSTRAINT "fuel_values" CHECK (("litres" IS NULL OR "litres" > 0) AND ("unitPrice" IS NULL OR "unitPrice" > 0));
ALTER TABLE scc."ChargingRecord" ADD CONSTRAINT "charging_values" CHECK (("kWh" IS NULL OR "kWh" > 0) AND ("unitPrice" IS NULL OR "unitPrice" >= 0));
ALTER TABLE scc."VehicleOwnershipPeriod" ADD CONSTRAINT "ownership_dates" CHECK ("endedAt" IS NULL OR "endedAt" > "startedAt");
ALTER TABLE scc."VehicleVariant" ADD CONSTRAINT "variant_years" CHECK ("yearFrom" IS NULL OR "yearTo" IS NULL OR "yearFrom" <= "yearTo");
ALTER TABLE scc."Warranty" ADD CONSTRAINT "warranty_target" CHECK (num_nonnulls("serviceRecordId","serviceLineId") = 1);
ALTER TABLE scc."Warranty" ADD CONSTRAINT "warranty_dates" CHECK ("startsOn" IS NULL OR "endsOn" IS NULL OR "startsOn" <= "endsOn");
ALTER TABLE scc."PartCrossReference" ADD CONSTRAINT "part_not_self" CHECK ("fromPartId" <> "toPartId");
ALTER TABLE scc."PartCompatibility" ADD CONSTRAINT "fitment_evidence" CHECK ("verificationStatus" <> 'VERIFIED' OR "verifiedAt" IS NOT NULL);
ALTER TABLE scc."PartCompatibility" ADD CONSTRAINT "fitment_dates" CHECK ("validFrom" IS NULL OR "validTo" IS NULL OR "validFrom" <= "validTo");
ALTER TABLE scc."MaintenanceRule" ADD CONSTRAINT "rule_values" CHECK (("kmInterval" IS NULL OR "kmInterval" > 0) AND ("monthInterval" IS NULL OR "monthInterval" > 0) AND (("triggerType" = 'DISTANCE' AND "kmInterval" IS NOT NULL) OR ("triggerType" = 'TIME' AND "monthInterval" IS NOT NULL) OR ("triggerType" = 'EITHER' AND "kmInterval" IS NOT NULL AND "monthInterval" IS NOT NULL) OR ("triggerType" = 'CONDITION' AND "conditionNotes" IS NOT NULL)));
ALTER TABLE scc."MaintenanceRule" ADD CONSTRAINT "rule_dates" CHECK ("effectiveFrom" IS NULL OR "effectiveTo" IS NULL OR "effectiveFrom" <= "effectiveTo");
ALTER TABLE scc."Reminder" ADD CONSTRAINT "reminder_target" CHECK (num_nonnulls("scheduleId","expiryId") <= 1 AND (num_nonnulls("scheduleId","expiryId") = 0 OR "vehicleId" IS NOT NULL));
ALTER TABLE scc."NotificationDelivery" ADD CONSTRAINT "delivery_attempt" CHECK ("attempt" > 0);
ALTER TABLE scc."KitRequirement" ADD CONSTRAINT "kit_target" CHECK (num_nonnulls("partCategoryId","partId","specificationId") = 1 AND ("quantity" IS NULL OR "quantity" > 0));
ALTER TABLE scc."RecommendationItem" ADD CONSTRAINT "recitem_qty" CHECK ("quantity" IS NULL OR "quantity" > 0);
ALTER TABLE scc."PriceSnapshot" ADD CONSTRAINT "price_nonnegative" CHECK ("price" >= 0 AND ("shipping" IS NULL OR "shipping" >= 0));
ALTER TABLE scc."Product" ADD CONSTRAINT "product_fitment_evidence" CHECK ("partId" IS NULL OR ("partEvidenceId" IS NOT NULL AND "partVerificationStatus" = 'VERIFIED'));
ALTER TABLE scc."Attachment" ADD CONSTRAINT "attachment_size" CHECK ("sizeBytes" >= 0);
ALTER TABLE scc."ExtractionResult" ADD CONSTRAINT "extraction_confidence" CHECK ("confidence" IS NULL OR "confidence" BETWEEN 0 AND 1);
ALTER TABLE scc."PayoutAllocation" ADD CONSTRAINT "allocation_positive" CHECK ("amount" > 0);
ALTER TABLE scc."Consent" ADD CONSTRAINT "consent_dates" CHECK ("revokedAt" IS NULL OR "revokedAt" >= "grantedAt");
CREATE UNIQUE INDEX ownership_one_open ON scc."VehicleOwnershipPeriod" ("vehicleId") WHERE "endedAt" IS NULL;
-- Pending: exclusion constraint for overlapping historical ownership ranges (btree_gist availability must be qualified); deferred constraint triggers or transaction-enforced invariant for Expense.kind ↔ exactly one corresponding subtype, concurrent aggregate payout allocation and cost breakdown; ensure current garage matches active ownership period. No activation before these edges are proven.
-- Platform Owner native SQL additions — candidate, not executed
ALTER TABLE scc."PlatformOperator" ADD CONSTRAINT "ck_operator_lifecycle" CHECK (("status" <> 'ACTIVE' OR "activatedAt" IS NOT NULL) AND ("status" <> 'REVOKED' OR "revokedAt" IS NOT NULL) AND ("revokedAt" IS NULL OR "status" = 'REVOKED'));
ALTER TABLE scc."PlatformRoleAssignment" ADD CONSTRAINT "ck_assignment_dates" CHECK (("expiresAt" IS NULL OR "expiresAt" > "startsAt") AND ("revokedAt" IS NULL OR "revokedAt" >= "startsAt") AND (("state" = 'REVOKED') = ("revokedAt" IS NOT NULL AND "revokedById" IS NOT NULL)));
ALTER TABLE scc."PlatformRoleAssignment" ADD CONSTRAINT "ck_no_self_grant" CHECK ("operatorId" <> "grantedById");
ALTER TABLE scc."PlatformOwnershipTransfer" ADD CONSTRAINT "ck_transfer_distinct" CHECK ("fromOperatorId" <> "toOperatorId");
ALTER TABLE scc."PlatformOwnershipTransfer" ADD CONSTRAINT "ck_transfer_lifecycle" CHECK ("expiresAt" > "createdAt" AND ("acceptedAt" IS NULL OR "acceptedAt" <= "expiresAt") AND ("completedAt" IS NULL OR ("acceptedAt" IS NOT NULL AND "completedAt" >= "acceptedAt")) AND ("state" <> 'ACCEPTED' OR "acceptedAt" IS NOT NULL) AND ("state" <> 'COMPLETED' OR "completedAt" IS NOT NULL));
ALTER TABLE scc."PlatformSetting" ADD CONSTRAINT "ck_setting_version" CHECK ("version" > 0 AND ("state" <> 'PUBLISHED' OR "publishedAt" IS NOT NULL));
ALTER TABLE scc."FeatureRelease" ADD CONSTRAINT "ck_feature_release" CHECK ("version" > 0 AND "rolloutPercent" BETWEEN 0 AND 100 AND ("endsAt" IS NULL OR "startsAt" IS NULL OR "endsAt" > "startsAt"));
ALTER TABLE scc."CatalogReview" ADD CONSTRAINT "ck_review_one_target" CHECK (num_nonnulls("vehicleVariantId", "partId", "partCompatibilityId", "maintenanceRuleId", "kitTemplateId", "sellerId", "productId", "offerId", "serviceProviderId") = 1);
ALTER TABLE scc."CatalogReview" ADD CONSTRAINT "ck_review_decision" CHECK ("state" NOT IN ('APPROVED','REJECTED') OR "decidedAt" IS NOT NULL);
ALTER TABLE scc."SupportCase" ADD CONSTRAINT "ck_case_dates" CHECK (("state" <> 'RESOLVED' OR "resolvedAt" IS NOT NULL) AND ("state" <> 'CLOSED' OR "closedAt" IS NOT NULL) AND ("closedAt" IS NULL OR "resolvedAt" IS NULL OR "closedAt" >= "resolvedAt"));
ALTER TABLE scc."SupportAccessGrant" ADD CONSTRAINT "ck_support_grant_dates" CHECK ("expiresAt" > "startsAt" AND ("approvedAt" IS NULL OR "approvedAt" <= "startsAt") AND ("state" <> 'ACTIVE' OR ("approvedByUserId" IS NOT NULL AND "approvedAt" IS NOT NULL AND "approvedByUserId" = "requesterId" AND "revokedAt" IS NULL)) AND ("state" <> 'REVOKED' OR "revokedAt" IS NOT NULL));
ALTER TABLE scc."PlatformOperatingCost" ADD CONSTRAINT "ck_operating_cost" CHECK ("amount" > 0 AND ("state" <> 'PAID' OR "paidOn" IS NOT NULL) AND ("paidOn" IS NULL OR "paidOn" >= "incurredOn"));
ALTER TABLE scc."PlatformIncident" ADD CONSTRAINT "ck_incident" CHECK ("severity" BETWEEN 1 AND 4 AND ("state" <> 'RESOLVED' OR "resolvedAt" IS NOT NULL) AND ("resolvedAt" IS NULL OR "resolvedAt" >= "detectedAt"));
ALTER TABLE scc."PlatformContent" ADD CONSTRAINT "ck_content_version" CHECK ("version" > 0 AND ("state" <> 'PUBLISHED' OR "publishedAt" IS NOT NULL));
ALTER TABLE scc."SupportAccessGrant" ADD CONSTRAINT "fk_support_case_requester" FOREIGN KEY ("caseId", "requesterId") REFERENCES scc."SupportCase" ("id", "requesterId") ON DELETE RESTRICT;
ALTER TABLE scc."SupportAccessGrant" ADD CONSTRAINT "fk_support_vehicle_period" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."AuditEvent" ADD CONSTRAINT "fk_audit_platform_identity" FOREIGN KEY ("platformOperatorId", "actorId") REFERENCES scc."PlatformOperator" ("id", "userId") ON DELETE RESTRICT;
ALTER TABLE scc."AuditEvent" ADD CONSTRAINT "ck_audit_operator_actor" CHECK ("platformOperatorId" IS NULL OR "actorId" IS NOT NULL);
CREATE UNIQUE INDEX platform_role_permission_open ON scc."PlatformRolePermission" ("roleId","permissionId") WHERE "revokedAt" IS NULL;
CREATE UNIQUE INDEX platform_assignment_active ON scc."PlatformRoleAssignment" ("operatorId","roleId") WHERE "state" = 'ACTIVE';
CREATE UNIQUE INDEX platform_transfer_open ON scc."PlatformOwnershipTransfer" ("fromOperatorId") WHERE "state" IN ('PENDING','ACCEPTED');
CREATE UNIQUE INDEX platform_setting_published ON scc."PlatformSetting" ("key","environment") WHERE "state" = 'PUBLISHED';
CREATE UNIQUE INDEX feature_release_active ON scc."FeatureRelease" ("featureKey","environment") WHERE "state" = 'ACTIVE';
CREATE UNIQUE INDEX platform_content_published ON scc."PlatformContent" ("key","locale") WHERE "state" = 'PUBLISHED';
-- Vehicle compliance native additions — candidate, not executed
ALTER TABLE scc."VehicleTaxRecord" ADD CONSTRAINT "fk_VehicleTaxRecord_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleTaxRecord" ADD CONSTRAINT "fk_VehicleTaxRecord_expiry_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId", "type") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId", "type") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleInsurancePolicy" ADD CONSTRAINT "fk_VehicleInsurancePolicy_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleInsurancePolicy" ADD CONSTRAINT "fk_VehicleInsurancePolicy_expiry_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId", "type") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId", "type") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleInspectionRecord" ADD CONSTRAINT "fk_VehicleInspectionRecord_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleInspectionRecord" ADD CONSTRAINT "fk_VehicleInspectionRecord_expiry_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId", "type") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId", "type") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceExpense" ADD CONSTRAINT "fk_VehicleComplianceExpense_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceExpense" ADD CONSTRAINT "fk_VehicleComplianceExpense_expiry_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceAttachment" ADD CONSTRAINT "fk_VehicleComplianceAttachment_period_scope" FOREIGN KEY ("periodId", "vehicleId") REFERENCES scc."VehicleOwnershipPeriod" ("id", "vehicleId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceAttachment" ADD CONSTRAINT "fk_VehicleComplianceAttachment_expiry_scope" FOREIGN KEY ("expiryId", "vehicleId", "periodId") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceExpense" ADD CONSTRAINT "fk_compliance_expense_scope" FOREIGN KEY ("expenseId", "vehicleId", "periodId") REFERENCES scc."Expense" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleComplianceAttachment" ADD CONSTRAINT "fk_compliance_attachment_scope" FOREIGN KEY ("attachmentId", "vehicleId", "periodId") REFERENCES scc."Attachment" ("id", "vehicleId", "periodId") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT "fk_compliance_renewal_scope" FOREIGN KEY ("supersedesId", "vehicleId", "periodId", "type") REFERENCES scc."VehicleDocumentExpiry" ("id", "vehicleId", "periodId", "type") ON DELETE RESTRICT;
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT "ck_compliance_validity" CHECK (("effectiveFrom" IS NULL OR "expiresOn" IS NULL OR "effectiveFrom" <= "expiresOn") AND ("supersedesId" IS NULL OR "supersedesId" <> "id"));
ALTER TABLE scc."VehicleTaxRecord" ADD CONSTRAINT "ck_tax_type" CHECK ("type" = 'ROAD_TAX' AND ("taxYear" IS NULL OR "taxYear" > 0));
ALTER TABLE scc."VehicleInsurancePolicy" ADD CONSTRAINT "ck_policy_type" CHECK ("type" IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') AND ("insuredAmount" IS NULL OR "insuredAmount" >= 0) AND ("deductible" IS NULL OR "deductible" >= 0) AND (("insuredAmount" IS NULL AND "deductible" IS NULL) OR "currency" IS NOT NULL) AND (("policyNumberCiphertext" IS NULL) = ("keyVersion" IS NULL)));
ALTER TABLE scc."VehicleInspectionRecord" ADD CONSTRAINT "ck_inspection_type" CHECK ("type" = 'INSPECTION');
