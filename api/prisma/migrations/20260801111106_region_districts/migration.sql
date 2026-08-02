-- CreateTable
CREATE TABLE "RegionDistrict" (
    "id" SERIAL NOT NULL,
    "regionId" INTEGER NOT NULL,
    "district" TEXT NOT NULL,

    CONSTRAINT "RegionDistrict_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "RegionDistrict_district_key" ON "RegionDistrict"("district");

-- CreateIndex
CREATE INDEX "RegionDistrict_regionId_idx" ON "RegionDistrict"("regionId");

-- AddForeignKey
ALTER TABLE "RegionDistrict" ADD CONSTRAINT "RegionDistrict_regionId_fkey" FOREIGN KEY ("regionId") REFERENCES "Region"("id") ON DELETE CASCADE ON UPDATE CASCADE;
