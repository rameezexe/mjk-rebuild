-- CreateEnum
CREATE TYPE "Sex" AS ENUM ('MALE', 'FEMALE', 'OTHER');

-- AlterTable
ALTER TABLE "Sample" ADD COLUMN     "ageMonths" INTEGER,
ADD COLUMN     "ageYears" INTEGER,
ADD COLUMN     "city" TEXT,
ADD COLUMN     "fatherMobile" TEXT,
ADD COLUMN     "fatherName" TEXT,
ADD COLUMN     "guardianMobile" TEXT,
ADD COLUMN     "guardianName" TEXT,
ADD COLUMN     "irlLabId" INTEGER,
ADD COLUMN     "motherMobile" TEXT,
ADD COLUMN     "motherName" TEXT,
ADD COLUMN     "projectId" TEXT,
ADD COLUMN     "sex" "Sex",
ADD COLUMN     "specimenKinds" TEXT[] DEFAULT ARRAY[]::TEXT[],
ADD COLUMN     "specimenOther" TEXT,
ADD COLUMN     "tbDistrict" TEXT,
ADD COLUMN     "treatmentUnit" TEXT;

-- AlterTable
ALTER TABLE "SampleLeg" ADD COLUMN     "ackMobile" TEXT;

-- CreateTable
CREATE TABLE "ProgrammeCity" (
    "id" SERIAL NOT NULL,
    "name" TEXT NOT NULL,

    CONSTRAINT "ProgrammeCity_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TbDistrict" (
    "id" SERIAL NOT NULL,
    "cityId" INTEGER NOT NULL,
    "name" TEXT NOT NULL,

    CONSTRAINT "TbDistrict_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TreatmentUnit" (
    "id" SERIAL NOT NULL,
    "districtId" INTEGER NOT NULL,
    "name" TEXT NOT NULL,

    CONSTRAINT "TreatmentUnit_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "IrlLab" (
    "id" SERIAL NOT NULL,
    "cityId" INTEGER NOT NULL,
    "name" TEXT NOT NULL,
    "address" TEXT,

    CONSTRAINT "IrlLab_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "ProgrammeCity_name_key" ON "ProgrammeCity"("name");

-- CreateIndex
CREATE UNIQUE INDEX "TbDistrict_cityId_name_key" ON "TbDistrict"("cityId", "name");

-- CreateIndex
CREATE UNIQUE INDEX "TreatmentUnit_districtId_name_key" ON "TreatmentUnit"("districtId", "name");

-- CreateIndex
CREATE UNIQUE INDEX "IrlLab_cityId_name_key" ON "IrlLab"("cityId", "name");

-- AddForeignKey
ALTER TABLE "Sample" ADD CONSTRAINT "Sample_irlLabId_fkey" FOREIGN KEY ("irlLabId") REFERENCES "IrlLab"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TbDistrict" ADD CONSTRAINT "TbDistrict_cityId_fkey" FOREIGN KEY ("cityId") REFERENCES "ProgrammeCity"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TreatmentUnit" ADD CONSTRAINT "TreatmentUnit_districtId_fkey" FOREIGN KEY ("districtId") REFERENCES "TbDistrict"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IrlLab" ADD CONSTRAINT "IrlLab_cityId_fkey" FOREIGN KEY ("cityId") REFERENCES "ProgrammeCity"("id") ON DELETE CASCADE ON UPDATE CASCADE;
