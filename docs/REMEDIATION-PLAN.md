# Remediation plan — MJK Transport

Written 2026-09-29 after a device test of v1.0.7 surfaced a data-loss bug, followed
by a static review of the whole write path and the API's authorization.

Everything below was found by reading the code, not by exercising the running
system. Line numbers were taken at `572e79a` and still resolve except where a
line is marked otherwise. **Re-read each cited line before changing it** — some
of these files move around.

**Status at 2026-11-20, 01:00 IST. OPS-1 and OPS-2 are DONE** (Part 5 has the details),
and two admin-panel changes are live: PR #19, merge `ee69138`, `deploy.sh` smoke test
passed, one additive migration (`20261119120000_add_viewer_role`).
- **View-only role (`VIEWER`)** for the Share India team. It sees every city and can read
  the dashboard, its CSV export, sample detail and photos, but can write nothing. The API
  allows it on exactly five GET routes, and `api/src/auth/viewer-role.spec.ts` fails if
  any other route opens to it. The menu shows only Dashboard and Status of Sample
  Collected. The prod login `viewer@shareindia.com` was inserted directly with psql; that
  domain may not be an inbox anyone reads, so **never use Forgot password on it**.
  Change its password with a bcrypt hash and an `UPDATE` run on the box.
- **Patient export: one row per collection trip** (Trip column, "1 of 2"). Before this,
  later trips were folded into trip 1's row and missed by the date filter. The date
  filter and trend chart now use the Indian day; on the UTC box they were 5.5 h off. The
  CSV now carries a UTF-8 BOM for Excel. The summary sheets still count patients.

Courier app 1.0.13 (PR #18) is still the live forced build. Open items: reprint sticker
sheets, SEC-1's AWS half, OPS-4, partial lab hand-over (option B, later).

**Status at 2026-11-13, 01:30 IST. 1.0.12+17 is RELEASED and the update is FORCED**
(`min` = `1.0.12`). The API went out first (PR #13, merge `43b6979`, `deploy.sh`, smoke
test passed, no migrations), then the app fixes found on the owner's handset (PR #14,
merge `b355d14`, app only: BUG-14..16 below). APK sha256 `af6472427d4f…8bef84`, matching
on both ends (`MJK-Transport-1.0.12.apk` and `MJK-Transport.apk`); `version.json`
published last. Owner tested on a handset (Samsung, Android 17) against the live API:
the add-tubes flow on TST serials, a second visit, the stale-card fix, the all-or-nothing
lab tick and the shorter GPS wait. Rollback: the 1.0.11 `version.json` is in git history
(`min` = `1.0.11`); `MJK-Transport-1.0.11.apk` is still on the box. 119 app tests, clean
`flutter analyze`. **Data:** the ST-1 label repair ran on 2026-11-12 (OPS-5). **Still to
do:** OPS-2 nightly backup (owner chose to do it after the release); OPS-1 test data,
now larger; reprint sticker sheets; SEC-1's AWS half. **Part 8 has the details.**

**Status at 2026-11-08, evening. 1.0.11+12 is RELEASED and the update is FORCED**
(`min` = `1.0.11`). Merged in #8 (`f368f12`) and deployed with `deploy.sh`, so the
CHG-1 migration has run on the box. The owner installed the APK over 1.0.10 on a
handset and passed: an ST-1 scan, re-adding a box photo, and the lab geofence override.
Session expiry was not tried on the phone (covered by the flow tests only). APK sha256
`6a9c9b51…1edc1cd9`, matching on both ends (`MJK-Transport-1.0.11.apk` and
`MJK-Transport.apk`); `version.json` published last. Rollback: `MJK-Transport-1.0.10.apk`
is still on the box and the old `version.json` is at `a1830e8`, but 1.0.10 cannot scan
the new stool labels. **Still to do:** reprint sticker sheets (old single `ST` stickers
no longer scan); SEC-1's AWS half.

**Status at 2026-11-08, release 1.0.11 (go-live).** CHG-1, BUG-4..7 and SEC-1 (code
half)/SEC-4/SEC-5 are merged into branch `release-1.0.11`, and `pubspec.yaml` is bumped
to `1.0.11+12`. **Not deployed, APK not built, `version.json` untouched.** On the merged
branch: 82 app tests, clean `flutter analyze`, API and admin build. Preflight on the box
(read-only): 0 photo keys outside the `samples/<id>/<file>` shape, so SEC-1 hides
nothing; 1,900 single `ST` labels, 15 claimed. The migration therefore keeps 15, deletes
1,885 and adds 7,585 (`ST-1`..`ST-4` per serial, minus ST-1 where `ST` was claimed).
Keystore backed up off the laptop by the owner (OPS-3), sha256 `b380a989…7049`.
Remaining order: handset test → `deploy.sh` → APK to `/srv/mjk/downloads/` →
`version.json` with `min` = `1.0.11` (forced) → reprint sticker sheets. Stool cannot be
recorded between the API deploy and the APK. SEC-1's AWS half (role scope, separate
backup bucket) is still open.

**Status at 2026-11-08, security.** SEC-1 (code half), SEC-4 and SEC-5 are on branch
`fix-sec-1-4-5`. They ship with `chg-1-four-stool-tubes` and `fix-bug-4-6-7` (BUG-4..7)
in one API deploy and one forced APK; riders start 2026-11-09. SEC-1 still needs the
owner's AWS checks; see the item.

**Status at 2026-11-08, bugs.** Riders start on **2026-11-09**, and the owner wants
everything fixed before that deploy. **BUG-4, BUG-5, BUG-6 and BUG-7 are built on
branch `fix-bug-4-6-7`** (API + app; see each item; BUG-5 also fixes photo uploads on a
repeat trip by a second rider), and CHG-1 is on `chg-1-four-stool-tubes`.
They ship together: one API deploy, one forced APK. 70 app tests and a clean analyze.
Nothing has been tried on a handset.

**Status at 2026-11-08, CHG-1.** CHG-1 (four stool tubes) is **built on branch
`chg-1-four-stool-tubes`; not merged, not deployed, no APK.** Owner's rulings: unused
single `ST` labels are **retired** (deleted by the migration), and the four stool
stickers share **one STOOL band**. See CHG-1 in Part 7 for what changed and the release
order — the API deploy and the forced APK must go out together. API typechecked,
migration rehearsed twice on a scratch database, admin built, 61 app tests and a clean
`flutter analyze`. Nothing opened in a browser or on a handset.

**Status at 2026-11-08, earlier. CHG-4 + CHG-5 (app) are released as `1.0.10+11`, and
the update is FORCED** (`min` = `1.0.10`, owner's ruling: 1.0.9 never asks for an
annexure on a repeat or rescue visit). Merged in #5 (`e28b2ca`) and #6 (`fb01ccb`);
deployed, and migration `20261107120000_add_leg_annexure_pages` confirmed applied on
the box (06:49 UTC). The owner checked a PDF and it looked fine. The APK is signed with
`~/.android/debug.keystore` (cert SHA-256 `48:16:E4:…:BB:DB`), and its sha256 is
`746baf27…3ad2bc4c`, matching on both ends (`MJK-Transport-1.0.10.apk` and
`MJK-Transport.apk`). `version.json` was published last (`54fdbcc`). Rollback:
`MJK-Transport-1.0.9.apk` is still on the box, and the old `version.json` is at `842795d`.
**Not yet tried on a handset:** install 1.0.10 and record a repeat or rescue visit with
two annexure pages. **Next in the batch: CHG-1.**

**Status at 2026-11-07, CHG-4.** CHG-4 is **built on branch `chg-4-annexure-per-trip`,
not merged, not deployed, not on a phone.** It needs a migration, the API, the admin
panel and an APK; see CHG-4 in Part 7 for what changed and the release order. The APK
is **not built** and `pubspec.yaml` is **not bumped**: CHG-5's app part goes into the
same APK and is still to be done. Typechecked, admin built, 58 app tests and a clean
`flutter analyze`. Nothing opened in a browser or on a handset.

