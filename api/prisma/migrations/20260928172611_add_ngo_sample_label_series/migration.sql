-- CreateTable
CREATE TABLE "SampleLabel" (
    "code" TEXT NOT NULL,
    "serial" TEXT NOT NULL,
    "cityCode" TEXT NOT NULL,
    "specimenKind" TEXT NOT NULL,
    "year" INTEGER NOT NULL,
    "sampleId" TEXT,
    "claimedAt" TIMESTAMP(3),
    "importedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "SampleLabel_pkey" PRIMARY KEY ("code")
);

-- CreateIndex
CREATE INDEX "SampleLabel_serial_idx" ON "SampleLabel"("serial");

-- CreateIndex
CREATE INDEX "SampleLabel_cityCode_sampleId_idx" ON "SampleLabel"("cityCode", "sampleId");

-- AddForeignKey
ALTER TABLE "SampleLabel" ADD CONSTRAINT "SampleLabel_sampleId_fkey" FOREIGN KEY ("sampleId") REFERENCES "Sample"("id") ON DELETE SET NULL ON UPDATE CASCADE;
