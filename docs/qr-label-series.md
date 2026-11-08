# NGO QR label series (ETBIC) — design

Status: **shipped and live.** Designed 22 Sep 2026; built and deployed by
29 Sep 2026. All 11,100 labels are imported to production. The design below is
what was built — two things changed in the building and are marked **[as built]**
where they differ. Two questions remain open with the NGO (bottom of this file).

> **CHG-1 (2026-11-08):** a patient now has **nine** tubes. The NGO's single stool
> label `ST` became four, `ST-1`..`ST-4` (`STOOL_1`..`STOOL_4`), and the unused `ST`
> labels were retired. The shape regex is now
> `(ST-[1-4]|ST|TS[1-4]|SPUTUM-GA-GL)`, and the import expands an NGO `ST` code into
> the four. Where this file says six, read nine. See CHG-1 in `REMEDIATION-PLAN.md`.

## What the NGO gave us

Three city files plus a legend. Each row is one patient; each of the six columns
is one physical tube label, pre-printed:

```
0001-ETBIC-MUM/ST/2026   0001-ETBIC-MUM/TS1/2026 … TS4   0001-ETBIC-MUM/Sputum-GA-GL/2026
```

| City | Code | Serials | Labels |
|---|---|---|---|
| Mumbai | MUM | 0001–0850 | 5,100 |
| Delhi | DEL | 0001–0500 | 3,000 |
| Chennai | CHN | 0001–0500 | 3,000 |

**11,100 labels, 1,850 serials.** The NGO has confirmed this series replaces
MJK-minted codes going forward.

## Two facts that shape everything

**1. The suffixes already match our vocabulary.** One-to-one, no enum change:

| Suffix | `specimenKinds` value |
|---|---|
| `ST` | `STOOL` |
| `TS1`…`TS4` | `SWAB_1`…`SWAB_4` |
| `Sputum-GA-GL` | `SPUTUM` |

`OTHER` has no NGO label. It stays reachable only via `specimenOther` free text.

**2. A serial identifies the patient; the suffix identifies the tube.** So the
six labels sharing `0001-ETBIC-MUM` are one `Sample` with up to six tubes. This
is why `Sample.qrCode` stores the **serial**, `0001-ETBIC-MUM/2026`, and never a
suffixed code.

## What changes from today

| | Today (MJK) | ETBIC series |
|---|---|---|
| Origin | minted on demand, unbounded | finite, pre-issued |
| Validation | Crockford checksum, offline | inventory lookup |
| Persisted when printed | no | **yes — the table is the inventory** |
| Tubes per code | 1 | up to 6 share a serial |

The checksum is what we lose. `isMjkLabel` validates an MJK code offline with no
network; an ETBIC code can only be judged against the issued list. That single
difference drives the pool-sync design below.

## Data model

One new table. **`Sample` is untouched** — no column added, dropped, or
backfilled, so this is additive and reversible.

```prisma
/// One pre-printed NGO label. The table IS the issued inventory: a code that is
/// not a row here was never issued, which is the only check available since the
/// ETBIC format carries no checksum.
model SampleLabel {
  /// Full printed code, normalised uppercase: 0001-ETBIC-MUM/ST/2026
  code         String   @id
  /// The patient-level serial the six tubes share: 0001-ETBIC-MUM/2026
  serial       String
  cityCode     String   // MUM | DEL | CHN
  /// Mapped at import to STOOL | SWAB_1..SWAB_4 | SPUTUM
  specimenKind String
  year         Int
  /// Set when a rider's submission claims this tube. Null = unused stock.
  sampleId     String?
  claimedAt    DateTime?
  importedAt   DateTime @default(now())

  sample Sample? @relation(fields: [sampleId], references: [id])

  @@index([serial])
  @@index([cityCode, sampleId])   // "how many left in Mumbai"
}
```

`Sample.qrCode` is already `@unique`, and it now holds the serial — so **the
database itself prevents two samples claiming one serial.** That guarantee is
free and worth more than any application check.

## Validation, in two layers

**Layer 1 — shape, offline, both codebases:**

```
^\d{4}-ETBIC-[A-Z]{3}/(ST|TS[1-4]|SPUTUM-GA-GL)/\d{4}$
```

Distinctive enough that a food packet or UPI QR fails it. Case-insensitive on
input, normalised uppercase before storage.

**Layer 2 — was it issued:** lookup in `SampleLabel`. Authoritative, server-side.

`isMjkLabel` stays exactly as it is. 50+ live samples carry MJK codes and riders
on the old APK will keep minting them during rollout. Both formats are accepted;
the app offers only ETBIC for new collections.

### The offline problem, and the fix

Riders work in areas with bad connectivity. If layer 2 only runs at submit, a
mistyped or foreign label is rejected **after the rider has left the patient** —
the worst possible moment.

Fix: **sync the rider's city label pool to the device.**

```
GET /transport/labels/pool?city=MUM   ->  { serials: [...], updatedAt }
```

Mumbai is 850 serials — a few hundred KB, cached in the app's local store and
refreshed on login or pull-to-refresh. The app then validates against the real
issued list with no network. The server re-checks at submit as the authority.