**Status at 2026-11-07, earlier.** CHG-3 + CHG-2 are **done**: merged in PR #3
(`c9e7d88`), deployed, and checked by the owner in Chrome's print preview on the
live site. The sticker sheet prints landscape, nine across, with no sidebar and no
browser header or footer, and page 2 keeps its top margin. The bold participant ID
wrapped at its last hyphen (`0001-ETBIC-` / `CHN`) at 11 px; it is now 10 px,
tight-tracked and `whitespace-nowrap` (`1254ced`, PR #4), deployed, and checked by the
owner in print preview: every ID sits on one line. A multi-page
*sample PDF* has not been checked separately; the sticker sheet suggests its margin
repeats too. **Next in the batch: CHG-4.**

**Status at 2026-11-07, later.** CHG-5 (admin part) and CHG-6 are **deployed**
(`7bf5aca`, merged in PR #1). The owner checked one PDF: the layout was right, but
Route and "From site" were empty for a house pickup. The fix (`5c927e0`, PR #2) is
**deployed and checked by the owner on the live site**: the PDF for `0007-ETBIC-MUM/2026`
reads "Patient's house → Demo Lab-Bandra Office", and the list rows show real routes.
CHG-5 (admin) and CHG-6 are **done**. CHG-5's courier-app part waits for the CHG-4
APK. **Next in the batch: CHG-3 + CHG-2.** Read CHG-3's note about the browser's
print header and footer.

**Status at 2026-11-07.** A new batch of six owner-requested changes, **CHG-1..6**,
is planned and ruled in **Part 7**, and none of it is built. CHG-3, -4, -5 and -6 are
ready to build, and so is CHG-2: the participant ID turned out to be the serial
without its year. CHG-1's codes are `ST-1`..`ST-4`. Everything else on this list is unchanged.

**Status at 2026-10-18.** Two changes outside this backlog, both deployed and live; no
app release, nothing else on this list moved:

- `0847362` — admin: a **Download PDF** button on a Completed sample's detail panel
  (`admin-web/src/app/transport/sample-report.tsx`). It lays out the whole record —
  run details, tubes with trip and rider, every stage grouped by trip with its photos
  and signature, then the annexure and referral form pages — and hands it to the
  browser's print dialog, which saves it as `MJK-<serial>.pdf`. The button hides while
  a later trip has the sample reopened. No API change: the admin endpoints already
  returned leg rounds and tubes. Typechecked and built, but **not opened in a browser
  before it shipped** — check one PDF's photos the first time it is used. It reads
  photos through `photo-url`, so SEC-1 applies to it as to every other admin photo.
- `4f26424` — both lock files regenerated with `npm install --package-lock-only`. npm
  11 on the owner's laptop refused `npm ci` over missing optional `@emnapi/*` peers,
  which stopped `deploy.sh` at step 1 before anything reached the box. Lock-file only;
  no existing package changed version.

**Status at 2026-10-07. FEAT-1, BUG-2 and BUG-3 are all shipped and live** — API
deployed and `1.0.9+10` published (`45e23c9`), `min` left at `1.0.7` so the update is
an optional prompt.

**Read this before anything else: none of it was tested on a phone.** Not BUG-2's nine
`force-stop` cases, not BUG-3's rescue, not FEAT-1's repeat-collection flow. The
owner shipped knowingly to get the data-loss fix to riders. What backs it is 52 unit
tests, a clean analyze, a verified release build, and a migration rehearsed against a
restore of production — none of which touches the camera, the signature pad, the
lifecycle callbacks, or a real upload.

**So the first jobs of the next session are verification, not new work:**
1. Run BUG-2's acceptance matrix on a handset (the list is in its section). Record the
   results there.
2. Rescue `9001-ETBIC-TST/2026` through the new BUG-3 row — the cheapest live test of
   that item, and it clears OPS-1 as a side effect.
3. Walk one repeat collection end to end on a phone.

If a rider reports lost or duplicated work before that happens, suspect BUG-2's resume
first and see the hazard note in its section.

**Status at 2026-10-06.** One new item: **FEAT-1** (Part 6) — a second collection trip
on the same ETBIC serial. Ruled with the owner and **built end to end, API and app,
all of it uncommitted and none of it deployed.** The API half was verified against a
database seeded to production's shape and then migrated; the app half passes `analyze`
and 29 tests but **has never run on a phone.** Next step is a device test, not a
release. The migration is additive and the API accepts first collections exactly as
before, so it is safe to deploy ahead of the APK — and must be, or an APK would post
rounds the server cannot store. FEAT-1 does **not** depend on BUG-3; that earlier
claim is corrected in the item itself.

**Status at 2026-10-04.** BUG-1 is done (`4691d84`). **BUG-2 is designed and ruled
but not built** — the owner's four decisions are recorded in its section, along with
three correctness findings from re-reading the code, and the line numbers in its edit
table were verified that day. No app code has changed for it. Everything else on this
list is untouched. Two changes outside this backlog also landed, both in files cited
below, which is why some line numbers moved:

- `abccc0e` — admin: printed stickers now carry a group band (shape + word) so a
  rider can tell the six tubes apart. Live.
- `bcd9de2` — app: the scanner paces accepted scans and confirms each one, and
  the scan list shows the same group mark as the sticker. **Released** in 1.0.8+9
  on 2026-10-04, together with BUG-1's guard.

---

## 0. Context for whoever picks this up

**The app.** Flutter 3 courier app (`transport-app/`), NestJS 11 API (`api/`),
Next.js 16 static-export admin (`admin-web/`). Production is a single EC2 box
behind nginx, Postgres on the same host, photos in S3 (`mjk-transport-doc`),
pm2 cluster with 2 workers on ~1.9 GB RAM.

**Who uses it.** ~6 couriers moving paediatric TB specimens for an NGO. They work
one-handed, outdoors, on cheap Android phones, often with poor signal, standing in
front of a family. A failure that loses their work costs a real re-collection from
a child.

**Rules of engagement (non-negotiable, set by the repo owner):**
- The human runs every command that touches production. Do not SSH to the box, run
  `deploy.sh`, or invoke AWS CLI against the NGO account. Explain the command, hand
  it over, wait for the pasted output.
- Get explicit approval before any code change, with an explanation of what will
  change.
- Before anything destructive: state the blast radius, confirm a backup exists, get
  an explicit "go".
- No secrets in chat.
- One step at a time.

**Domain rule.** Transport has exactly **two** leg stages: `COLLECT_FROM_POINT` and
`SUBMIT_TO_LAB`. Report stages in the enum are legacy and unused.

**`admin-web/AGENTS.md`** warns that this Next.js version differs from training
data — read `node_modules/next/dist/docs/` before writing admin code.

**Release process.** Bump `transport-app/pubspec.yaml`, build with
`flutter build apk --release --dart-define=API_BASE=https://52-66-64-79.nip.io/api`,
rsync the APK to `/srv/mjk/downloads/` (versioned copy first, then
`MJK-Transport.apk`), then `deploy/version.json` **last**. Verify with the sha256.
Current release: **1.0.8+9**, `min` forced to 1.0.7 — so 1.0.8 is an *optional*
prompt and a rider mid-round keeps their "Later". 1.0.8 shipped `bcd9de2` (scanner
pacing, tube group on screen) and `4691d84` (BUG-1's back-navigation guard). It was
**not exercised on a device before release**: `flutter analyze` was clean and the
signature was checked against `~/.android/debug.keystore`, nothing more.

**Signing.** Release APKs are signed with `~/.android/debug.keystore` on the owner's
Mac (`android/app/build.gradle.kts:36`). That file exists in one place only. Losing
it means no courier install can ever be updated again.

---

## Part 1 — Data loss in the collect flow (fix first)

These six are one problem wearing six hats: **a collection exists only in RAM, and
nothing guards the exits.** Fix in the order given — each makes the next easier to
verify.

BUG-1 guarded the exits. The collection still exists only in RAM, so BUG-2 is now
the whole of the remaining problem.

### BUG-1 — No back-navigation guard anywhere — **DONE `4691d84`**

| | |
|---|---|
| **Severity** | ~~P0 — most likely cause of real-world loss~~ fixed 2026-10-04 |
| **Symptom** | One accidental edge swipe mid-form discards the entire collection. No confirmation, no recovery. |
| **Root cause** | There is no `PopScope` in `transport-app/lib/screens/` at all. Verified by grep across the directory; the only `PopScope` in the app is in `core/update_check.dart` for the forced-update dialog. |

Android gesture navigation makes back an edge swipe. The collect form scrolls and
contains a signature pad that captures drags — accidental triggers are routine, not
exotic.

**What shipped.** `showDiscardDialog` in `widgets/common.dart`, and a `PopScope`
on both collect screens driven by a `_hasWork` getter. An untouched screen still
pops immediately, keeping the native gesture, so the guard is silent until there
is something to protect.

The two screens say different things on purpose, because back does not mean the
same thing on each. `SampleFormScreen` is **pushed**, so step one is still on the
stack and going back returns to it with the scan, box photo, temperature and form
pages intact — only what was typed is at stake. `CollectScreen` is reached by
`pushReplacement` from the scan screen, so leaving it drops the scanned tubes with
nothing to return to; its dialog mentions the tubes, and only when there are some.
Overstating the loss on the details screen would train riders to dismiss it.

Mid-save the gesture is **refused** rather than confirmed, with a snackbar saying
so — silence would read as a frozen app. Imperative pops bypass `PopScope`, so the
save path's `popUntil(isFirst)` is unaffected (confirmed against Flutter's own
`pop_scope.0.dart` example).

**Still open from this item.** The submit-flow screens have no guard yet — the
plan was always to do them once the collect path was proven, and it now is.

**What it does not fix.** It narrows the window that strands a sample; it does not
close it. A process death still loses everything, which is BUG-2.

---

### BUG-2 — In-progress collection is never persisted — **BUILT 2026-10-06, NOT device-tested**

| | |
|---|---|
| **Severity** | P0 |
| **Symptom** | Closing the app, or Android killing it in the background, loses the entire collection: scanned tubes, box photo, temperature, annexure, form pages, contacts, signature. |
| **Root cause** | Nothing writes a draft. `CollectDraft` and `SampleFormData` have no serialization. Photos are in-memory `Uint8List`. |

**Evidence.** Every writer to `LocalCache` is a *read* cache: `label_pool.dart:89`,
`home_screen.dart:51`, `samples_screen.dart:43`, `sample_detail_screen.dart:46`.
No draft anywhere.

This is not only user-initiated. Android kills backgrounded apps under memory
pressure, and this app holds several photos in RAM while using the camera. A rider
who checks WhatsApp for thirty seconds on a low-end handset can return to an empty
form.

**Verified again 2026-10-04, before starting:**
- `submit_draft.dart` is **not** a persistence model despite the name — it is a
  plain in-memory session object, exactly like `CollectDraft`. Do not read it
  expecting a pattern to copy.
- There is **no** `WidgetsBindingObserver` or `didChangeAppLifecycleState`
  anywhere in the app. The lifecycle trigger below is new ground, not a hook into
  something existing.
- **`path_provider` is not a dependency.** It has to be added before a draft can
  be written to disk at all.
- BUG-1 added a `_hasWork` getter to each collect screen that already enumerates
  the fields worth saving. They are the natural starting list for what `meta.json`
  has to serialize — `collect_screen.dart` for step one, `sample_form_screen.dart`
  for step two.

**Fix — new `core/draft_store.dart`.**

*Storage layout*, under `<appDocumentsDirectory>/collect-draft/`:
- `meta.json` — serialized `CollectDraft` + all `SampleFormData` fields + scanned
  label codes + `schemaVersion` + `startedAt`
- photo files alongside: `annexure.jpg`, `box.jpg`, `form-0.jpg`…
  (the signature is **not** a file — see finding 3 below)

Photos go to disk as files, referenced by path. They are the bulk of the payload
and the reason an in-memory draft dies.

**Do not use `LocalCache`.** `core/auth.dart:99` calls `LocalCache.instance.clear()`
on sign-out. A 401 mid-collection would erase the draft at the exact moment it
matters most.

*Also persist the saver's progress* — `SampleSaver._sampleId`, `_legDone` **and
`_uploaded`**. This is what makes BUG-3 self-healing going forward: resume
**continues** an interrupted save rather than creating a second sample. `_uploaded`
is not optional; finding 1 below says why.

*Write triggers*, all three needed:
1. After each photo capture and each step transition — cheap, natural checkpoints.
2. Debounced (~2 s) while typing form fields.
3. `AppLifecycleState.paused` / `inactive` via `WidgetsBindingObserver` — **this is
   the one that catches the OS kill**, because Android delivers it before killing.

*Resume UX.* Home screen checks for a draft on load and shows a card — *"Unfinished
collection — 9001-ETBIC-TST/2026, started 21:42"* — with **Resume** and **Discard**
(discard confirms). Resume rehydrates and jumps to the right step.

*Cleared* on successful save.

**Decisions — ruled by the owner 2026-10-04. Build to these.**
- **Sign-out with a draft open.** The draft survives a 401 auto-sign-out — the rider
  is mid-collection and did not choose to leave. An *explicit* sign-out warns and
  asks; discarding patient PII is the rider's choice, never a side effect. The 401
  path in `core/auth.dart` is left alone.
- **App upgrade with a draft open.** `schemaVersion` mismatch → discard with a plain
  message. Never try to migrate a shape.
- **Stale drafts.** Past 48 hours the resume card offers Discard first and shows the
  age.
- **One draft at a time.** Starting a new collection with a draft open prompts.

**Three findings from reading the code on 2026-10-04, before building. Each is a
correctness problem, not a preference.**

*1. The saver's resume state must include `_uploaded`, not just `_sampleId` and
`_legDone`.* Form photos **accumulate** server-side rather than replace:
`api/src/transport/samples.service.ts:1164-1172` pushes onto `formPhotoKeys` and
throws past `FORM_PAGES_MAX` (5). So a resume that re-uploads duplicates the pages
already there, and past the cap fails outright with a message about page count that
has nothing to do with anything the rider did. Without `_uploaded` on disk, the
acceptance test below ("resume **completes** the existing sample") cannot pass. The
other slots (`annexure`, `box`, `signature`) assign rather than push, so re-uploading
them is idempotent in the database — it only orphans the previous S3 object. Persist
them anyway: it saves a rider on 2G from re-sending megabytes.

Shape: a `SampleSaver.resume({sampleId, legDone, uploaded, onProgress})` constructor,
with `onProgress` firing after `_createSample`, after the leg, and after each `_put`,
so the draft on disk never lags the server by more than one step.

*2. Restoring city/district offline will crash.* `_loadGeography`
(`sample_form_screen.dart:146-158`) swallows `ApiException`, so with no signal
`_cities` stays empty. Assigning a restored `_city` whose object is not in `items`
makes `DropdownButtonFormField` assert — a crash on resume, in exactly the no-signal
conditions this whole feature exists for. Persist the selected city's and district's
full JSON subtree, seed `_cities` from it synchronously on resume, then let the fetch
replace it and re-match by `id`. Note also that `_city` and `_district` are **absent**
from the step-two `_hasWork` getter: that getter is a starting point for what to
serialize, not the whole set.

*3. Persist the signature as stroke points, not a PNG.* The signature only becomes
bytes at save time, in `_buildSignatureImage()`. `signature: 6.4.0` exposes
`controller.points` and a `points` setter over `Point(Offset, PointType, pressure)`,
so `[{x, y, t, p}]` is a few KB, restores into a live editable pad, and avoids
rasterizing on every checkpoint.

*Identity fields.* `qrCode` and `labelCodes` arrive as `CollectScreen` widget
arguments from `scan_screen.dart:337-339`, not as screen state. `meta.json` must
carry them explicitly or a resumed draft has no patient.

*Photo write discipline.* Photos are ~1600px JPEG at q82 (`core/photos.dart:96-99`),
so up to 7 of them is 2–3.5 MB. Write each file **once at capture** and let the
checkpoints rewrite only `meta.json`. Rewriting the payload on every debounce would
stall the UI at the moment the OS is about to kill the process.

**Edit sites** (verified to resolve 2026-10-04):

| File | Change |
|---|---|
| `pubspec.yaml` | add `path_provider` (absent; `sqflite` + `path` are present but the database dir is the wrong home for drafts) |
| `core/draft_store.dart` | new |
| `core/collect_draft.dart` | `toJson`/`fromJson`; a path-backed `UploadFile` variant |
| `core/location.dart` | `Fix.fromJson` (`toJson` already exists at :27) |
| `core/sample_saver.dart` | `SampleSaver.resume`, `onProgress`; `SampleFormData` ser/de |
| `screens/collect_screen.dart` | observer; checkpoint at `_captureBox:130`, `_captureFormPage:159`, `_continue:221`; 2 s debounce on both controllers |
| `screens/sample_form_screen.dart` | observer + debounce; rehydrate in `initState:112`; `clear()` after the save at :278 |
| `screens/home_screen.dart` | resume card in the `ListView` at :136, above the tracking banner; check in `_load:43` |
| `screens/scan_screen.dart` | "draft already open" prompt in `_continue:333` |
| `core/auth.dart` | explicit-sign-out warning only |

Two commits: store plus serialization first, screen wiring second, so the first is
reviewable alone.

**Acceptance — test each with `adb shell am force-stop in.mjkngo.mjk_transport`:**
- Kill after scanning tubes → resume restores the tubes.
- Kill after the box photo → resume restores the image, not a blank slot.
- Kill mid-form → resume restores every field including the signature.
- Kill after Save started but before it finished → resume **completes** the existing
  sample; it does not create a second one. Verify in the admin panel that exactly one
  sample exists.
- Kill after 2 of 4 form pages uploaded → resume, then confirm the admin panel shows
  **4** pages, not 6. This is finding 1.
- Kill mid-form in airplane mode, resume still offline → the form opens with the city
  and district intact and does not crash. This is finding 2.
- Airplane mode throughout → draft survives.
- Sign out and back in → behaves per the rulings above.
- Successful save → draft directory is empty.

**Effort.** Largest item here. Plan a dedicated session: a few hundred lines plus a
full hour of deliberate on-device testing.

**Risk.** Touches the flow that currently works in production. A half-working resume
that silently loses data is **worse** than no resume, because riders will trust it.
Do not ship this on the tail end of another day's work.

---

**[as built 2026-10-06] Built to the plan above. All three findings held.**

`core/draft_store.dart` is new: `DraftStore` (a singleton over
`<appDocs>/collect-draft/`), `CollectionDraftSnapshot`, and `FormDraft`. Photos are
written **once at capture** and only referenced afterwards; checkpoints rewrite
`meta.json` alone, through a temp file and a rename, because rename is atomic and a
kill halfway through a direct write leaves truncated JSON — a draft that cannot be
parsed is a draft that is gone. An unparseable or wrong-version draft is cleared and
reported as "no draft" rather than thrown.

Each finding was confirmed in the code before building to it, and each is now covered
by a test:

1. **`uploaded` is on disk.** `api/src/transport/samples.service.ts:1359` does push
   form pages and refuse a sixth, exactly as the finding said. `SaverProgress`
   (`sampleId`, `legDone`, `roundOpened`, `uploaded`) is persisted, and
   `SampleSaver.resume(from:)` picks up from it. `onProgress` fires after the create,
   after the leg and after **each** upload, so the draft never lags the server by more
   than one step. `test/sample_saver_resume_test.dart` asserts that a resume after
   2-of-4 pages sends exactly 2 more.
2. **The geography is persisted whole.** `ProgrammeCity.toJson` /
   `ProgrammeTbDistrict.toJson` were added, and the restore seeds `_cities` from the
   draft so the dropdown has an item for its value with no network at all.
   **One trap the plan did not mention:** `_restore` and `_loadGeography` both write
   that list and either can land first, so seeding unconditionally would discard a
   list that had just arrived and leave the rider one city. The restore prefers the
   fetched list when it is already there; the fetch re-matches the restored selection
   **by id**, because a restored object is a different instance and the dropdown
   compares by identity.
3. **The signature is persisted as stroke points.** `[{x, y, p, t}]` over
   `Point(Offset, PointType, pressure)` — confirmed against `signature-6.4.0`. It
   restores into a live pad the rider can still correct, and nothing is rasterised
   until save.

**Write triggers**, all three as specified: at each photo capture and the step-one →
step-two transition; a 2 s debounce on every text controller **and on the signature
controller** (it is a `ValueNotifier` over its points, so watching it is free, and the
signature is the most tedious thing to redo); and
`didChangeAppLifecycleState` on `paused`/`inactive`, which is the one that catches the
OS kill.

**Not persisted deliberately:** a rescue (BUG-3) or a later collection (FEAT-1). Both
record against a sample that already exists, and the draft is here to protect the
*creation* of one — persisting them would put a resume card on the home screen for a
sample already in the system. `_draftable` is the single switch.

**Rulings, all implemented.** 401 sign-out leaves the draft alone (`core/auth.dart`
untouched); explicit sign-out asks first, and signs out either way; `schemaVersion`
mismatch discards; past 48 h the resume card leads with **Discard** and states the
age; starting a different patient with a draft open prompts before overwriting it.

**Verified — and the limits of that.** `flutter analyze` clean, 52 tests pass (19 new
across `draft_store_test.dart` and `sample_saver_resume_test.dart`), and a debug APK
builds, which is what confirms the new `path_provider` plugin actually registers.

**SHIPPED IN 1.0.9 ON 2026-10-07 WITHOUT THE ACCEPTANCE MATRIX.** The owner's call,
made knowingly and twice. Read this before trusting anything above:

- **None of the nine acceptance tests have ever been run.** Not before the release and
  not since. What is proven is that drafts *serialise and resume correctly* — 52 unit
  tests — not that Android delivers `paused` in time to checkpoint on a given handset,
  which is the only thing that makes the feature work at all.
- So the list above is no longer a gate; it is a **post-release watch list**, and it is
  still owed. Run it on a phone and record the result here.
- `min` was deliberately left at `1.0.7`, so 1.0.9 is an *optional* prompt. A rider
  who has not tapped Update is on 1.0.8 and unaffected, which is what keeps a rollback
  cheap — point `MJK-Transport.apk` back at the 1.0.8 copy on the box and revert
  `version.json`. Android will not downgrade anyone who already updated.

**The failure to watch for** is not a crash. It is a resume that looks like it worked
and quietly files a duplicate, or loses a photo — because riders will trust the resume
card once they have seen it work. Finding 1 is the specific hazard: form pages
accumulate server-side, so the symptom is a sample with six pages instead of four, or
two samples for one child. Both are visible in the admin panel and neither raises an
error anywhere.

---

### BUG-3 — A sample with no collect leg is a permanent dead end — **BUILT 2026-10-06, not device-tested**

| | |
|---|---|
| **Severity** | P0 |
| **Symptom** | Sample row exists, `COLLECT_FROM_POINT` missing. Six ETBIC labels consumed. Unreachable from both ends. Live example: `9001-ETBIC-TST/2026`. |
| **Root cause** | Sample creation and the collect leg are two non-atomic calls (`core/sample_saver.dart` — `_createSample`, then `POST /legs`). If the second fails or the screen is left, the saver's in-memory resume state dies with it. |

**Why there is no way back:**
- Re-scanning finds an existing sample, so `scan_screen.dart:_openOrCollect` routes
  to `SampleDetailScreen`.
- That screen's Progress rows are display-only `ListTile`s with **no `onTap`**
  (`sample_detail_screen.dart:314-345`).
- Submit-to-lab is entered from the home screen, and the server refuses out-of-order
  stages: `samples.service.ts:1021` → `Record "collect from point" first`.

The `facilityId` crash fixed in `572e79a` was the common trigger, but **any** network
drop between the two calls reproduces it.

**Fix.** Make the Progress row tappable when it is the next stage and not yet
recorded, opening a screen that captures *only that leg* — GPS fix, box photo,
temperature, ack name/designation, signature — and `POST`s to
`/transport/samples/:id/legs`.

The honest cost: that capture UI currently lives inside `CollectScreen` /
`SampleFormScreen`, entangled with creating a new sample. Doing it properly means
extracting the leg-capture portion into a widget both paths share. Mostly moving
existing code, roughly 150–200 lines.

**Rejected alternative.** A quick dialog that posts a leg with GPS and ack only, no
photo. It would unstick samples but records a leg with less evidence than a normal
one, polluting the audit trail for a programme that exists to produce auditable
chain-of-custody. Not worth it.

**Acceptance.**
- A sample with a missing collect leg shows a tappable row.
- Recording it produces a leg indistinguishable from a normal collection.
- A sample with all stages recorded shows no tappable rows.
- Ownership still enforced — a courier cannot complete another courier's sample.

**Note.** BUG-2's persisted `_sampleId`/`_legDone` prevents *future* orphans. BUG-3
is still needed: it rescues the ones already stranded, and cases where the draft was
discarded.

**[as built] Built on FEAT-1's machinery, and much smaller than estimated.** The
150–200 line extraction above did not happen and is not needed: FEAT-1 had already
parameterised `CollectScreen` for a sample that exists, and `RepeatCollectScreen`
already captures a leg and nothing else. BUG-3 is the same path with `rescue: true`
and no tubes to claim — `SampleSaver.saveRound` skips opening a round when the draft
carries no labels, because there is nothing to claim and the round already exists.

**[as built] Only the collection row is tappable, not every unrecorded stage.** The
plan said "the next stage"; handing over at the lab is a batch flow — check in, line
list, one acknowledgement for a whole delivery — and a single-sample shortcut would
skip the lab choice that flow exists to make. `Sample.needsCollectionRecorded` is the
condition, so it is covered by tests rather than buried in a widget.

**Verified.** `flutter analyze` clean; the condition is covered by four tests in
`test/sample_rounds_test.dart`, including a *later* round interrupted before its leg
landed. **Shipped in 1.0.9 on 2026-10-07, never device-tested.** The stranded live
sample (`9001-ETBIC-TST/2026`, OPS-1) has **not** been rescued — doing so is now the
cheapest real test of this item, and it is still outstanding.

---

### BUG-4 — Upload failures and timeouts are invisible — **BUILT on branch `fix-bug-4-6-7`, not device-tested**

**As built.** Every request, uploads included, goes through `_send`, which turns a
timeout, `SocketException`, `HttpException` or `http.ClientException` into
`ApiException(0, …)`. Uploads now go through the injected client and keep a
2-minute timeout. The scan screen's own `on TimeoutException` workaround is gone,
because a timeout now arrives as status 0 and takes the offline-pool path.
Covered by `test/api_client_test.dart`.

| | |
|---|---|
| **Severity** | P1 |
| **Symptom** | On a slow or dropping connection the rider gets **no error dialog**. The spinner just clears. They cannot tell success from failure, so they either redo work that saved or walk away from work that didn't. |
| **Root cause** | Two distinct gaps in `core/api_client.dart`. |

1. `_send` (line 181) catches `SocketException` and `HttpException` but **not
   `TimeoutException`**, despite setting a 30 s timeout on line 183.
2. `upload` (line 155) and `uploadBytes` (line 177) **bypass `_send` entirely** —
   `request.send().timeout(...)` with no try/catch at all. So a dropped connection
   during a photo upload throws a raw `SocketException` that no `on ApiException`
   handler catches.

Callers only catch `ApiException`: `sample_form_screen.dart:282`,
`submit_ack_screen.dart:137`. Anything else escapes; the `finally` clears the
spinner and the rider sees nothing.

**Fix.** Route both upload methods through the same error translation as `_send`,
and add `on TimeoutException` to it.

Map timeouts to **`ApiException(0, …)`**, not a new code. `scan_screen.dart:190`
already treats `statusCode == 0` as "server unreachable" and routes to the
cached-pool offline path, so timeouts inherit behaviour that is already designed and
tested rather than becoming a fourth failure shape.

Suggested message: *"The server is not responding. Check your signal and try again."*

**Files.** `core/api_client.dart` only. Roughly 10 lines. No UI change.

**Acceptance.**
- Airplane mode during a photo upload → error dialog appears.
- Throttled connection causing a >30 s request → error dialog appears, spinner clears.
- Scanning while unreachable still reaches the offline pool path.

**Do this early** — it makes every other bug on this list debuggable, because
failures stop being silent.

---

### BUG-5 — Box photo and signature cannot be re-attached — **BUILT on branch `fix-bug-4-6-7`, not device-tested**

**As built.** `SampleLeg.missingEvidence` says what a stage of the trip on screen
lacks: a collection without its box photo or signature (both required to save it),
or a lab hand-over without its signature (its box photo is optional). The detail
screen shows each one in the warning colour with **Add now**: the camera for the
box, or a new `SignatureCaptureScreen` for the signature. The upload is sent with
`?stage=`, so it lands on this trip's leg for that stage.

**Found while building, and fixed with it:** `attachPhoto` was **creator-only**
(`assertOwnership`), while `recordLeg` allows anyone on the sample (`assertAccess`).
So since FEAT-1 (1.0.9), when a *different* rider recorded a repeat trip, the leg
saved and then every photo, signature and annexure page for it was refused with
"Not your sample". `attachPhoto` now uses `assertAccess`, and `assertOwnership` is
gone.

| | |
|---|---|
| **Severity** | P1 |
| **Symptom** | If those uploads fail after the leg is recorded, the evidence is permanently missing and nobody is told. |
| **Root cause** | `sample_detail_screen.dart` offers re-attach for `PhotoSlot.annexure` (line 255) and `PhotoSlot.form` (line 306) only. |

Photos upload **after** the leg (`sample_saver.dart`, "Photos last" comment), so this
is the ordinary outcome of signal dropping at the end of a save.

**Fix.** Add re-attach affordances for the box photo and signature, and surface
missing-evidence state on the detail screen rather than leaving a silent gap. Note
these are stage-scoped — the upload endpoint takes `?stage=`, so the UI must attach
them to the right leg.

**Acceptance.** A sample whose box photo failed shows it as missing and allows
re-capture; the re-uploaded photo lands on the correct stage.

---

### BUG-6 — A 401 is never handled — **BUILT on branch `fix-bug-4-6-7`, not device-tested**

**As built.** `ApiClient.onUnauthorized` fires on a 401 to any request made while a
token is stored (sign-in excluded). `AuthController` signs out once, sets
"Your session expired. Please sign in again.", and the sign-in screen shows it.
`_Root` pops every pushed screen, because otherwise the sign-in screen would swap in
*under* them. The collect draft survives: it lives in `DraftStore`'s directory, and
sign-out clears only `LocalCache`. Only `/auth/login` (and the unauthenticated reset
flows) return 401 for anything other than a dead session. Checked in the API.

| | |
|---|---|
| **Severity** | P1, and **live now** |
| **Symptom** | When the token expires, every action fails with a bare "Unauthorized". Nothing tells the rider to sign in again. If it happens at Save, the collection dies with it. |
| **Root cause** | `ApiException.isUnauthorized` (`api_client.dart:24`) is **defined and never used** — grep finds no call site. `signOut()` is reachable only from the home-screen menu (`home_screen.dart:121`). |

`JWT_EXPIRES_IN` defaults to **30 days** (`api/src/auth/auth.module.ts:19`). Couriers
were onboarded around 26 Aug 2026, so this window is already open.

**Fix.** Central handling: on `isUnauthorized`, clear the token, route to login with
an explicit message — *"Your session expired. Please sign in again."*

**Interacts with BUG-2.** Do not let the auto-sign-out wipe an in-progress draft.
This is why the draft must not live in `LocalCache` (cleared at `auth.dart:99`).

**Acceptance.** With a manually expired/garbage token, any action routes to login
with the message; after signing back in, an in-progress draft is still there.

---

## Part 2 — Field blocker

### BUG-7 — Geofence override points at a button that does not exist — **BUILT on branch `fix-bug-4-6-7`, not device-tested**

**As built, both halves, plus a third found while building:**
- Check-in screen: outside the radius it offers **"I am at the lab — record anyway"**,
  confirmed in a dialog that shows the measured distance. It sets
  `geofenceOverridden`, and is cleared when the fix or the lab changes.
- API: the refusal is now `{ message, code: 'LOCATION_UNVERIFIED', check }`, with no
  instruction to tap a button, so old APKs no longer point at nothing.
- Sign-off screen: the server can still refuse a fix that passed the app's distance
  check: accuracy worse than 150 m, older than 120 s, or an implausible jump. That
  refusal had no way past it. On `LOCATION_UNVERIFIED` the app now asks
  "Location not confirmed … record anyway?" and retries the hand-over flagged as
  overridden.

| | |
|---|---|
| **Severity** | P1, urgent — riders may be unable to submit right now |
| **Symptom** | A rider standing inside the lab with a poor GPS fix is refused, and told to tap a control the app does not have. |

**Root cause, two halves:**

1. `submit_checkin_screen.dart:157` —
   `_geofenceOverridden = _nearestLab?.distanceM == null`.
   The override applies only when distance is **unknown**. A rider with a real but
   inaccurate fix (say 500 m error indoors) gets a number, fails the 400 m check, and
   cannot override.
2. `samples.service.ts:1053` replies:
   `` `${verdict.message} Tap "Record anyway" if you are certain you are here.` ``
   **No such control exists.** Grepped the entire Flutter tree — the phrase appears
   only in the API.

The behaviour is perverse in effect: *no* GPS passes, *poor* GPS fails. Indoors at a
lab is exactly where GPS degrades.

**Fix.** Add a real confirmation on the check-in screen: when the distance check
fails, show the measured distance and offer *"I am at the lab — record anyway"*,
which sets `geofenceOverridden: true`. The server already honours that flag
(`samples.service.ts:1050`), and the leg records the override so the audit trail
stays honest.

**Acceptance.**
- Simulated fix 1 km from the lab → refusal explains the distance and offers the
  override; taking it records the leg flagged as overridden.
- Fix within 400 m → no override offered, leg records as verified.
- Check the admin panel distinguishes overridden legs.

---

## Part 3 — Known gap, deliberately deferred

### Collect-leg geofencing has never worked

Fixed in `572e79a` by removing the broken field, with the reasoning in the code
comment. Summary: `pickupLocationId` is a `PickupLocation` **uuid** (a free-form place
a rider named, `schema.prisma:461`) while the leg's `facilityId` is a `Facility`
**int** `hfid` (`schema.prisma:135`). The former was being sent as the latter and could
only ever fail validation. The facility suggestions returned by `/pickup-nearby` do
carry an `hfid`, but tapping a suggestion fills in the name and discards it
(`collect_screen.dart:368` — was :322 before BUG-1), so no correct value could
reach the leg.

`geofenceOverridden` is now unconditionally `true` for collections.

**If the NGO believes collection locations are verified, they are not, and that
conversation should happen.** Making it real means carrying the `hfid` through the
suggestion chips — and note that would start **blocking riders in the field** for the
first time, so it needs a rollout plan, not just a patch.

---

## Part 4 — Security (owner has deprioritised; do not lose)

### SEC-1 — `photo-url` signs any S3 key — P0 security — **code half BUILT on branch `fix-sec-1-4-5`; the AWS half is the owner's**

**As built (part 1 of the three below).** `photoUrl(key, actor)` accepts only
`samples/<id>/<file>.<ext>`, exactly as `attachPhoto` writes keys, with no `..` and no
extra segments, and only for a caller who passes `assertAccess` on that sample. A dump
key such as `backups/predeploy/…` is refused before anything is signed. The older
`visits/` and `patients/` key shapes belonged to removed modules, and no current screen
asks for them. **Parts 2 and 3 are still open, and are AWS changes for the owner:**
check the `mjk-ec2-s3` policy scope, and move the backups to their own bucket.

`transport.controller.ts:178` — `photoUrl(@Query('key') key: string)`. No `@Roles`
override, so the class-level `@Roles('ADMIN','STAFF','COURIER')` (line 43) applies:
**any courier account**. The actor is not even passed to the service.
`samples.service.ts:1200` hands the key straight to `storage.getSignedUrl`.

The same bucket holds database dumps — `deploy/deploy.sh:49`
(`backups/predeploy/mjk-$TS.dump`) and `deploy/mjk-backup.sh:20` (`backups/nightly`)
— with deterministic names, `TS="$(date +%Y%m%d-%H%M%S)"`. Once the nightly cron runs
at 02:15 that is ~60 candidate filenames a night, and there is no rate limiting to
stop enumeration.

Payload if exploitable: every patient record — children's names, Nikshay IDs, parent
mobile numbers, addresses, GPS traces.

**Check this first:** is the instance role `mjk-ec2-s3` scoped to a prefix? A
presigned URL inherits the signer's rights. Scoped to `samples/*` → the dump URL 403s
and this drops to serious-but-not-exploitable. Whole-bucket → it is live.

**Fix (do all three):** scope the endpoint to keys belonging to a sample the actor
owns; move backups to a separate bucket; tighten the IAM policy to `samples/*`.

### SEC-2 — No rate limiting anywhere — P1

No `ThrottlerModule`, no `@Throttle`, nothing in `api/src`.
- **CPU exhaustion:** `login` runs bcrypt cost 12 (~250 ms) unthrottled on 2 vCPUs.
- **Recovery lockout:** `resend-otp` / `forgot-password-otp` send mail through a
  personal Gmail account. Exhaust the daily quota and nobody can verify an email or
  reset a password — including the owner.

**Not** an OTP brute-force risk: `otp.service.ts` is well built — hashed codes,
10-minute TTL, 5-attempt cap, one live code per purpose, uniform error text.

### SEC-3 — Password reset does not end existing sessions — P1

`auth.service.ts:114-127` updates `passwordHash` only. No `tokenVersion`, no
`passwordChangedAt`, JWTs stateless, 30-day expiry. Changing the password **does not
lock out an attacker**; the only revocation is rotating `JWT_SECRET`, which signs
everyone out. Fix needs a migration adding `tokenVersion` to `User` and a check in
the JWT strategy.

### SEC-4 — `recordPing` accepts any sample id — P2 — **BUILT on branch `fix-sec-1-4-5`**

**As built.** When a ping names a sample, the caller must pass `assertAccess` on it,
or it gets 403. The app already drops ping errors silently (`location.dart`).

`samples.service.ts:1204` takes `sampleId` from the body, records a ping against it
and updates `gpsDistanceM`, with **no `assertOwnership`** — unlike every neighbouring
method. That field has fed invoicing. One-line fix.

### SEC-5 — `labels/pool` has no `@Roles` — P2 — **overstated; made explicit on branch `fix-sec-1-4-5`**

**Correction (2026-11-08).** `RolesGuard` uses `getAllAndOverride` over the handler
*and the class*, so the class-level `@Roles('ADMIN','STAFF','COURIER')` already
applied. The only role kept out is `DEVELOPER`. Couriers need every city, because
`LabelPoolStore.syncIssued` caches all of them for offline checks, so nothing narrower
is possible without breaking the app. The roles are now stated on the handler, with
no behaviour change.

`transport.controller.ts:94`. Any authenticated user can enumerate a city's entire
issued series with used/unused flags. No PII, but it is the inventory that defines
which labels are valid.

### SEC-6 — Hardening backlog — P2/P3

- Admin token in `localStorage` with 30-day life (`admin-web/src/lib/api.ts:8`). No
  XSS sink found today — the single `dangerouslySetInnerHTML` is a static theme
  script — so latent, but it pairs badly with SEC-3.
- `main.ts:11` — `origin: process.env.CORS_ORIGIN?.split(',') ?? true`. Reflects any
  origin if unset. Verify the prod `.env`. Low exploitability with Bearer tokens.
- No HSTS header in `deploy/nginx.conf`.
- `/dev` exposes `DELETE` for samples, legs and users in production, gated only by
  the `DEVELOPER` role. Confirm no prod account holds it unnecessarily.
- API binds `0.0.0.0:3000` (`main.ts:12`). Mitigated by the security group (only
  80/443 open) and nginx proxying to `127.0.0.1`, but bind explicitly.

**Verified sound, do not re-audit:** upload authorization (`assertOwnership`,
extension allow-list, 20 MB cap, random UUID in key); list scoping
(`samples.service.ts:139`, non-admins see only their own); `assertOwnership` on
sample read/mutate paths; OTP design; role cannot be self-assigned at registration;
nginx (`autoindex off`, nosniff, frame-deny, no-referrer); `ValidationPipe`
whitelisting; photos downscaled to 1600 px q82; duplicate tube scans dedupe; the
label claim is transaction-guarded against two riders; the submit batch resumes
correctly across app restarts.

---

## Part 5 — Operational follow-ups

- **OPS-1 — Clean up test data.** — **DONE 2026-11-19 19:03 UTC.** By then the only
  test samples left were `9009-ETBIC-TST/2026` and `9012-ETBIC-TST/2026` (both recorded
  under city MUMBAI, 1 trip each, not invoiced); earlier TST serials were already gone.
  One transaction, guarded by count checks (exactly 2 samples, 8 tubes, 0 invoice
  items), cleared the 8 tubes' claim fields back to unused stock, deleted the 2 samples
  (their 4 legs cascade), and wrote audit entry `ops.samples.delete-test`. **The TST
  label stock is kept** (owner's call) for future handset tests. Backup first:
  `/srv/mjk/backups/pre-tstclean-20261119-190239.dump`, also in S3 under
  `backups/predeploy/`. Afterwards: 0 TST samples, 0 TST tubes claimed, 0 orphaned old
  `ST` labels (OPS-5 check), 39 samples. A sweep for other test-looking rows (patient
  name or project ID containing "test", any `MJK-` code) returned 0. Not cleaned: the
  two samples' photos in S3 and any courier pings that name them — harmless.
  **From now on, handset tests go on TST serials only**, so the next clean-up is the
  same scoped delete.
- **OPS-2 — Nightly DB backup.** — **DONE 2026-11-19.** `deploy/mjk-backup.sh` is
  installed as `/usr/local/bin/mjk-backup.sh` (root, 755) and runs from root's crontab
  at `45 20 * * *`. **The box clock is UTC**, so that is 02:15 IST (the script's header
  originally said `15 2`, which would have been 07:45 IST; corrected). Log: `/var/log/mjk-backup.log`. It keeps the newest 7
  `nightly-*.dump` on the box and uploads each to `s3://mjk-transport-doc/backups/nightly/`.
  First manual run: 324K, uploaded. **Restore tested** the same night: the dump
  restored into a throwaway `mjk_restoretest` gave 39 samples, matching live; the
  throwaway was then dropped. **S3 lifecycle** rule `nightly-backups-90d` (console,
  2026-11-20; the bucket is versioned and had no rules before): prefix
  `backups/nightly/` only, current versions expire at 90 days, noncurrent versions are
  deleted 30 days later, incomplete multipart uploads at 7 days. `backups/predeploy/`
  and courier photos are outside the prefix and kept indefinitely.
- **OPS-3 — Back up `~/.android/debug.keystore`.** — **DONE 2026-11-08**: the owner
  copied it off the laptop and checked the copy's sha256 (`b380a989…7049`). It is the
  only key that can update existing installs.
- **OPS-4** — Backfill ~6 prod users' city/district; disk >80% CloudWatch alarm.

---

## Part 6 — Feature: a second collection on the same serial

### FEAT-1 — One patient, several collection trips

Ruled with the owner on 2026-10-06. **Built and verified the same day, API and app.
Nothing is deployed and no APK is built.** Several things changed in the building and
are marked **[as built]** below. Line numbers were taken that day.

| | |
|---|---|
| **Need** | A patient gives stool on day 1. Days later the programme needs another specimen from the same six-tube sheet — a swab, never a repeat of a tube already collected. That second tube is a separate trip, and it must land on the **same patient record**, extending the list. |
| **Today** | Impossible, at three layers. The rider cannot do it and the schema cannot hold it. |

**Why it fails now.**

- `create()` rejects the second submission outright: the serial already has a
  `Sample`, so `samples.service.ts:889` throws *"That QR code is already in use"*
  (and the `@unique` on `Sample.qrCode` would refuse the insert regardless).
- The app never reaches that error. `_openOrCollect` finds the existing sample by
  serial and pushes `SampleDetailScreen` (`scan_screen.dart:215-224`), whose
  progress rows are display-only — the same dead end BUG-3 describes.
- `pool()` flags a serial `used` when **any one** of its six tubes is claimed
  (`label-series.service.ts:140`, consumed by `label_pool.dart:41`). Offline, the
  rider is told the label belongs to another sample.
- Even past all that, there is nowhere to put the trip: `SampleLeg` has
  `@@unique([sampleId, stage])` (`schema.prisma:358`), re-checked in code at
  `samples.service.ts:1017`. A second `COLLECT_FROM_POINT` is refused by the
  database, not merely by a guard.

The inventory itself is already correct and needs no change in principle: on day 5
`TS1` has `sampleId IS NULL`, so claiming it is legitimate and cannot collide with
day 1's `ST`. The `sampleId IS NULL` guard at `samples.service.ts:968` stays exactly
as it is — re-scanning a tube that was already collected must keep failing loudly.

**The model: rounds.** One `Sample` per serial remains the patient's record, with the
tube list growing over time. The journey gains a round number.

- `SampleLeg.round Int @default(1)`; the unique becomes
  `@@unique([sampleId, stage, round])`. Existing legs backfill to 1 — additive, and
  no historical row shifts.
- `SampleLabel.round Int?`, set at claim time, so admin can show *which trip* brought
  each tube rather than a flat list of six kinds.

**Owner's rulings.**

1. **Any rider can collect the later tube.** Not necessarily the one who did day 1.
2. **The sample reopens.** Day 1 ended `COMPLETED`; day 5 moves it back to
   `COLLECTED` and forward again.

**What ruling 1 costs.** `Sample.courierId` is the *only* thing scoping a rider's
access — their list (`samples.service.ts:236`, `:271`, `:319`), `findOne` (`:347`)
and `findByQr` (`:371`). Rider B would not see the patient at all. Do **not** reassign
`Sample.courierId`: that hands the record to B and erases A from the day-1 trip.
Widen the scope instead, to "any round I am on":

```ts
{ OR: [{ courierId: actor.id }, { legs: { some: { courierId: actor.id } } }] }
```

`SampleLeg.courierId` already exists per leg (`schema.prisma:320`), so round 2 records
B, round 1 keeps A, and both riders see the patient. `assertOwnership` becomes the
same test. Round 2's `SUBMIT_TO_LAB` is gated to whoever opened round 2 — that tube is
in that rider's hands.

**[as built] Possession, not prior involvement, is what authorises a later trip.**
The widened `OR` above is necessary but was not sufficient, and the rehearsal caught
it: a rider who has never met this patient has no leg on the sample either, so the
widened check refused the very rider the trip was assigned to. Two additions:

- `openRound` does **not** call the access check at all. What authorises the rider is
  the sheet in their hand — the labels must be unclaimed tubes of this patient's
  serial, which the resolver and the claim guard both enforce. A rider cannot open a
  patient they are not holding a fresh tube for, so this is possession, not an open
  door. `findByQr` applies the same rule, so the rider can reach the patient to begin
  with; an already-claimed tube proves nothing and still falls through to the normal
  check.
- **`SampleLabel.claimedById`**, set at the claim. Claiming happens before the collect
  leg exists, so without it a rider whose app died in that window had opened a trip
  they could never return to — a fresh instance of the BUG-3 orphan. Access counts a
  claimed tube as being on the sample. Backfilled from `Sample.courierId`, which is
  who claimed every existing tube by definition.

**What ruling 2 costs.** Nothing new: round N+1's collect leg sets `COLLECTED` through
the existing `STATUS_AFTER` map (`samples.service.ts:35`). No second state machine.
Admin and the lab view read the latest round's status and must render it as
"round 2 — in transit", not as the whole patient regressing. Rounds 1..N stay visibly
complete in the leg history.

**Edits.**

| File | Line | Change |
|---|---|---|
| `api/prisma/schema.prisma` | 358 | `round` on `SampleLeg`; unique → `[sampleId, stage, round]` |
| `api/prisma/schema.prisma` | 544 | `round Int?` **and `claimedById`** on `SampleLabel` |
| `api/src/transport/samples.service.ts` | `openRound` | **[as built]** a dedicated `POST samples/:id/rounds`, *not* an append inside `create()`. The patient's details were captured on the first visit and are not asked for again, so there is no `CreateSampleDto` to send; overloading creation would have meant the server choosing which of forty submitted fields to ignore. `create()` is untouched apart from stamping `round: 1` on the first claim. |
| `api/src/transport/samples.service.ts` | 942, 968 | union the new kind into `specimenKinds`; stamp `round` on the claimed label. Keep the `sampleId IS NULL` guard and the count check untouched |
| `api/src/transport/samples.service.ts` | 1017, 1021 | scope "already recorded" and "collect first" to the current round |
| `api/src/transport/samples.service.ts` | 236, 271, 319, 347, 371 | widen courier scope to the `OR` above |
| `api/src/transport/label-series.service.ts` | 124-142 | `pool()` returns per-tube availability, not a serial-level `used` |
| `transport-app/lib/core/models.dart` | — | `round` on `SampleLeg`; new `SampleTube`; `currentRound`, `tubes`, the family contacts, and the round-aware getters below |
| `transport-app/lib/core/collect_draft.dart` | — | `sampleId` — null on a first collection, set on a later trip |
| `transport-app/lib/core/sample_saver.dart` | — | `saveRound()`: open round → leg → box photo + signature, resumable like `save()` |
| `transport-app/lib/screens/collect_screen.dart` | — | takes an existing sample; hides consent and the form pages; banner naming patient and tube |
| `transport-app/lib/screens/repeat_collect_screen.dart` | **new** | step two of a repeat: signer and signature, nothing else |
| `transport-app/lib/screens/scan_screen.dart` | — | `repeatFor:` mode; offers "Collect it" when a fresh tube is scanned on a known patient |
| `transport-app/lib/screens/sample_detail_screen.dart` | — | progress scoped to the trip; "Tubes collected" with trip and rider; "Collect another tube" |
| `transport-app/lib/screens/submit_line_list_screen.dart` | — | the lab list ticks only the tubes on this trip |
| `transport-app/test/sample_rounds_test.dart` | **new** | 11 tests over the round logic |

**[as built] BUG-3 is NOT a prerequisite — the dependency runs the other way.** An
earlier draft of this item claimed FEAT-1 needed BUG-3's leg-capture extraction first.
Reading the app said otherwise, and the correction matters because it changes the
order of work:

- `CollectScreen` already captures exactly the collect-leg evidence — place, fix, box
  photo, temperature, consent, form pages — and holds nothing about the patient; its
  own header says so (`collect_screen.dart:21`). It needs an optional existing-sample
  id, not a rewrite.
- `SampleSaver` is already a resumable create → leg → photos orchestrator
  (`sample_saver.dart:83`). Only its first step is patient-specific, so FEAT-1 swaps
  `_createSample` for `POST /rounds` and leaves the rest alone.
- What stands in for the 853-line `SampleFormScreen` is a short ack-and-signature
  step: the patient's details already exist, and the signer is one of the contacts
  already on the sample.

FEAT-1's "Collect another tube" row on the detail screen **is** BUG-3's missing entry
point, so building FEAT-1 delivers most of BUG-3 rather than depending on it.

**Note.** BUG-2 also touches `SampleSaver` and `CollectDraft`, so expect overlap there.

**[as built] Two app-side traps the model getters exist to close.** Both would have
shown the rider something wrong rather than failing visibly, which is why they are
covered by tests:

- **`hasStage` counted every round.** Round 1 submitted to the lab a fortnight ago, so
  today's swab looked as though it had already been handed over and the rider would
  never have been asked to take it. `Sample.currentLegs` scopes the journey to the
  trip in progress, and `hasStage`/`nextStage` read through it.
- **The lab line list asked about the whole record.** `specimenKinds` is everything the
  patient has ever given, so on a second trip the rider was asked to tick off a stool
  tube that went to the lab with somebody else a fortnight earlier.
  `currentSpecimenKinds` is what is in the bag now, falling back to the full list for
  legacy MJK samples that have no tube rows.

**[as built] The scanner, not a checkbox, decides what a repeat trip records.** Two
ways in, both ending in a scan: the detail screen's "Collect another tube" row, and
scanning a fresh tube from a sheet already on file — which asks "are you collecting
Swab 1 now?" rather than assuming, since a rider may equally be looking the record up.
The tube in the rider's hand is the only thing that can say which specimen this trip
is, so a checkbox list here would let the record disagree with the label.

**[ruled 2026-10-06] The first visit's paperwork covers the whole episode.**
`formPhotoKeys` and `annexurePhotoKey` stay **sample-level, not per-round**: a repeat
collection files no new referral form or annexure. This is why FEAT-1 needs no second
migration, and why the round-2 screen asks for no documents. If the NGO ever changes
this, it becomes a per-round photo table — not a widening of these columns, which
would lose which visit each page belonged to.

**Not billing.** The invoice endpoints are still mounted
(`transport.controller.ts:199-220`, admin-only) and `Sample.invoicedAt` still marks a
record billed once, but riders went fixed-salary in Aug 2026 and nothing in the rider
flow feeds invoicing. Owner confirmed 2026-10-06: **no billing work in this feature.**
`gpsDistanceM` keeps summing every ping on the sample (`samples.service.ts:1109`), so
it becomes a per-patient total across trips rather than one trip's distance. Harmless
while nothing bills on it; if a per-round figure is ever wanted, it is a `round` filter
on the ping query, not a remodelling.

**Acceptance — API side verified 2026-10-06.** Exercised against a real Postgres on
two throwaway databases (both dropped afterwards; the local `mjk` was never touched),
driving the actual service methods rather than mocks. 21 checks on a clean schema and
9 on a database seeded to today's production shape and then migrated — the second set
is the one that matters, because it proves a sample that already finished its journey
can take a second trip. Both green. The migration backfill was inspected by hand:
existing legs → round 1, claimed tubes → round 1 with the creating rider as claimer,
unused stock left null, every sample `currentRound` 1.
- Day 1 stool, day 5 swab 1 → **one** sample, `specimenKinds` `[STOOL, SWAB_1]`, two
  rounds each with their own collect and submit legs, temperature, GPS and ack.
- Re-scanning `ST` on day 5 still fails with "already used for another sample".
- Mixing serials still rejected; city mismatch still rejected.
- A rider who collected only round 2 can open the patient and complete round 2, and
  cannot touch round 1.
- Admin shows which round brought which tube.
- A sheet whose six tubes are all claimed offers no further collection.

**App side verified 2026-10-06, shipped in 1.0.9 on 2026-10-07.** `flutter analyze`
clean and the round logic is covered by tests. **The repeat-collection flow has never
been exercised on a phone** — no scan, no camera, no signature upload against the live
server. The first real run of it will be a rider's.

**Rollout — API before APK**, as the ETBIC series did it. An APK that posts a second
round to an un-migrated server would be refused at the unique index, in the field.
1. Migration deploys (inert — nothing writes `round` yet).
2. API accepts append + rounds; `pool()` goes per-tube. Old APKs unaffected: a
   first-collection submit is unchanged.
3. **Then** the APK, with `version.json` last.

**Open.** Six tubes is the hard ceiling per patient. Repeat collections consume the
sheet faster than one-visit-per-patient did, which pulls forward exhaustion question 3
in `docs/qr-label-series.md` — Mumbai's 850 serials and who issues the next block.

---

## Part 7 — Owner's change batch (planned 2026-11-07)

Six changes the owner asked for, planned in one session and to be built **one per
session**. Nothing below is built. The rulings are the owner's answers to the
questions asked at planning time. Anything still open is marked **Open**.

### CHG-1 — Four stool tubes per patient — BUILT on branch, not deployed

Each serial gets four stool labels instead of one, so a patient has **nine** tubes
(4 stool, 4 tongue swab, 1 sputum) rather than six. This lifts FEAT-1's "six tubes is
the hard ceiling".

- **Ruled 2026-11-07:** four **distinct** stool codes, each a separate tube the app
  tracks. The suffixes are **`ST-1`, `ST-2`, `ST-3`, `ST-4`**, written with a hyphen,
  unlike `TS1`. Full code: `0001-ETBIC-MUM/ST-1/2026`.
- The shape regex in `docs/qr-label-series.md` must accept `ST-[1-4]`. The
  `specimenKinds` vocabulary needs four stool values to match `SWAB_1..4`.
- ~~**To confirm when building:** what happens to the single `ST` label each of the
  1,850 serials already carries, especially those already claimed by a sample.~~
  **Ruled 2026-11-08:** unused `ST` labels are **retired**; an `ST` sticker already
  printed but not yet on a tube stops scanning, so riders bin it and use a reprinted
  sheet. A **claimed** `ST` stays, and counts as that patient's **Stool 1**: no `ST-1`
  is created for that serial, so they still have `ST-2`..`ST-4`. The four stool
  stickers share **one** STOOL band (circle), with "Stool 1".."Stool 4" in words.

**As built** (branch `chg-1-four-stool-tubes`):

- Migration `20261108120000_four_stool_labels` — data only. Inserts `ST-1`..`ST-4`
  (`STOOL_1`..`STOOL_4`) for every serial with an `ST` row, skipping `ST-1` where that
  `ST` is claimed, then deletes the unclaimed `ST` rows. `ON CONFLICT DO NOTHING`, so
  a re-run is harmless. Expected on production: about 1,850 × 4 inserts and about
  1,850 deletes, less the claimed ones. **It deletes rows**, and deploy.sh's pg_dump is
  the backup.
- API: the shape regex accepts `ST-[1-4]` (legacy `ST` still parses, for history);
  `labelCodes` max 6 → 9, a repeat trip's max 5 → 8; `specimenKinds` accepts
  `STOOL_1..4`. The dashboard has Stool 1..4 columns, and a legacy `STOOL` is counted
  and shown as Stool 1 (`normaliseSpecimenKind`). The **import expands** an NGO
  `…/ST/…` code into the four stool codes, so re-importing the NGO's sheet can never
  bring a retired `ST` back (and skips `ST-1` where the old `ST` was claimed).
- Admin: the sticker sheet prints nine per patient — one row each at nine across
  — and leaves `ST-1` off a serial whose old `ST` was collected (the pool's
  `takenCodes`). The import's paste regex accepts `ST-1`..`ST-4`.
- App: the regex, the suffix map, `TubeGroup` (all stool kinds → stool), the remaining-
  tubes list (legacy `STOOL` = Stool 1), and one shared `specimenName()` in place of
  three copied label maps.
- **Release order:** 1.0.10 rejects an `ST-1` scan as not ours, and after the
  migration the old `ST` stickers are not in the inventory, so **stool collection is
  broken for riders between the API deploy and the new APK.** Deploy the API, then
  publish the APK straight after, **forced** (`min` = the new version), and hand out
  reprinted sticker sheets.
- **Touches:** `SampleLabel` rows (a production DB change, so back up first), the
  shape regex, the `specimenKinds` vocabulary, `TUBES` / `GROUPS` in
  `admin-web/src/app/transport/labels/series-print.tsx`, and `TubeGroup` in
  `transport-app/lib/core/qr_label.dart`. The last two must stay in step. Needs an
  app release.

### CHG-2 — Participant ID in bold under each QR sticker — DONE `c9e7d88`, live

**Built 2026-11-07.** `participantId()` in `series-print.tsx` cuts the serial at its
last `/`. Each sticker reads: group band, QR, participant ID (bold, mono), tube name,
full code.

Original plan:

Each printed sticker shows the participant ID in bold under the QR, and below it the
tube name and full code, as today.

- **Format (from the owner's sheet "Test ID Sheet of End TB in Indian Children
  Project", checked 2026-11-07):** the participant ID is the serial with the year
  removed. Serial `0001-ETBIC-MUM/2026` gives participant ID `0001-ETBIC-MUM`. The
  sheet's 1,850 IDs × 6 tube codes are exactly the series already imported, so
  **there is nothing to import**. `series-print.tsx` derives the ID from the serial it
  already has (everything before the last `/`).
- This is not the child's `projectId` from the form, which is a separate field filled
  in at collection.

### CHG-3 — Sticker sheet: landscape, nine across; no sidebar on printouts — DONE `c9e7d88`, live

**Built 2026-11-07, deployed and checked live** in Chrome by the owner (sticker sheet).

- `series-print.tsx`: one continuous grid, 9 across in print and on wide screens
  (3 or 6 on narrow ones). Landscape comes from a `<style>@page { size: landscape }</style>`
  that exists only while the sticker page is mounted, so other printouts stay portrait.
  The per-patient row and its printed serial heading are gone. "Already used" is now
  a red note on each sticker, **on screen only**, so a reprinted sticker never carries
  "used" onto a tube.
- `shell.tsx`: `print:hidden` on the desktop sidebar and the top header, and
  `print:p-0` on `<main>`, for every page.
- **Owner ruled 2026-11-07: remove the browser's header and footer.** `globals.css`
  sets `@page { margin: 0 }` for all printouts. A `.print-pad` class (12 mm,
  `box-decoration-break: clone`) puts the margin back on the printed content: the
  sample-record PDF wrapper and the sticker grid.
- **Per browser**, from what is known about each, none of it tested:
  - *Chrome / Edge* (both Chromium): no margin leaves nowhere to draw the header and
    footer, so they disappear. `clone` should repeat the 12 mm on page 2 onwards of a
    long PDF. **Check this on a multi-page sample PDF.** If it fails, those pages print
    to the paper's edge, and the fix is a small non-zero `@page` margin.
  - *Firefox*: honours `@page` margins and `clone`. Whether it still draws its own
    header and footer at zero margin is not confirmed. If it does, untick them in
    its print dialog.
  - *Safari*: header and footer are off by default. `clone` may not apply to pages,
    so page 2 onwards of a long PDF may lose the top margin.
  - Whatever the browser, the print dialog's *Margins* must stay on *Default*. A
    custom margin there overrides the page's.

Original plan:

- `series-print.tsx`: print in **landscape**, as a **continuous nine-across grid**. A
  patient's tubes may wrap onto the next row. Today each patient gets their own row of
  six.
- Hide the site sidebar and header on **every** printed page, not just the sticker
  sheet. Today they have no print rule and end up in the PDF. One change in
  `admin-web/src/components/shell.tsx`.
- With CHG-1, a patient becomes nine stickers, which a nine-across grid happens to fit
  exactly.
- **Also raise when planning (found 2026-11-07 on the live PDF):** Chrome prints its own
  header and footer on every page: the date, the document title, the URL
  `52-66-64-79.nip.io/transport/`, and "1/8". Today the admin has to untick *More
  settings → Headers and footers* each time. A global print rule such as
  `@page { margin: … }`, in the same place as the sidebar rule, removes them for every
  printout. Chrome drops them when the page margin leaves no room. Any margin the
  content needs then goes on the printed content itself. Check that the sticker sheet's
  own layout is not disturbed. Owner has not ruled on this yet.

### CHG-4 — Several annexure photos, on every trip — BUILT on branch, not deployed

**Built 2026-11-07** on `chg-4-annexure-per-trip`.

- **Schema.** `SampleLeg.annexurePhotoKeys String[]`, filled only on a
  `COLLECT_FROM_POINT` leg. Migration `20261107120000_add_leg_annexure_pages` only
  adds the column with an empty default. `Sample.annexurePhotoKey` is now LEGACY:
  nothing writes it, nothing was copied out of it, and samples that have one still
  show it under Documents.
- **API.** `POST photos/annexure` adds the page to the **newest round's collect leg**
  (the same lookup as box photos), with a cap of 5 (`ANNEXURE_PAGES_MAX`), and
  answers 400 "Record the collection first" if there is no collect leg. The
  minimum of one is enforced by the app only, as with form pages. 1.0.9 builds keep
  working: they send no stage and now add a page instead of replacing it. Their
  detail screen still reads the legacy field, so after an upload it shows
  "Not attached". The dev console's annexure upload adds to the current round's
  collect leg too; its endpoint returns `annexurePhotos` per leg.
- **Admin.** The stage card on the Transport page shows a collect stage's annexure
  pages next to its box, sample and signature photos. The PDF gives each annexure
  page **its own full page, dated with its visit**, ahead of the referral form:
  they are documents and must stay legible. Typechecked and built, **not opened in
  a browser.**
- **App.** First visit (`sample_form_screen.dart`) and repeat or rescue
  (`repeat_collect_screen.dart`): a page strip, 1 to 5 pages, required. Rescue goes
  through the repeat screen, so it asks too. Uploads are tagged `annexure-0`…, and a
  1.0.9 draft's `annexure` tag and single photo are read as page 0. Once any page has
  reached the server, the strip offers no remove button, because tags are positional.
  Draft files are named by capture time. The detail screen's "Tap to replace" became
  a card showing the latest collection's pages with "Add a page", up to 5. The strip
  widgets moved from `collect_screen.dart` to `widgets/page_strip.dart`.
- **No way to delete a page**, in the app or in the dev console (which cannot delete
  form pages either). A wrong page stays.
- **Release order:** deploy (migration + API + admin), then the APK together with
  CHG-5's app part, then `version.json` last. Recommended: `min` = the new version,
  because a 1.0.9 phone never asks for an annexure on a repeat visit. Owner to decide.
- **Found, not fixed (predates CHG-4):** consent-form draft pages are saved as
  `form-<count>.jpg` (`collect_screen.dart`, `_captureFormPage`). If a rider removes a
  page and then takes another, the new file overwrites a page still in the list, and
  a resumed draft shows the new page twice and loses the old one.

Original plan:

- **1 to 5 photos**, at least one required, like the referral form's pages.
- **Per trip:** each collection round records its own annexure. Today it is a single
  `Sample.annexurePhotoKey` that a later trip would overwrite.
- Needs a schema change, an API change and an app release. The API must keep
  accepting the single `annexurePhotoKey` that APKs ≤ 1.0.9 send, and existing samples
  must still show the annexure they have. Deploy order as FEAT-1: an additive
  migration, then the API, then the APK, with `version.json` last.
- **Touches:** `sample_form_screen.dart` (`_annexure`), the after-the-fact attach slot
  in `sample_detail_screen.dart`, `draft_store.dart` / `sample_saver.dart` (the BUG-2
  draft must persist the list), the repeat-collect flow, and the admin panel and PDF,
  which must show every page grouped by trip.

### CHG-5 — Drop Specimen / Test / Distance / Trip; rename "Kind" — admin DONE `7bf5aca`; app part BUILT on branch

**App part built 2026-11-07** on `chg-5-app-wording`, on top of CHG-4. In
`sample_detail_screen.dart`: the "Distance travelled" row is gone; each tube shows only
who took it ("—" if no one is recorded), without "Trip N"; the repeat-visit heading reads
**"Progress"** (owner's ruling 2026-11-07), not "Progress — trip N". The "N collections"
count beside it stays. No user-visible "trip" text is left in the app. Not changed:
the lab check-in's geofence distances, the pickup suggestions' "N m" and the home
screen's KM stat. None of these is a trip label or a "distance travelled" figure.
Ships in the CHG-4 APK. Display only: `gpsDistanceM` and `round` are still parsed.

**Built 2026-11-07 (admin only).** In the PDF: the Specimen, Test and Distance rows are
gone, the tubes table has no Trip column and "Kind" reads "Specimen", and the stages
are one list in time order (the API already orders legs by `occurredAt`). On the
Transport page: the list rows lose their km figure, and the detail panel loses
Specimen, Test and Distance. The detail panel had no tubes table and no "Trip"
wording, so there was nothing else to remove there. Typechecked and built. **Not opened
in a browser.** The app part (`sample_detail_screen.dart`) is not started. It ships in
the CHG-4 APK, and the open point below still applies to it.

Original plan:

- **Remove** the Specimen, Test and Distance travelled rows, and **every** mention of
  Trip: the tubes table's Trip column **and** the "Trip N" headings that group the
  stages. Stages from repeat visits are then listed in time order.
- **Rename** the tubes table's "Kind" column to "Specimen".
- **Where:** the sample-record PDF (`admin-web/src/app/transport/sample-report.tsx`),
  the admin Transport page (`page.tsx`, list and detail panel), and the courier app's
  sample detail screen (`sample_detail_screen.dart`: distance, and "Trip N" per tube).
- Display only. The data (`round`, `gpsDistanceM`, `specimenId`, `testTypeId`) stays,
  since FEAT-1's logic depends on `round`.
- ~~**Open:** whether the app's repeat-collection wording ("Progress — trip N" and so on)
  also loses "trip", or only the per-tube display.~~ Ruled 2026-11-07: it loses it too;
  the heading is "Progress".

### CHG-6 — "From site" shows the pickup place — BUILT `7bf5aca`, not deployed

**Built 2026-11-07.** One helper, `siteName()` in `sample-report.tsx`, is used by both
the PDF and the stage card on the Transport page. The stage card shows "From site" as
its own row; before, the distance was tucked into the time line.

- **Ruled 2026-11-07:** the `SUBMIT_TO_LAB` stage shows the **lab**: `irlLab.name`,
  falling back to the facility `lab.name`. A collect stage shows `pickupName` if the
  rider typed one, otherwise `collectionPoint.name`.
- **Ruled 2026-11-07:** the GPS **accuracy** figure stays. On the stage card it is
  still "· ±N m accuracy". In the PDF it moved from "From site" to the end of
  "Recorded at". Only the metres-from-site figure went.
- The "Recorded anyway" / "No site geofence" badges still use `distanceM` internally
  to choose between them. Only the displayed number is gone.
- `pickupName` and `irlLab` were already in the API's response. The admin
  `TransportSample` type now declares them.
- **Correction, found on the first live PDF:** a house pickup has **no name at all**.
  The app sends `pickupName` only for `HOSPITAL` (`collect_screen.dart:360`), and the
  API never remembers houses, by design. The plan below assumed a typed house name,
  which was wrong. A house now reads **"Patient's house"** (owner's ruling
  2026-11-07), from `pickupKind`.
- **Route** was also blank. It read `collectionPoint → lab`, the facility fields from
  before Aug 2026, which the current app does not fill for a house. Route now reads
  pickup place → IRL lab (falling back to `lab`) in the PDF, the list rows and the
  detail panel, through the same helpers as "From site" (`pickupPlace`, `labName`,
  `route` in `sample-report.tsx`).
- Not changed: the Transport page heading "Stages & verification (N/2)" reads 4/2 on
  a sample with a repeat visit. That predates this batch.

Original plan:

- On each stage, "From site" shows the **pickup place name** (the facility name, or
  the `pickupName` the rider typed for a house) instead of metres from the geofence.
- **Where:** the PDF (`sample-report.tsx`) and the stage cards on the admin Transport
  page ("N m from site").
- ~~**Open:** for the `SUBMIT_TO_LAB` stage the place is the lab, not the pickup
  point. Confirm before building.~~ Ruled: the lab, see above.

**Order for this batch:** ~~CHG-5 + CHG-6 (admin only; CHG-5's app part waits)~~
built `7bf5aca`, deployed → ~~CHG-3
+ CHG-2 (both on the sticker page)~~ done `c9e7d88` → CHG-4 (built on branch), released in one APK together with CHG-5's
app part → CHG-1 (built on branch). CHG-1 also changes CHG-3's sticker
groups.

---

## Part 8 — Release 1.0.12 (planned 2026-11-12, after launch day)

One API deploy and one forced APK. Branch `fix-add-tubes-to-open-trip`. Everything in
this part was found by reading the code, not by reproducing it. Owner's facts: the
same rider always collects and submits a patient's tubes; the update is forced.

### BUG-8 — Tubes scanned after the patient is saved cannot be recorded — **BUILT, not device-tested**

**What riders hit.** Scan one tube, tap "Continue with 1 tube", fill in the patient,
save. Scanning the patient's next tube then only opens the record: the app offered
another tube only when the trip was finished (`models.dart` `canCollectAnotherTube`),
and `openRound` refuses while a trip is open. The other tubes rode to the lab
unrecorded.

**As built.**
- API: `POST /transport/samples/:id/tubes` (`addTubes` in `samples.service.ts`, body is
  `OpenRoundDto`). Claims the tubes into the **current** round; no leg, photo or
  signature. Only between the collect leg and the lab leg, only by the rider who
  recorded the collect leg (or an admin). Same serial/issued/claim guards as
  `openRound`. A retry skips tubes already on the patient. Audit `sample.tubes.add`.
  No migration.
- App: `Sample.canAddTubeToCurrentTrip`; `ScanScreen(addTo:)` and the same mode entered
  mid-scan after an "Add Stool 2 to it?" question; an "Add a tube to this collection"
  card on the record. Online only: with no signal nothing is added and the rider is
  told so.
- App: tapping Continue with exactly one tube asks "Only 1 tube scanned" first.
- Two existing flow tests now scroll their "Add now" button into view; the new card
  pushed it off the 600 px test screen.

**Known limits.** An added tube records no place or time of its own beyond
`claimedAt`/`claimedById`. Once the trip is handed over at the lab the endpoint
refuses, and a later tube is a new visit. A wrongly added tube cannot be removed by
the rider (see the backlog below).

### CHG-7 — Annexure limit 5 → 9 pages per visit — **BUILT**

`ANNEXURE_PAGES_MAX` (`samples.service.ts`) and `annexurePagesMax`
(`sample_saver.dart`). The schema comment is updated; no migration. The API must deploy
before the APK, or a sixth page is refused.

### BUG-9 — A timed-out save leaves the rider stuck on a 409 — **BUILT `f48788c`, not device-tested**

If the server records a leg but the reply times out, the retry gets "That stage is
already recorded" and nothing treats that as success. `sample_saver.dart` (`save` and
`saveRound`, the collect-leg post) and `submit_ack_screen.dart` (the lab post, where
one such sample blocks the rest of the batch).

**Fix.** Collect: on 409, re-fetch the sample; if the current trip's collect leg
exists **and its `occurredAt` is at or after the draft's `startedAt`**, mark the leg
done and continue to the photos; otherwise rethrow. The time check matters:
`_createSample` adopts an existing patient on a 409, and without it annexure pages
could land on an old visit's leg. Lab: a 409 on `SUBMIT_TO_LAB` marks that sample done
and the batch continues. Tests in `test/sample_saver_resume_test.dart`.

**As built, differently from the plan above:** the collect-leg check is by **tubes, not
time**. On a 409 the saver re-reads the sample and carries on only if the current
round's tubes include every code this draft scanned; no tubes (legacy MJK, rescue) means
nothing to compare, and those only reach this trip. A time comparison would have let a
wrong phone clock decide it.

### BUG-10 — Bad tubes are caught at save, not at scan — **BUILT `758699e`, not device-tested**

- The retired single `ST` sticker still parses and its serial is in the pool, so the
  scanner accepts it and the server refuses it after the form is filled in. Sheets
  are not reprinted yet. **Fix:** refuse specimen kind `STOOL` in `scan_screen.dart`
  `_handle` with a message pointing at ST-1..ST-4.
- Offline, `LabelPool` reads only the per-serial `used` flag and ignores the
  `takenCodes` the server already sends, so a second visit or an add-tube scan is told
  "already used for another sample". **Fix:** parse `takenCodes`, add `isTaken(code)`,
  and split the message in `_continueOffline` into "already collected" and "patient
  already on file, needs signal". Offline second visits stay impossible (they need the
  patient record); only the message changes.

**As built.** An `ST` tube is refused wherever it would be collected (second tube, add
or repeat mode, new patient, offline); a first scan of one already on a patient still
opens the record. The manual-entry example now shows `ST-1`. A pool cached before this
build has no `takenCodes` and gives the "needs signal" message for both cases until it
next syncs.

### BUG-11 — The lab hand-over list stops at 25 samples — **BUILT `2945979`**

`submit_line_list_screen.dart` sends no `limit`; the server default is 25, maximum
200. **Fix:** send `limit: 200`. **As built**, plus a note at the top of the list if
the queue is bigger still.

### BUG-12 — Most lab hand-overs will be flagged "overridden" — **BUILT `91673ed` + `140e848`, not device-tested**

`RULES.freshnessSeconds` is 120 (`location.service.ts`), but the hand-over reuses the
fix taken at check-in, before ticking and signing. **Fix:** take a fresh `currentFix()`
at the top of `_submit` in `submit_ack_screen.dart`, falling back to the check-in fix.
A wrong phone clock has the same effect and is not addressed.

**As built.** Before each sample in the batch the sign-off reuses its current fix while
it is under 90 s old, and takes a new one (15 s cap) once it is older. The check-in fix
is the starting point. The follow-up `140e848` is what made it per sample and
reuse-while-young: always replacing the fix could flag a quick hand-over indoors (a
reading wider than 150 m is refused where the check-in one would have passed), and one
fix for the whole batch went stale partway through a slow one. When GPS gives up it is
not asked again until the next tap. Note: a lab leg sends no `facilityId`, so the
server's verdict covers freshness, accuracy, mock and implausible jumps only; distance
to the lab is checked on the check-in screen alone.

### BUG-13 — A leg and its status are written in two steps — **BUILT `373eb89`, not run against a database**

`recordLeg` creates the leg, then updates `Sample.status`. A restart between them
leaves a sample that reappears in the lab list and then refuses to submit. **Fix:**
one `$transaction`, and map `P2002` on `@@unique([sampleId, stage, round])` to the
same 409.

### BUG-14 — A saved second visit left an "Unfinished collection" card — **DONE `4804485` + `bc6b7fc`, device-tested**

Found on the handset. A second visit checkpoints a draft as the rider goes, but
`repeat_collect_screen.dart` never cleared it on save (since 1.0.9), so every second
visit left a resume card. Resume reopened it as a **new patient**; 1.0.11's Resume also
re-saved the draft without the patient's id. On 1.0.12, saving that form would have
adopted the existing record and, past BUG-9's 409 handling, filed its photos on the
finished visit.

**As built.** The second-visit screen clears its own draft once saved; Resume reopens a
second-visit draft as one; the home screen clears a draft whose tubes the server shows
on a recorded collection (by id, or by serial for an id-less one), except a first
collection whose own save progress names the sample. The saver refuses a "first
collection" whose tubes are on a trip after 1 (`DRAFT_IS_LATER_VISIT`). Proven on the
owner's phone: the stale 9001 card cleared by itself on build 15.

### BUG-15 — Ticking one of a patient's tubes at the lab submitted all of them — **DONE `4c861e6` (option A), device-tested**

A lab hand-over is recorded per visit, and the sign-off never sent the ticks, so the
unticked tubes were recorded as handed over. **Owner's ruling: A now, B later.** A:
Continue is refused while any patient has only some tubes ticked. **B (backlog):** a
real partial hand-over, where ticked tubes are recorded and the rest stay in the lab
list. It needs a per-tube hand-over record and a second lab leg per round (today
`@@unique([sampleId, stage, round])`), so a migration, API, app and the admin PDF.

### BUG-16 — "Getting your location…" ran the full 25 s indoors — **DONE `932dbad`, device-tested**

`currentFix` waited for 40 m or 25 s, and on Android the one-off stream used the 10 s
route-tracking interval. Now a 100 m reading ends the wait after 5 s, and one-off waits
read every second. Trade-off: collection coordinates can be up to 100 m off, so a
remembered pickup place (matched within 120 m) is occasionally missed.

### OPS-5 — Orphaned old `ST` labels with no ST-1 — **REPAIRED 2026-11-12 18:45 UTC**

CHG-1's migration kept `ST` and skipped `ST-1` for the 15 serials whose `ST` was
claimed. All 15 samples were then deleted from the Dev console (2026-11-12 08:43–08:48
UTC, DEVELOPER role, pre-launch test collections), which released those `ST` labels.
That left 11 real serials (MUM 0005–0010; CHN 0010, 0017, 0018, 0023, 0024) and TST
9001–9004 with an unused retired `ST` and no `ST-1`: the sticker sheet prints ST-1 when
`ST` is unclaimed, and the server refused it ("not part of the issued series"). No live
sample was affected. **Repair** (backup `prerepair-20261112-184456.dump`, local and S3):
one transaction added `ST-1` and deleted the unused `ST` for exactly those 15, guarded by
a count check; audit entry `ops.labels.repair-st1`. Re-check:
`SELECT … FROM "SampleLabel" WHERE "code" LIKE '%/ST/%' AND "sampleId" IS NULL` returns 0
rows. **Risk remains (backlog):** deleting a sample that claimed an old `ST` recreates
the gap. Run that query after any sample delete, until "release a tube" is an admin
action that handles it.

### Release order

1. ~~OPS-2 first~~ **Done 2026-11-19**, see Part 5. The owner deferred the nightly backup to after the release;
   `deploy.sh` and OPS-5 each took their own dump. **Still open.**
2. ~~BUG-9..13 on the branch; bump to `1.0.12+13`.~~ Done 2026-11-12.
3. ~~PR, merge, `deploy.sh`.~~ Done: PR #13, smoke test passed.
4. ~~APK; handset matrix.~~ Done, and the handset found BUG-14..16 (PR #14, build 17).
5. ~~APK to `/srv/mjk/downloads/`, then `version.json`.~~ Done 2026-11-13; forced.

### Handset matrix

| # | Scenario | Expected |
|---|---|---|
| 1 | Scan 1 tube, Continue | "Only 1 tube scanned"; Scan more keeps the tube |
| 2 | Scan 3 tubes, Continue, save | No question; record shows 3 tubes |
| 3 | Save with 1 tube, scan a 2nd from home | "Add … to it?" → record shows 2 tubes |
| 4 | Same, via the record's "Add a tube to this collection" | Returns to the refreshed record |
| 5 | Add mode, another patient's tube | Refused |
| 6 | Add mode, a tube already on the patient | Refused |
| 7 | Airplane mode, "Add N tubes" | "No signal — nothing was added"; works once back |
| 8 | After the lab hand-over, scan another tube | New visit offered, not add |
| 9 | Second rider scans a tube of rider 1's open collection | Refused: in their bag |
| 10 | Old MJK sticker in add mode | Refused |
| 11 | Airplane mode straight after Save, then retry (BUG-9) | Carries on to the photos |
| 12 | Old `ST` sticker (BUG-10) | Refused at scan |
| 13 | Lab hand-over taking over 2 minutes (BUG-12) | No override question |
| 14 | A 6th to 9th annexure page (CHG-7) | Accepted; a 10th is not offered |
| 15 | Check in, then sign off within a minute, indoors (BUG-12) | No override question; GPS not re-asked |
| 16 | Batch of 10+ samples on weak signal (BUG-12) | No override question partway through |
| 17 | Sign off with GPS failing indoors (BUG-12) | One short wait, not one per sample; hand-over completes |

### Found the same day, not in 1.0.12

Backlog:
- No way to deactivate a rider: no flag on `User`, deleting one with samples fails on
  the foreign key, and a signed-in phone stays valid for 30 days (pairs with SEC-3).
- The forced update is checked only at app start (`main.dart`) and the server never
  checks the version, so a rider who keeps the app open stays on the old build.
- A draft is not tied to a rider; after a forced sign-out another rider on that phone
  would see it.
- Admin panel: no "release a tube" or "edit patient details" outside the Dev console;
  no date filter, CSV export or "collected over 24 hours ago, not at the lab" view.
- City is not pre-filled from the label, so a mismatch is only caught at save.
- Admin dates use the browser's time zone.

Location, found by a second read-through the same day (not in 1.0.12):
- "Approximate location" permission (Android 12+) is never detected: every fix is
  ~2 km wide, labs never read as in range, every hand-over is flagged, collection
  coordinates are off by kilometres. Detect it and ask for precise location.
- If the lab list fails to load at check-in, the rider is told "No labs with a set
  location... Ask an admin" instead of "no signal, retry".
- The lab chosen at check-in is not sent with the hand-over; the record keeps the lab
  picked on the collection form, so a delivery elsewhere still shows the planned lab.
- The collection position is taken once, when the collect screen opens (or restored
  from a draft), and is optional; a rider who opens it early or resumes elsewhere
  records the wrong place, or none.
- Rider-named hospitals take their coordinates from one fix of any accuracy, are
  matched to facilities by name across all cities, and near-duplicate names become
  separate places.
- A lab with wrong admin coordinates makes every rider there override indefinitely;
  labs with none are hidden from riders. An override-rate-per-lab view would show it.
- One glitched fix makes the next genuine one look like an impossible jump (flagged,
  the rider can still proceed).

Owner's ruling needed (each changes what the record means; the first is now ruled,
see BUG-15):
- Unticked tubes at the lab are not stored; ticking one tube submits the whole sample.
  Require all ticks, or store which were handed over?
- A collect leg's `occurredAt` is the save time, not when the rider was with the
  patient. Send the draft's start time instead?
- Nothing warns when a Nikshay ID is already on file under another serial. Warn, or
  block?

---

## Suggested order

1. ~~BUG-1~~ **done** (`4691d84`)
2. ~~FEAT-1, BUG-2, BUG-3~~ **shipped** in 1.0.9 (`45e23c9`) — **but never
   device-tested**
3. **The device-test matrix for what is already live.** Ahead of all new work: these
   three changed the write path six couriers use daily, and nothing has confirmed they
   behave on a handset. See the status block above for the three jobs.
4. BUG-4 (failures become visible — makes everything else debuggable). Worth pulling
   forward: with 1.0.9 live and untested, invisible upload failures are exactly what
   would make a rider's report impossible to diagnose.
5. BUG-7 (riders may be blocked at the lab today)
6. BUG-6 (session expiry window is already open)
7. SEC-1 (check IAM scope first — may already be mitigated)
8. SEC-2, SEC-3, SEC-4, SEC-5
9. OPS-1 … OPS-4 (OPS-1's stranded `9001-ETBIC-TST/2026` should now be *rescued*
   through BUG-3's new row rather than deleted — that is job 2 above)
10. CHG-1 … CHG-6, the owner's change batch. Part 7 has its own internal order. The
    owner sequences this against the items above.

4–6 are individually small and could ship as one release. **Step 3 is not optional
work.** BUG-2 in particular is live and unproven, and a half-working resume that
silently loses data is worse than no resume — riders trust a resume card once they
have seen it work once.
