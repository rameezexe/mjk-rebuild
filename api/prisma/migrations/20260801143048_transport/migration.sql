-- CreateEnum
CREATE TYPE "SampleStatus" AS ENUM ('COLLECTED', 'AT_LAB', 'REPORT_COLLECTED', 'COMPLETED');

-- CreateEnum
CREATE TYPE "SampleStage" AS ENUM ('COLLECT_FROM_POINT', 'SUBMIT_TO_LAB', 'COLLECT_REPORT_FROM_LAB', 'SUBMIT_REPORT_TO_POINT');

-- CreateEnum
CREATE TYPE "PatientType" AS ENUM ('PRIVATE', 'PUBLIC');

-- CreateEnum
CREATE TYPE "TestFor" AS ENUM ('DIAGNOSIS', 'TREATMENT');

-- CreateEnum
CREATE TYPE "InvoiceKind" AS ENUM ('KILOMETER', 'SAMPLE');

-- AlterEnum
ALTER TYPE "Role" ADD VALUE 'COURIER';

-- AlterTable
ALTER TABLE "Facility" ADD COLUMN     "latitude" DOUBLE PRECISION,
ADD COLUMN     "locationSetAt" TIMESTAMP(3),
ADD COLUMN     "locationSetById" TEXT,
ADD COLUMN     "longitude" DOUBLE PRECISION,
ADD COLUMN     "photoKey" TEXT;

-- CreateTable
CREATE TABLE "Specimen" (
    "id" SERIAL NOT NULL,
    "name" TEXT NOT NULL,

    CONSTRAINT "Specimen_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TestType" (
    "id" SERIAL NOT NULL,
    "name" TEXT NOT NULL,

    CONSTRAINT "TestType_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Sample" (
    "id" TEXT NOT NULL,
    "qrCode" TEXT NOT NULL,
    "nikshayId" TEXT,
    "patientName" TEXT,
    "patientType" "PatientType",
    "testFor" "TestFor",
    "sampleCount" INTEGER NOT NULL DEFAULT 1,
    "specimenId" INTEGER,
    "testTypeId" INTEGER,
    "collectionPointId" INTEGER NOT NULL,
    "labId" INTEGER,
    "district" TEXT,
    "status" "SampleStatus" NOT NULL DEFAULT 'COLLECTED',
    "formPhotoKey" TEXT,
    "courierId" TEXT NOT NULL,
    "invoicedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Sample_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "SampleLeg" (
    "id" TEXT NOT NULL,
    "sampleId" TEXT NOT NULL,
    "stage" "SampleStage" NOT NULL,
    "facilityId" INTEGER,
    "courierId" TEXT NOT NULL,
    "odometerKm" INTEGER,
    "odometerPhotoKey" TEXT,
    "boxPhotoKey" TEXT,
    "temperatureC" DECIMAL(4,1),
    "latitude" DOUBLE PRECISION,
    "longitude" DOUBLE PRECISION,
    "address" TEXT,
    "geofenceOverridden" BOOLEAN NOT NULL DEFAULT false,
    "ackName" TEXT,
    "ackDesignation" TEXT,
    "ackSignatureKey" TEXT,
    "occurredAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "invoicedAt" TIMESTAMP(3),

    CONSTRAINT "SampleLeg_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CourierAssignment" (
    "id" SERIAL NOT NULL,
    "userId" TEXT NOT NULL,
    "district" TEXT NOT NULL,

    CONSTRAINT "CourierAssignment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CourierPing" (
    "id" BIGSERIAL NOT NULL,
    "courierId" TEXT NOT NULL,
    "latitude" DOUBLE PRECISION NOT NULL,
    "longitude" DOUBLE PRECISION NOT NULL,
    "address" TEXT,
    "sampleId" TEXT,
    "at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CourierPing_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TransportInvoice" (
    "id" TEXT NOT NULL,
    "kind" "InvoiceKind" NOT NULL,
    "district" TEXT NOT NULL,
    "fromDate" DATE NOT NULL,
    "toDate" DATE NOT NULL,
    "rate" DECIMAL(10,2) NOT NULL,
    "total" DECIMAL(12,2) NOT NULL,
    "amount" DECIMAL(12,2) NOT NULL,
    "createdById" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TransportInvoice_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TransportInvoiceItem" (
    "id" SERIAL NOT NULL,
    "invoiceId" TEXT NOT NULL,
    "sampleId" TEXT NOT NULL,
    "kilometers" INTEGER,

    CONSTRAINT "TransportInvoiceItem_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "Specimen_name_key" ON "Specimen"("name");

-- CreateIndex
CREATE UNIQUE INDEX "TestType_name_key" ON "TestType"("name");

-- CreateIndex
CREATE UNIQUE INDEX "Sample_qrCode_key" ON "Sample"("qrCode");

-- CreateIndex
CREATE INDEX "Sample_status_idx" ON "Sample"("status");

-- CreateIndex
CREATE INDEX "Sample_district_idx" ON "Sample"("district");

-- CreateIndex
CREATE INDEX "Sample_courierId_idx" ON "Sample"("courierId");

-- CreateIndex
CREATE INDEX "SampleLeg_courierId_idx" ON "SampleLeg"("courierId");

-- CreateIndex
CREATE UNIQUE INDEX "SampleLeg_sampleId_stage_key" ON "SampleLeg"("sampleId", "stage");

-- CreateIndex
CREATE UNIQUE INDEX "CourierAssignment_userId_district_key" ON "CourierAssignment"("userId", "district");

-- CreateIndex
CREATE INDEX "CourierPing_courierId_at_idx" ON "CourierPing"("courierId", "at");

-- CreateIndex
CREATE INDEX "TransportInvoice_district_kind_idx" ON "TransportInvoice"("district", "kind");

-- CreateIndex
CREATE UNIQUE INDEX "TransportInvoiceItem_invoiceId_sampleId_key" ON "TransportInvoiceItem"("invoiceId", "sampleId");

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_specimenId_fkey" FOREIGN KEY ("specimenId") REFERENCES "Specimen"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_testTypeId_fkey" FOREIGN KEY ("testTypeId") REFERENCES "TestType"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_collectionPointId_fkey" FOREIGN KEY ("collectionPointId") REFERENCES "Facility"("hfid") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_labId_fkey" FOREIGN KEY ("labId") REFERENCES "Facility"("hfid") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_courierId_fkey" FOREIGN KEY ("courierId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_nikshayId_fkey" FOREIGN KEY ("nikshayId") REFERENCES "Patient"("nikshayId") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SampleLeg" ADD CONSTRAINT "SampleLeg_sampleId_fkey" FOREIGN KEY ("sampleId") REFERENCES "Sample"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SampleLeg" ADD CONSTRAINT "SampleLeg_facilityId_fkey" FOREIGN KEY ("facilityId") REFERENCES "Facility"("hfid") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SampleLeg" ADD CONSTRAINT "SampleLeg_courierId_fkey" FOREIGN KEY ("courierId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CourierAssignment" ADD CONSTRAINT "CourierAssignment_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CourierPing" ADD CONSTRAINT "CourierPing_courierId_fkey" FOREIGN KEY ("courierId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TransportInvoice" ADD CONSTRAINT "TransportInvoice_createdById_fkey" FOREIGN KEY ("createdById") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TransportInvoiceItem" ADD CONSTRAINT "TransportInvoiceItem_invoiceId_fkey" FOREIGN KEY ("invoiceId") REFERENCES "TransportInvoice"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TransportInvoiceItem" ADD CONSTRAINT "TransportInvoiceItem_sampleId_fkey" FOREIGN KEY ("sampleId") REFERENCES "Sample"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
