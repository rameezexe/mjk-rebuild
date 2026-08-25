-- AlterTable
ALTER TABLE "Facility" ADD COLUMN     "hub" TEXT,
ADD COLUMN     "state" TEXT;

-- AlterTable
ALTER TABLE "Sample" ADD COLUMN     "annexurePhotoKey" TEXT;

-- AlterTable
ALTER TABLE "SampleLeg" ADD COLUMN     "samplePhotoKey" TEXT;
