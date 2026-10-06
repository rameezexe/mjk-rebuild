-- A patient's six ETBIC tubes are not all collected on one visit: stool today,
-- a swab next week. Each visit becomes a "round" with its own two legs, so one
-- trip's cold-chain reading, geofence verdict and lab signature are no longer
-- overwritten by the next trip's.
--
-- Entirely additive. Every existing leg becomes round 1 and every claimed label
-- is backfilled to round 1, so the old unique (sampleId, stage) is still
-- satisfied by the data and nothing historical changes meaning.

-- AlterTable
ALTER TABLE "Sample" ADD COLUMN     "currentRound" INTEGER NOT NULL DEFAULT 1;

-- AlterTable
ALTER TABLE "SampleLeg" ADD COLUMN     "round" INTEGER NOT NULL DEFAULT 1;

-- AlterTable
ALTER TABLE "SampleLabel" ADD COLUMN     "claimedById" TEXT,
ADD COLUMN     "round" INTEGER;

-- Tubes already claimed were all claimed on the first visit. Unused stock keeps
-- a null round -- it has not been on a trip.
UPDATE "SampleLabel" SET "round" = 1 WHERE "sampleId" IS NOT NULL;

-- Who claimed each existing tube is recoverable: before rounds existed, every
-- tube was claimed by the rider who created the sample.
UPDATE "SampleLabel" l
   SET "claimedById" = s."courierId"
  FROM "Sample" s
 WHERE l."sampleId" = s."id";

-- The journey is now unique per round rather than per sample.
DROP INDEX "SampleLeg_sampleId_stage_key";

-- CreateIndex
CREATE UNIQUE INDEX "SampleLeg_sampleId_stage_round_key" ON "SampleLeg"("sampleId", "stage", "round");

-- AddForeignKey
ALTER TABLE "SampleLabel" ADD CONSTRAINT "SampleLabel_claimedById_fkey" FOREIGN KEY ("claimedById") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;
