-- CHG-4: the annexure is recorded on every collection trip, one to five pages,
-- so it moves from the sample to that trip's collect leg.
--
-- Entirely additive. Existing legs get an empty list; the old single
-- "Sample"."annexurePhotoKey" is left in place and still shown for samples
-- captured before this change. Nothing is copied or rewritten.

-- AlterTable
ALTER TABLE "SampleLeg" ADD COLUMN     "annexurePhotoKeys" TEXT[] DEFAULT ARRAY[]::TEXT[];
