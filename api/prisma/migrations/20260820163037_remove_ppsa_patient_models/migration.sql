/*
  Warnings:

  - You are about to drop the `Document` table. If the table is not empty, all the data it contains will be lost.
  - You are about to drop the `DocumentType` table. If the table is not empty, all the data it contains will be lost.
  - You are about to drop the `Patient` table. If the table is not empty, all the data it contains will be lost.
  - You are about to drop the `Task` table. If the table is not empty, all the data it contains will be lost.
  - You are about to drop the `Visit` table. If the table is not empty, all the data it contains will be lost.
  - You are about to drop the `VisitImage` table. If the table is not empty, all the data it contains will be lost.
  - You are about to drop the `VisitPatient` table. If the table is not empty, all the data it contains will be lost.

*/
-- DropForeignKey
ALTER TABLE "Document" DROP CONSTRAINT "Document_patientId_fkey";

-- DropForeignKey
ALTER TABLE "Document" DROP CONSTRAINT "Document_regionId_fkey";

-- DropForeignKey
ALTER TABLE "Document" DROP CONSTRAINT "Document_typeId_fkey";

-- DropForeignKey
ALTER TABLE "Document" DROP CONSTRAINT "Document_uploaderId_fkey";

-- DropForeignKey
ALTER TABLE "Sample" DROP CONSTRAINT "Sample_nikshayId_fkey";

-- DropForeignKey
ALTER TABLE "Task" DROP CONSTRAINT "Task_userId_fkey";

-- DropForeignKey
ALTER TABLE "Visit" DROP CONSTRAINT "Visit_facilityId_fkey";

-- DropForeignKey
ALTER TABLE "Visit" DROP CONSTRAINT "Visit_staffId_fkey";

-- DropForeignKey
ALTER TABLE "VisitImage" DROP CONSTRAINT "VisitImage_visitId_fkey";

-- DropForeignKey
ALTER TABLE "VisitPatient" DROP CONSTRAINT "VisitPatient_nikshayId_fkey";

-- DropForeignKey
ALTER TABLE "VisitPatient" DROP CONSTRAINT "VisitPatient_visitId_fkey";

-- DropTable
DROP TABLE "Document";

-- DropTable
DROP TABLE "DocumentType";

-- DropTable
DROP TABLE "Patient";

-- DropTable
DROP TABLE "Task";

-- DropTable
DROP TABLE "Visit";

-- DropTable
DROP TABLE "VisitImage";

-- DropTable
DROP TABLE "VisitPatient";

-- DropEnum
DROP TYPE "FileType";
