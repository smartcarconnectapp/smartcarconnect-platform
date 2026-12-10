-- A00 additive fleet schema, no activation or seed data.
BEGIN;

CREATE TYPE "scc"."FleetRole" AS ENUM ('OWNER', 'FLEET_MANAGER', 'FINANCE', 'DRIVER');

CREATE TABLE "scc"."FleetOrganization" (
  "id" UUID NOT NULL,
  "garageId" UUID NOT NULL,
  "garageKind" "scc"."GarageKind" NOT NULL DEFAULT 'ORGANIZATION',
  "legalName" TEXT,
  "displayName" TEXT NOT NULL,
  "status" "scc"."CatalogStatus" NOT NULL DEFAULT 'DRAFT',
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "FleetOrganization_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "FleetOrganization_garageId_key" ON "scc"."FleetOrganization" ("garageId");

CREATE TABLE "scc"."FleetMembership" (
  "id" UUID NOT NULL,
  "garageId" UUID NOT NULL,
  "userId" UUID NOT NULL,
  "role" "scc"."FleetRole" NOT NULL,
  "status" "scc"."MembershipStatus" NOT NULL DEFAULT 'ACTIVE',
  "joinedAt" TIMESTAMPTZ(3) NOT NULL,
  "revokedAt" TIMESTAMPTZ(3),
  "grantedById" UUID NOT NULL,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "FleetMembership_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "FleetMembership_garageId_userId_key" ON "scc"."FleetMembership" ("garageId", "userId");

CREATE UNIQUE INDEX "FleetMembership_id_garageId_userId_key" ON "scc"."FleetMembership" ("id", "garageId", "userId");

CREATE INDEX "FleetMembership_userId_status_idx" ON "scc"."FleetMembership" ("userId", "status");

CREATE INDEX "FleetMembership_garageId_role_status_idx" ON "scc"."FleetMembership" ("garageId", "role", "status");

CREATE TABLE "scc"."FleetDriverAssignment" (
  "id" UUID NOT NULL,
  "membershipId" UUID NOT NULL,
  "garageId" UUID NOT NULL,
  "userId" UUID NOT NULL,
  "vehicleId" UUID NOT NULL,
  "periodId" UUID NOT NULL,
  "assignedById" UUID NOT NULL,
  "startsAt" TIMESTAMPTZ(3) NOT NULL,
  "endsAt" TIMESTAMPTZ(3),
  "revokedAt" TIMESTAMPTZ(3),
  "reason" TEXT,
  "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(3) NOT NULL,
  CONSTRAINT "FleetDriverAssignment_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "FleetDriverAssignment_id_vehicleId_periodId_userId_key" ON "scc"."FleetDriverAssignment" ("id", "vehicleId", "periodId", "userId");

CREATE INDEX "FleetDriverAssignment_garageId_userId_startsAt_idx" ON "scc"."FleetDriverAssignment" ("garageId", "userId", "startsAt");

CREATE INDEX "FleetDriverAssignment_vehicleId_periodId_startsAt_idx" ON "scc"."FleetDriverAssignment" ("vehicleId", "periodId", "startsAt");

ALTER TABLE "scc"."FleetOrganization" ADD CONSTRAINT "FleetOrganization_garageId_fkey" FOREIGN KEY ("garageId") REFERENCES "scc"."Garage" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetMembership" ADD CONSTRAINT "FleetMembership_garageId_fkey" FOREIGN KEY ("garageId") REFERENCES "scc"."Garage" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetMembership" ADD CONSTRAINT "FleetMembership_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetMembership" ADD CONSTRAINT "FleetMembership_grantedById_fkey" FOREIGN KEY ("grantedById") REFERENCES "scc"."AppUser" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "FleetDriverAssignment_membershipId_fkey" FOREIGN KEY ("membershipId") REFERENCES "scc"."FleetMembership" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "FleetDriverAssignment_garageId_fkey" FOREIGN KEY ("garageId") REFERENCES "scc"."Garage" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "FleetDriverAssignment_userId_fkey" FOREIGN KEY ("userId") REFERENCES "scc"."AppUser" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "FleetDriverAssignment_vehicleId_fkey" FOREIGN KEY ("vehicleId") REFERENCES "scc"."Vehicle" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "FleetDriverAssignment_periodId_fkey" FOREIGN KEY ("periodId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "FleetDriverAssignment_assignedById_fkey" FOREIGN KEY ("assignedById") REFERENCES "scc"."AppUser" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE UNIQUE INDEX "garage_id_kind_key" ON "scc"."Garage" ("id", "kind");

CREATE UNIQUE INDEX "ownership_id_vehicle_garage_key" ON "scc"."VehicleOwnershipPeriod" ("id", "vehicleId", "garageId");

ALTER TABLE "scc"."Expense" ADD COLUMN "driverAssignmentId" UUID;

ALTER TABLE "scc"."Expense" ADD CONSTRAINT "Expense_driverAssignmentId_fkey" FOREIGN KEY ("driverAssignmentId") REFERENCES "scc"."FleetDriverAssignment" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."OdometerRecord" ADD COLUMN "driverAssignmentId" UUID;

ALTER TABLE "scc"."OdometerRecord" ADD CONSTRAINT "OdometerRecord_driverAssignmentId_fkey" FOREIGN KEY ("driverAssignmentId") REFERENCES "scc"."FleetDriverAssignment" ("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "scc"."FleetOrganization" ADD CONSTRAINT "fk_fleet_org_kind" FOREIGN KEY ("garageId", "garageKind") REFERENCES "scc"."Garage" ("id", "kind") ON DELETE RESTRICT;

ALTER TABLE "scc"."FleetOrganization" ADD CONSTRAINT "ck_fleet_org_kind" CHECK ("garageKind" = 'ORGANIZATION');

ALTER TABLE "scc"."FleetMembership" ADD CONSTRAINT "fk_fleet_member_org" FOREIGN KEY ("garageId") REFERENCES "scc"."FleetOrganization" ("garageId") ON DELETE RESTRICT;

ALTER TABLE "scc"."FleetMembership" ADD CONSTRAINT "ck_fleet_member_dates" CHECK (("status" = 'REVOKED') = ("revokedAt" IS NOT NULL) AND ("revokedAt" IS NULL OR "revokedAt" >= "joinedAt"));

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "fk_fda_member_scope" FOREIGN KEY ("membershipId", "garageId", "userId") REFERENCES "scc"."FleetMembership" ("id", "garageId", "userId") ON DELETE RESTRICT;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "fk_fda_vehicle_period_org" FOREIGN KEY ("periodId", "vehicleId", "garageId") REFERENCES "scc"."VehicleOwnershipPeriod" ("id", "vehicleId", "garageId") ON DELETE RESTRICT;

ALTER TABLE "scc"."FleetDriverAssignment" ADD CONSTRAINT "ck_fda_dates" CHECK (("endsAt" IS NULL OR "endsAt" > "startsAt") AND ("revokedAt" IS NULL OR "revokedAt" >= "startsAt"));

ALTER TABLE "scc"."Expense" ADD CONSTRAINT "fk_Expense_driver_scope" FOREIGN KEY ("driverAssignmentId", "vehicleId", "periodId", "recordedById") REFERENCES "scc"."FleetDriverAssignment" ("id", "vehicleId", "periodId", "userId") ON DELETE RESTRICT;

ALTER TABLE "scc"."OdometerRecord" ADD CONSTRAINT "fk_OdometerRecord_driver_scope" FOREIGN KEY ("driverAssignmentId", "vehicleId", "periodId", "recordedById") REFERENCES "scc"."FleetDriverAssignment" ("id", "vehicleId", "periodId", "userId") ON DELETE RESTRICT;

COMMIT;
