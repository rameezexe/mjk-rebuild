-- DropForeignKey
ALTER TABLE "Sample" DROP CONSTRAINT "Sample_collectionPointId_fkey";

-- AlterTable
ALTER TABLE "Sample" ALTER COLUMN "collectionPointId" DROP NOT NULL;

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_collectionPointId_fkey" FOREIGN KEY ("collectionPointId") REFERENCES "Facility"("hfid") ON DELETE SET NULL ON UPDATE CASCADE;
