-- CreateTable
CREATE TABLE "UserTbDistrict" (
    "userId" TEXT NOT NULL,
    "tbDistrictId" INTEGER NOT NULL,

    CONSTRAINT "UserTbDistrict_pkey" PRIMARY KEY ("userId","tbDistrictId")
);

-- CreateIndex
CREATE INDEX "UserTbDistrict_tbDistrictId_idx" ON "UserTbDistrict"("tbDistrictId");

-- AddForeignKey
ALTER TABLE "UserTbDistrict" ADD CONSTRAINT "UserTbDistrict_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "UserTbDistrict" ADD CONSTRAINT "UserTbDistrict_tbDistrictId_fkey" FOREIGN KEY ("tbDistrictId") REFERENCES "TbDistrict"("id") ON DELETE CASCADE ON UPDATE CASCADE;
