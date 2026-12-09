-- Repeat collection of a tube already collected (lab rejected it, it leaked).
-- An admin asks for it; a rider collects it on a later trip of the same sample.
--
-- Entirely additive: one new empty table. No existing row is read or changed.

-- CreateTable
CREATE TABLE "TubeRepeat" (
    "id" TEXT NOT NULL,
    "sampleId" TEXT NOT NULL,
    "labelCode" TEXT NOT NULL,
    "note" TEXT,
    "requestedById" TEXT NOT NULL,
    "requestedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "round" INTEGER,
    "collectedAt" TIMESTAMP(3),
    "collectedById" TEXT,

    CONSTRAINT "TubeRepeat_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "TubeRepeat_sampleId_idx" ON "TubeRepeat"("sampleId");

-- CreateIndex
CREATE INDEX "TubeRepeat_round_idx" ON "TubeRepeat"("round");

-- AddForeignKey
ALTER TABLE "TubeRepeat" ADD CONSTRAINT "TubeRepeat_sampleId_fkey" FOREIGN KEY ("sampleId") REFERENCES "Sample"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TubeRepeat" ADD CONSTRAINT "TubeRepeat_labelCode_fkey" FOREIGN KEY ("labelCode") REFERENCES "SampleLabel"("code") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TubeRepeat" ADD CONSTRAINT "TubeRepeat_requestedById_fkey" FOREIGN KEY ("requestedById") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TubeRepeat" ADD CONSTRAINT "TubeRepeat_collectedById_fkey" FOREIGN KEY ("collectedById") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

