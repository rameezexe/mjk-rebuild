-- CHG-1: four stool tubes per patient. Each serial's single `…/ST/2026` label
-- becomes `ST-1`..`ST-4` (specimenKind STOOL_1..STOOL_4). Data only; no schema
-- change.
--
-- 1. Add the four stool labels to every serial that has an `ST` label. Where
--    that `ST` was already claimed by a sample, it *is* the patient's first
--    stool, so ST-1 is skipped and only ST-2..ST-4 are added. ON CONFLICT
--    makes a re-run harmless.
INSERT INTO "SampleLabel" ("code", "serial", "cityCode", "specimenKind", "year")
SELECT replace(l."code", '/ST/', '/ST-' || n || '/'),
       l."serial",
       l."cityCode",
       'STOOL_' || n,
       l."year"
FROM "SampleLabel" l
CROSS JOIN generate_series(1, 4) AS n
WHERE l."specimenKind" = 'STOOL'
  AND l."code" LIKE '%/ST/%'
  AND NOT (n = 1 AND l."sampleId" IS NOT NULL)
ON CONFLICT ("code") DO NOTHING;

-- 2. Retire the unused single `ST` labels (owner's ruling, 2026-11-08). A
--    printed `ST` sticker not yet on a tube stops scanning from here on; claimed
--    ones stay, because a sample's history points at them.
DELETE FROM "SampleLabel"
WHERE "specimenKind" = 'STOOL'
  AND "code" LIKE '%/ST/%'
  AND "sampleId" IS NULL;
