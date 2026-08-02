/*
  Warnings:

  - Added the required column `capturedAt` to the `CourierPing` table without a default value. This is not possible if the table is not empty.

*/
-- CreateEnum
CREATE TYPE "LocationCheck" AS ENUM ('VERIFIED', 'OUT_OF_RANGE', 'STALE', 'INACCURATE', 'MOCKED', 'IMPLAUSIBLE', 'NO_LOCATION');

-- AlterTable
ALTER TABLE "CourierPing" ADD COLUMN     "accuracyM" DOUBLE PRECISION,
ADD COLUMN     "capturedAt" TIMESTAMP(3) NOT NULL,
ADD COLUMN     "isMocked" BOOLEAN NOT NULL DEFAULT false,
ADD COLUMN     "speedMps" DOUBLE PRECISION;

-- AlterTable
ALTER TABLE "Sample" ADD COLUMN     "gpsDistanceM" INTEGER;

-- AlterTable
ALTER TABLE "SampleLeg" ADD COLUMN     "accuracyM" DOUBLE PRECISION,
ADD COLUMN     "distanceM" INTEGER,
ADD COLUMN     "locationCheck" "LocationCheck" NOT NULL DEFAULT 'NO_LOCATION';

-- CreateIndex
CREATE INDEX "CourierPing_sampleId_idx" ON "CourierPing"("sampleId");
