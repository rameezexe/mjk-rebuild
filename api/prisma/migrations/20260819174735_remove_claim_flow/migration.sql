/*
  Warnings:

  - You are about to drop the column `purpose` on the `PasswordToken` table. All the data in the column will be lost.

*/
-- AlterTable
ALTER TABLE "PasswordToken" DROP COLUMN "purpose";

-- DropEnum
DROP TYPE "TokenPurpose";
