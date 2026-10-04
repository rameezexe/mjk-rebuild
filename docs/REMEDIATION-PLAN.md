# Remediation plan — MJK Transport

Written 2026-09-29 after a device test of v1.0.7 surfaced a data-loss bug, followed
by a static review of the whole write path and the API's authorization.

Everything below was found by reading the code, not by exercising the running
system. Line numbers were taken at `572e79a` and still resolve except where a
line is marked otherwise. **Re-read each cited line before changing it** — some
of these files move around.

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

### BUG-2 — In-progress collection is never persisted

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

### BUG-3 — A sample with no collect leg is a permanent dead end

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

---

### BUG-4 — Upload failures and timeouts are invisible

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

### BUG-5 — Box photo and signature cannot be re-attached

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

### BUG-6 — A 401 is never handled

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

### BUG-7 — Geofence override points at a button that does not exist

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

### SEC-1 — `photo-url` signs any S3 key — P0 security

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

### SEC-4 — `recordPing` accepts any sample id — P2

`samples.service.ts:1204` takes `sampleId` from the body, records a ping against it
and updates `gpsDistanceM`, with **no `assertOwnership`** — unlike every neighbouring
method. That field has fed invoicing. One-line fix.

### SEC-5 — `labels/pool` has no `@Roles` — P2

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

- **OPS-1 — Clean up test data.** Sample `9001-ETBIC-TST/2026` is orphaned (no collect
  leg). Test serials `9001`/`9002` under the fake city `TST` were imported for device
  testing. Deleting the sample must also null `sampleId` on its `SampleLabel` rows to
  return them to stock. Prod DB mutation — blast radius, backup check and explicit go
  required.
- **OPS-2 — Nightly DB backup is still not installed.** `deploy/mjk-backup.sh` exists
  in the repo but was never put on the box. Current recovery point is "last deploy".
  Install to `/usr/local/bin`, run once by hand, add root cron
  `15 2 * * *`, set an S3 lifecycle around 90 days.
- **OPS-3 — Back up `~/.android/debug.keystore`.** 2.6 KB, one machine, no copy. It is
  the only key that can update existing installs.
- **OPS-4** — Backfill ~6 prod users' city/district; disk >80% CloudWatch alarm.

---

## Suggested order

1. ~~BUG-1~~ **done** (`4691d84`)
2. BUG-4 (failures become visible — makes everything else debuggable)
3. BUG-7 (riders may be blocked at the lab today)
4. BUG-6 (session expiry window is already open)
5. BUG-3 (rescues stranded samples, including 9001)
6. BUG-2 (largest; dedicated session with on-device testing)
7. SEC-1 (check IAM scope first — may already be mitigated)
8. SEC-2, SEC-3, SEC-4, SEC-5
9. OPS-1 … OPS-4

2–4 are individually small and could ship as one release, together with the
scanner and group-mark work already sitting unreleased on `main`. **5 and 6
should not be rushed**, and 6 in particular must not ship without the
`adb force-stop` matrix above actually executed on hardware.