## App flow

1. **Scan** — rider scans any tube label from the patient's set.
2. **Running list** — each scan adds a row to an on-screen list showing the
   specimen it represents ("Swab 1", "Stool"). Add more or remove one at any
   point before submit. *Deliberately not a "scan all six first" gate: the rider
   often cannot know what they'll get — a patient who can't produce sputum, a
   broken tube, two swabs instead of four.*
3. **Details** — patient form as today, but **the specimen checkboxes are gone**
   (confirmed 22 Sep). The scanned labels declare what was collected. One source
   of truth, and a mismatch becomes structurally impossible rather than something
   to validate.
4. **Submit** — `specimenKinds` is derived from the scanned set.

### Rules the app enforces on screen

- **All scanned labels must share one serial.** Scanning `0001/ST` then
  `0002/TS1` means two patients' label sets have been mixed. For TB results that
  is a wrong-patient error — reject loudly, never silently accept.
- **Re-scanning the same label is a no-op.** Riders double-scan constantly.
- **City must match the rider's assignment.** A Mumbai rider cannot use a Delhi
  label. Warn on device, enforce on server.

## Claiming, and why it needs a transaction

At submit, in one transaction:

1. `UPDATE SampleLabel SET sampleId = :id WHERE code IN (...) AND sampleId IS NULL`
2. If the updated row count ≠ the number of scanned codes, **abort** — at least
   one tube was already claimed by another sample. Return which ones.

Without the `sampleId IS NULL` guard and the count check, two riders scanning the
same physical label (a printing duplicate, or a label peeled and reused) would
both succeed and one patient's results would attach to the other's record.

## Admin panel

**[as built]** There are no tabs. The legacy MJK minting page was deleted
(`f0041b8`), so `/transport/labels` is the ETBIC series and nothing else. Three
pieces, one page:

- **Import** (`series-import.tsx`) — pick files or paste. **Reads the NGO's
  `.xlsx` workbook natively**, which the original design did not anticipate: the
  cells hold formulas like `=TEXT(ROW(E11),"0000")&"-ETBIC-MUM/TS4/2026"`, so the
  printed code exists only in the cached `<v>` value. The reader treats the
  workbook as the ZIP it is and inflates the sheets with the browser's
  `DecompressionStream("deflate-raw")` — no SheetJS, because npm `xlsx` is pinned
  at 0.18.5 with open advisories. `.csv`, `.tsv`, `.md` and `.txt` also work.
  POSTs in batches of 2,000, idempotent on `code`: the real import reported
  `11100 seen · 11100 added`, and a re-import reports them as already present
  rather than erroring. You will run it twice.
- **Stock** — per city: `Mumbai — 850 serials · 0 used · 850 left`.
- **Print** (`series-print.tsx`) — **[as built]** not in the original design.
  Renders real QR codes from `GET /transport/labels/pool?city=MUM`: pick a city,
  a starting serial and a patient count (capped at 50 = 300 stickers), then
  print. Six tubes per patient, each labelled with its specimen name. The page
  header and the import box are `print:hidden` so only the stickers reach paper.

## Rollout order — complete

All five steps shipped by 29 Sep 2026. Kept for the record, because the same
order applies to the next city block.

**API + admin first, APK second.** If the app shipped first it would scan codes
the server has never heard of. Specifically:

1. Migration + import endpoints deploy (inert — nothing reads the table yet).
2. Import all 11,100 labels; verify counts per city in admin.
3. `GET /labels/pool` live and returning Mumbai's list.
4. Submit path accepts ETBIC alongside MJK.
5. **Then** the APK, with pool sync and the new scan screen.

Old APKs keep working throughout, because MJK codes stay valid. That's what makes
this shippable without a flag day.

## Open with the NGO

The first two were resolved before the import. **3 and 4 are still open** and
will bite on a schedule, not at random — 3 when Mumbai runs dry, 4 in January.

1. ~~**Districts.**~~ **RESOLVED 22 Sep: city-level only.** The earlier mention
   of districts was a misunderstanding — the series is separated by city and
   nothing below it. The files as delivered are correct; import as-is.
2. ~~**`Sputum-GA-GL` is one label for three specimen types.**~~ **RESOLVED
   22 Sep: one scan, recorded as `SPUTUM`.** Sputum, gastric aspiration and
   gastric lavage share one barcode and that is accepted — the distinction is not
   captured for now. Deferred, not rejected: if the lab later needs to know which
   of the three arrived, it is one nullable column plus one optional form field,
   and nothing about label handling changes. Do not force the choice on riders
   until the NGO asks.
3. **Exhaustion.** Mumbai has 850 serials. At ~20 patients/day that is six weeks.
   What happens when a city runs out, and who issues the next block?
4. **2026 in the code.** Does the series reset in January, and with what year
   segment?

## Not doing

- **No checksum retrofit.** The labels are printed; we validate against the
  issued list instead.
- **No `Sample` schema change.** `specimenKinds` already carries `SWAB_1..4`
  (`schema.prisma:271`), so nothing needs remodelling.
- **No deletion of MJK support.** Not until every MJK sample has completed.
