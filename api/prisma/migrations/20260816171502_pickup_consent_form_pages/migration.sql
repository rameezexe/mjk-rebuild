-- CreateEnum
CREATE TYPE "PickupKind" AS ENUM ('HOUSE', 'HOSPITAL');

-- CreateEnum
CREATE TYPE "ConsentBy" AS ENUM ('SHARE_INDIA', 'MJK_NGO');

-- AlterTable
ALTER TABLE "Sample" ADD COLUMN     "consentBy" "ConsentBy",
ADD COLUMN     "formPhotoKeys" TEXT[] DEFAULT ARRAY[]::TEXT[],
ADD COLUMN     "pickupKind" "PickupKind",
ADD COLUMN     "pickupLocationId" TEXT,
ADD COLUMN     "pickupName" TEXT;

-- CreateTable
CREATE TABLE "PickupLocation" (
    "id" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "kind" "PickupKind" NOT NULL,
    "latitude" DOUBLE PRECISION NOT NULL,
    "longitude" DOUBLE PRECISION NOT NULL,
    "useCount" INTEGER NOT NULL DEFAULT 1,
    "createdById" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "PickupLocation_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "PickupLocation_latitude_longitude_idx" ON "PickupLocation"("latitude", "longitude");

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_pickupLocationId_fkey" FOREIGN KEY ("pickupLocationId") REFERENCES "PickupLocation"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "PickupLocation" ADD CONSTRAINT "PickupLocation_createdById_fkey" FOREIGN KEY ("createdById") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;
