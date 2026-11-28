# Next change batch: plan (drafted 2026-11-28)

Sources: the owner's requests in chat on 27–28 Nov 2026, and the NGO change sheet
`~/Documents/patients-2026-11-20-Final.csv.xlsx` ("Mobile app", "Website" and the
edited export sheet). That file holds real patient data, so it stays on the
owner's laptop and must not be committed.

The work splits into two releases that ship separately:

- **Part W: website** (API + admin panel). Normal `deploy/deploy.sh`, run by
  the owner. No APK.
- **Part A: courier app**. One bundled APK, released in the order given in
  AGENTS.md (pubspec → build → rsync → `version.json` last).

Do **W first**, as the owner asked. Every item needs the owner's approval before
any code changes (AGENTS.md).

## Status (updated 2026-11-28, night)

**Part A is released: courier app 1.0.14+19, FORCED** (`min` 1.0.14), 28 Nov
2026 ~23:30 IST. PRs #26 (A1–A7 + the A5 API change, API deployed first by the
owner) and #27 (location badge fix found in preview). APK sha256
`1d9df7c8c69c38477539968c822dfe59b72a571f16d5a262a9f79953b44daa9d`, 109,319,500
bytes, signer `4816e429…bbdb`. Rollback: `version-1.0.13.json` and
`MJK-Transport-1.0.13.apk` on the box. Owner rulings for Part A: no Tamil text;
D5 "Referred From" is a label only; D6 box temperature required at pickup, optional
at the lab; D7 Project ID pre-filled, editable; D8 "Collected, not at lab"; D9 the
"Collected, not at lab" tile counts samples (tubes): with you, and collected today.
Also fixed: the app showed every collection as "Unverified" (it read the override
flag every collection sends, not the server's verdict); the home "today" started at
05:30 IST (server-local midnight on a UTC box). **Left:** W8 (Project ID data fix),
TST clean-up of 9001-ETBIC-TST (scripts ready, run by the owner), D11.

**Part W is live** (PRs #23 and #24, deployed by the owner from `main` on
2026-11-28; smoke test passed; no migrations). Shipped: W1–W7, plus
owner rulings made while building it:

- D1/D2 settled as recommended. D3: Collected = trips; trip 1 is the
  "First visit", trips 2+ are "Follow up N" (dashboard and export only).
- D4: Demographics drop **Other and Unknown entirely** (owner), not "show if > 0".
- The NGO's long tagline and note stay in the dashboard header: they asked for it.
- Charts: city bars split new participants / follow ups; specimen bars show
  counts; daily trend is bars. Transport status filter: Collected / Completed only.
- Collection → lab time leaves out gaps below zero or over a week, and says how many.

**Moved:** W8 (Project ID data fix) now ships **with the app batch**, next to A4.
**Moved:** W9 logo is an app change: now A7 (PNG supplied).

**Still open for Part A** (ask before starting): D5 "Referred From" label or new
field; D6 box temperature required or not; D7 Project ID locked (recommended) or
editable; D8 "In my bag" wording; D9 home-screen number (where, total or today);
D11 meaning of "Concent" / "Annexures".

---

## Decisions needed before starting

| # | Question | Recommendation |
|---|---|---|
| D1 | The NGO says "sample" where the system says "tube". Change only the on-screen wording? | **Yes, wording only.** Keep `Sample` = one patient and `SampleLabel` = one tube in the DB and API. |
| D2 | The export would have two columns named "Project ID" (tube code and patient Project ID). What should the tube column be called? | "Sample code" for the tube; keep "Project ID" for the patient field. |
| D3 | Does "Collected" on the dashboard count patients, trips or tubes? | Trips by their own date, plus a "New participants" column. Specimen columns count tubes. |
| D4 | NGO questions: rename "Unknown" to "Presumptive"? Drop "Other" for sex and patient type? Keep the demographics note? | The NGO answers. Hiding "Other" hides real data, so prefer "show only if > 0". |
| D5 | Is "Referred From" just a new label for Public/Private, or a new field? | Ask the NGO. A new field needs a migration and an app change. |
| D6 | "Box temperature": drop the word "(optional)", or make the field required? | Ask. Making it required blocks couriers whose thermometer is missing. |
| D7 | Project ID auto-fill: locked, or pre-filled and editable? | Pre-filled from the scanned serial, read-only. |
| D8 | "In my bag" → which exact words? | "Collected, not at lab" (fits a tile). |
| D9 | "Number under collected samples on the dashboard": app home tiles or admin? Total or today? | Ask. |
| D10 | Logo white patch: app, admin, or both? Is there a transparent PNG? | Ask for the PNG. |
| D11 | What do the bare notes "Concent" and "Annexures" in the app sheet mean? | Ask. Possibly the past-annexure item A1. |

---

## Part W: website (do first)

Files: `api/src/transport/samples.service.ts` (`dashboardReport()` ~line 540),
`admin-web/src/app/page.tsx` (dashboard + CSV export),
`admin-web/src/app/transport/page.tsx` (Sample transport),
`admin-web/src/lib/types.ts`, `admin-web/src/components/dashboard-charts`.
Read the Next.js docs in `admin-web/node_modules/next/dist/docs/` first.

**W1. Count later trips when a date filter is set** (owner, 27 Nov).
Right now the city, district and lab tables, both charts, the trend and the
demographics only count patients whose *first* visit is in range
(`inRange(s.createdAt)`). Only the patient list counts trips. Change these:
- Collected = trips collected in range, each by its own collect date.
- Submitted = that trip has a `SUBMIT_TO_LAB` leg, not the patient's overall status.
- Specimen columns = tubes claimed on trips in range (`SampleLabel.round`), not
  the patient's all-time `specimenKinds`. MJK-minted codes have no labels: fall
  back to `specimenKinds` for trip 1, as the patient list already does.
- Trend counts each trip on its own day.
- Demographics counts unique patients with any trip in range.
- New "New participants" column = first visit in range.
- With no filter, Collected becomes all trips, so it rises for patients with repeat visits.

Test example: 0002-ETBIC-MUM/2026, filtered to 13 Nov, must show 1 trip with
6 tubes. Filtered to 12 Nov, 1 trip with 2 swabs.

**W2. Dashboard wording** (NGO "Website" sheet):
- Page title "Sample and Specimen Analytical Dashboard". Description = NGO
  tagline plus the note that specimen columns overlap and don't sum to Total Collected.
- "Samples by city" → "Number of participants".
- "Specimen mix by city" → "Specimen count citywise", with number and % in the tooltip or table.
- "Patient data (N tubes)" → "Patientwise data (N samples)". Subtitle → the NGO's
  "one row per scanned sample…" text.
- Patient table headers: QR → "Sample QR Code", Tube → "Sample code" (D2),
  Patient → "Participant name", Courier → "MJK Staff".
- "Status of sample collected" → "Status of samples collected and submitted".
- Demographics per D4.

**W3. "Today's status" section.** Samples (tubes) collected today and submitted
today, as per-city tiles. Today means Indian time. Use the same trip logic as W1
for the current day, either as an extra field from `dashboardReport` or as a
small endpoint. The NGO's line: "Status of samples collected and submitted today
is presented below."

**W4. Average collection → lab time, per site.** For each trip with both legs:
`SUBMIT_TO_LAB.occurredAt − COLLECT_FROM_POINT.occurredAt`. Group by pickup site
(`pickupName` / collection point), and also show a city row. Show hours to one
decimal and the number of trips. Leave out trips still with the courier. Caveat:
round 1 of 0002-ETBIC-MUM has a collect time 11 h *before* its tube scan, so
check whether collect `occurredAt` can be typed by the courier. If so, show the
median, or guard against negative and absurd values.

**W5. Temperature.**
- Export: add "Collection temp (°C)" and "Lab temp (°C)", taken from each trip's
  two legs (`SampleLeg.temperatureC`).
- Dashboard: average transport temperature, overall and per city. Count only legs
  with a reading, and show how many readings there were.

**W6. Export CSV** (`patientsCsv` in `admin-web/src/app/page.tsx:146`):
- Add a "Sr No" column first.
- Tube → "Sample code" (D2), Courier → "MJK Staff", Patient → "Participant name".
- Add the temperature columns from W5.
- Keep the "All the documents" link.

**W7. "Rider" → "MJK Staff"** wherever the admin panel shows it (users page,
transport page, filters). Comments and DB role names stay the same.

**W8. Fix the 8 mistyped Project IDs** (data change, after a backup).
Project ID always equals the serial without `/2026`, but these were typed wrong:
0001-ETBIC-CHN (`/TS1` left on), 0003-ETBIC-DEL, 0011-ETBIC-DEL (typed as 001-),
0012-ETBIC-MUM, 0021-ETBIC-DEL, 0022-ETBIC-DEL, 0031-ETBIC-CHN, 0032-ETBIC-CHN.
Steps:
1. Prepare a read-only query listing every sample where
   `"projectId" <> split_part("qrCode", '/', 1)`.
2. The owner reviews the list.
3. The owner takes a `pg_dump` (or relies on the pre-deploy dump).
4. Run one `UPDATE … WHERE "qrCode" IN (…)` inside a transaction, with the row
   count checked before `COMMIT`. The owner runs it.

**W9. Logo white patch** in the admin header (D10).

Ship W as one or two deploys: W1 + W2 + W6 + W7 first, then W3–W5. W8 is
separate and done by hand.

---

## Part A: courier app (one APK, after W)

Ask whether anything else should go in this APK before building it.

**A1. Past annexures visible.** Keep the current card, where "Add a page" goes to
the latest visit. Add a read-only "Earlier collections" list (date + page pills)
built from `legs[].annexurePhotoKeys`. Also stop showing "Not attached" when only
earlier visits have pages. Files: `core/models.dart` (`latestAnnexureKeys`),
`screens/sample_detail_screen.dart` (`_AnnexureCard`).

**A2. Wrong "Unverified" location (STALE).** A collection takes 2+ hours, but the
app takes its GPS reading once, when the collect screen opens
(`collect_screen.dart:135`). The server accepts readings up to 120 s old
(`api/src/transport/location.service.ts:19`). Fix: take a new reading when the
courier taps submit (collect *and* lab handover; the lab leg of
0002-ETBIC-MUM round 1 was STALE too), with a "getting location…" state and the
existing override if it fails. Don't widen the server window.

**A3. Wording.** Covers the NGO sheet plus the owner's list. Strings are mostly in
`screens/scan_screen.dart`, `collect_screen.dart`, `repeat_collect_screen.dart`,
`sample_detail_screen.dart`, `submit_*`, `home_screen.dart`, `tutorial_screen.dart`.
Check for translated copies (Tamil guide) too.
- tube(s) → sample(s) on screen, for example "Scan Sample QR code", "One QR for
  one sample", "N samples scanned", "Scan each sample".
- Child → Participant ("Participants details", "Participant Name").
- "Pickup and sample box" → "Sample Pick up and cold chain tracking".
- "Lab sign-off" → "Submission to lab"; "N being handed over" → "I have submitted N samples".
- "Tubes to hand over" → "Sample selection".
- "Given to lab" → "Submitted to lab"; "In my bag" → per D8.
- Rider → MJK Staff.
- "Type of patient" → "Referred From" (D5).
- Box temperature "(optional)" per D6.

**A4. Project ID auto-fill** (D7) from the scanned serial in
`sample_form_screen.dart` (`_projectId`, ~line 102/1003). The server should also
set or validate it, so old APKs can't keep typing it wrong.

**A6. Annexure from the gallery.** The app only takes a new camera photo
(`core/photos.dart:96`, `ImageSource.camera`), so a page that exists only as a
picture (sent on WhatsApp after the paper form left with the sample) cannot be
attached. That is why 0002-ETBIC-MUM's trip-2 page was missing (28 Nov 2026):
no upload ever reached the server. Offer "Take photo" / "Choose from gallery"
for annexure pages (and consider the referral form). Fixed by hand on 28 Nov:
the owner uploaded it as admin; trip 2 went from 7 to 8 pages.

**Resolved 28 Nov:** that form's sticker is SWAB 3 ("Tongue swab No-3"), but
trip 2 had only TS4 claimed. The owner confirmed the lab received both Swab 3
and Swab 4, so TS3 was claimed on trip 2 by hand (SQL transaction, backup
first, audit-log entry) and the "Other: Swab" workaround was cleared. Likely, not
confirmed: the TS3 tube was never scanned, and once a trip is at the lab the
app cannot add a tube to it (`addTubes` refuses), so "Other: Swab" was the only
way left to record it. Worth asking the courier.

**A7 (was W9). Logo white patch** — the patch is in the app, not the admin
(the admin header has no logo image). `assets/images/logo.png` is really a
296×216 JPEG with a baked-in white background, and `widgets/common.dart:22`
puts it on a white tile on purpose. Owner supplied a real transparent PNG on
28 Nov: `~/Documents/logo_original_colors_transparent.png` (1536×1121 RGBA,
corners alpha 0, letters opaque; checked). Swap it in (scale down to ~600 px
wide to keep the APK small; keep the `logo.png` name or update `pubspec.yaml`
and `common.dart`) and drop the white tile, then check it on the dark and light
headers.

**A5. Home dashboard number** (D9) and **logo white patch** (D10).

Release: bump `pubspec.yaml`, build from `transport-app/`, rsync, check sha256,
then update `version.json`. Decide whether `min` forces the update (A2 fixes data
quality, so forcing is reasonable).

---

## Not planned

- **Checking the Nikshay ID against Ni-kshay before registration.** Not possible
  without official Ni-kshay API access through the Central TB Division or State
  TB Cell. Scraping with a staff login is ruled out (terms of use, patient-data
  law, fragile). Offer to draft the NGO's request for access.
