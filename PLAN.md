# MJK Rebuild — Master Plan & Context (updated 2026-08-01)

Read SCHEMA.md alongside this — it has the full Firestore→Postgres schema map.

## Project summary
Rebuilding harshsshah999's MJK NGO apps (TB/Nikshay program, mjkngo.in).
Order: **Admin web app → PPSA mobile → Transport**. Same functionality, better UI;
ask the user before adding new UX features. Deploy target: AWS, ~100 concurrent users.

## Stack (decided)
- Backend: **NestJS + Prisma 7 (pg adapter, CJS moduleFormat) + Postgres** — one API serves all apps
- Admin frontend: **Next.js/React** (shadcn/ui suggested), static export → S3+CloudFront
- PPSA mobile: **Flutter 3** rebuild (later)
- AWS: EC2 t3.small (nginx + PM2 + NestJS), RDS Postgres db.t4g.micro (private subnet),
  S3 private bucket for patient docs (presigned URLs), CloudFront. ~$30–45/mo.
- Auth: JWT (12h), bcrypt(12), admin-approval gate (isVerified), roles ADMIN/STAFF
  (multiple admins — decided). Migrated Google users: passwordHash null → account-claim flow (TODO).

## Repo layout
- `~/mjk-rebuild/api` — NestJS API (working, builds clean, local Postgres db `mjk`)
- `~/mjk-rebuild/export/` — Firestore sampling scripts (.venv, samples/ has all 13 collections)
- `~/mjk-rebuild/SCHEMA.md` — schema map + findings
- `~/mjk-rebuild/TRANSPORT-FLOW.md` — **Transport app's real working flow**, reconstructed
  from a screen recording (~/Documents/VID-20260731-WA0003.mp4) via ffmpeg frame
  extraction. Read before rebuilding Transport. Headline: **Transport captures Nikshay ID**,
  so it shares patient identity with Admin/PPSA — fold it into the same API/Patient table.
- Old repos cloned in scratchpad (session-specific; re-clone from github.com/harshsshah999 if needed)

## Done ✅
1. Firestore recon (project insta-95b85, service key at
   ~/Downloads/insta-95b85-firebase-adminsdk-4y4aw-43e4e8d87f.json): 13 collections, ~60k docs.
   Full export NOT yet run (only 50-doc samples) — needed later for migration; drop the
   per-doc subcollection scan when running it (that's what made it slow).
2. Prisma schema: 14 tables (User, Region, UserRegion, RegionEmail, Patient, DocumentType,
   Document, Facility, Visit, VisitImage, VisitPatient, Task, AuditLog). Migrated + client generated.
   Gotchas hit: Prisma 7 needs url in prisma.config.ts (not schema); client needs
   `moduleFormat = "cjs"` + PrismaPg adapter; nest build outputs dist/src/main (start:prod fixed).
3. Auth module: register/login/me, JWT strategy re-checks DB (revoked users cut off),
   RolesGuard + @Roles decorator. Seed: `ADMIN_EMAIL=.. ADMIN_PASSWORD=.. npx tsx prisma/seed.ts`
   (local admin seeded: shaikhrameez516@gmail.com / changeme-local-only).
4. Users module (admin-only): list [?pending=true], detail (+counts), verify/revoke,
   role set (no self-demote), PUT regions (validated, transactional), delete (no self-delete).
   All actions → AuditLog.
5. Regions module: CRUD (admin writes, any verified user reads) + region emails.
6. Smoke-tested end-to-end with curl: all passing (2026-08-01).

7. **Phase A — Patients module DONE (2026-08-01)**, smoke-tested:
   - GET /patients (search on nikshayId prefix / name ILIKE / phone, filters district+status+
     patientStatus, paginated), GET /patients/filter-options, GET /patients/:nikshayId
     (with documents + visits), POST/PATCH (any verified user), DELETE (admin).
   - POST /patients/import (admin, multipart .xlsx/.csv, 25MB cap) — exceljs parser,
     header normalization via COLUMN_MAP in patient-import.service.ts, upsert by
     Episode/Nikshay ID, returns created/updated/skipped/errors/unmappedColumns.
   - **ID-space finding**: NIKID doc ids and analysis Episode IDs are the SAME id space
     (LOGS.nikid resolves in both) → single Patient table keyed nikshayId is correct.
     NIKID's alphabetically-first docs (00000248, 01010000...) are junk test rows.
   - **visits.nikishayId is always empty** in prod — field declared but never populated.
   - **Date handling**: diagnosisDate is `@db.Date`; all parsing goes through
     `src/common/date.util.ts#toUtcDateOnly`. Excel/CSV parsers build Dates in server-local
     time, which shifted 2023-05-05 → 2023-05-04T18:30Z under IST. Util pins calendar day to
     UTC midnight. **Assumption: DD/MM/YYYY (day-first) for slash dates** — Indian/Nikshay
     convention; revisit if a US-format export ever appears.

8. **Phase B — Documents + Storage DONE (2026-08-01)**, smoke-tested:
   - `StorageService` abstract class with two drivers, chosen by `STORAGE_DRIVER` env:
     `LocalDiskStorage` (dev, files under STORAGE_DIR) and `S3Storage` (prod, SSE-AES256,
     creds from EC2 instance role). Both expose the same `getSignedUrl()` contract so the
     frontend is identical in dev and prod — local driver signs HMAC-SHA256(key:expires)
     with JWT_SECRET and serves via `GET /api/files/*key?expires=&signature=`.
     That route has NO JwtAuthGuard on purpose — the signature is the credential, which is
     what lets `<img>`/`<audio>` tags load without headers. 15-min expiry.
   - Path-traversal guarded in LocalDiskStorage.safePath (resolved path must stay in root).
   - POST /patients/:nikshayId/documents (multipart, 50MB, ext allowlist images/pdf/audio),
     GET /patients/:nikshayId/documents, GET /documents/:id/url, DELETE /documents/:id.
   - Keys are `patients/<nikshayId>/<uuid><ext>` — uuid names, so no user input in paths.
   - fileType detection: mimetype first, **extension fallback** (clients send
     application/octet-stream constantly — mobile especially).
   - Permissions: staff may only tag uploads with a region they're assigned to (single
     region implied); staff can delete only their own uploads, admins any.
   - DocumentTypes CRUD (`/document-types`, group 1|2 = old Types/Types2).

9. **Phase C — Facilities + Visits DONE (2026-08-01)**, smoke-tested:
   - Facilities: GET /facilities (search name/address/tbUnit + exact hfid when numeric,
     filters district/type, paginated), /facilities/filter-options, GET/:hfid (with last 20
     visits), admin POST/PATCH/DELETE, POST /facilities/import (.xlsx/.csv, upsert by HFID,
     rejects rows missing HFID or name). Contact numbers arrive as numbers in the sheets →
     coerced to String.
   - Visits: GET /visits (paginated; **staff see only their own**, admins see all and may
     filter by staffId; also facilityId + from/to date), GET/:id, POST, PATCH,
     POST /visits/:id/images (max 10, images only, 20MB each),
     GET /visits/:id/images/:imageId/url (signed), DELETE (cascades images off storage).
   - `nikshayIds` on a visit are **validated against Patient** — unknown ids are rejected
     rather than silently dropped (old prod data had this field always empty, so bad ids
     would otherwise go unnoticed).
   - Visit images keyed `visits/<visitId>/<uuid><ext>`.

10. **Phase D — Tasks + Analytics + Audit DONE (2026-08-01)**, smoke-tested:
   - Tasks (native, no Google Sheets): GET /tasks (staff see only their own; admin may
     filter by userId + isDone), admin POST/DELETE, PATCH where **assignees may only
     toggle isDone on their own task** and admins may edit anything.
   - Analytics: /analytics/summary (dashboard counters incl. pendingUsers + last-30-day
     activity), /analytics/patients (byDistrict/byStatus/byPatientStatus groupBy),
     /analytics/follow-up-gaps (DBT/DM/HIV/UDST/ContactTracing — counts rows whose value
     contains "Not Updated", the Nikshay pending marker), /analytics/uploads (admin only:
     per uploader/region/fileType), /analytics/timeline (daily series via $queryRaw).
   - Audit browsing: GET /audit-logs (admin, filters actorId/entity/action-prefix,
     paginated). **AuditLog.id is BigInt → serialized to string** or JSON.stringify throws.
   - **visits nikshayIds now AUTO-CREATE stub patients** (user decision) instead of
     rejecting: format still enforced (6-12 digits) so typos can't create junk, and each
     auto-creation writes a `patient.autocreate` audit row for reconciliation.

11. **District scoping + admin patient editing DONE (2026-08-01)** — user decision:
    admins edit patients inline; staff see ONLY their assigned districts.
    - **RegionDistrict table**: explicit district→region map. Region names do NOT match
      Nikshay district values reliably — Goregoan/GOREGAON (transposed letters),
      Grant-Road/GRANT ROAD, Dadar covers DADAR *and* DADAR LAB, and ANDHERI/BANDRA/SION
      have no region at all. String matching would silently hide patients, so mapping is
      explicit, with POST /regions/auto-map-districts (normalized match, fills gaps only)
      and GET /regions/unmapped-districts surfacing the rest to admins.
      Note prod also has non-geographic "regions" in user assignments: Geo-Tagging, Adherance.
    - `ScopeService` (src/common/scope.service.ts) is the ONE place deciding visibility.
      Admin = unrestricted; staff = districts mapped to their regions; **no regions = sees
      nothing** (fails closed). Applied to patient search, detail, filter-options, and all
      document routes (list, signed URL, upload, delete).
    - Patient create/update are now **ADMIN-only** (was any verified user).
    - **Two access-control bugs caught by testing, both from object-key collisions:**
      (a) `where.district = q.district` overwrote the scope clause → staff could read any
      district via `?district=X`. (b) `{ ...scope, district: {not: null} }` in
      filterOptions did the same. Both fixed by putting scope in its own `AND` branch.
      **Rule: never merge a security scope and user filters into the same object keys.**
    - Frontend: PatientEditForm (admin-only Edit button in the panel; sends only changed
      fields; known Nikshay status values offered as dropdowns to avoid typos breaking
      reports), and a Regions & districts page with the unmapped-district warning banner.

12. **Account-claim / password-reset flow DONE (2026-08-01)** — needed before migration
    cutover, since Google-login users arrive with passwordHash = null.
    - `PasswordToken` table stores only a **SHA-256 hash** of the token (a leaked DB row
      must not be usable). Purposes: CLAIM (7-day TTL, admin-issued) and RESET (1h,
      self-service). Single-use, and issuing/using one deletes the user's other live tokens.
    - `POST /auth/forgot-password` — **always** returns the same message whether or not the
      email exists (no account-enumeration oracle). Picks CLAIM vs RESET automatically by
      whether the user already has a password.
    - `GET /auth/password-token/:token` — lets the page name the account before committing.
      Missing / used / expired all return one identical message.
    - `POST /auth/set-password` (min 8 chars), `POST /users/:id/claim-link` (admin).
    - `MailService` (src/mail) currently **logs** the email; swap its `send` body for SES at
      deploy. `WEB_URL` env drives the link host.
    - Users list now exposes `hasPassword` (never the hash) so admins can see unclaimed
      accounts — shown as a "Not claimed" badge with a "Send set-password link" action that
      also displays the URL to copy while email is unconfigured.
    - UI: `/set-password` page, "Forgot password?" on the admin login and on the mobile
      sign-in screen.
    - **Bug found via UI testing:** the api client redirected to /login on ANY 401, and
      AuthProvider calls /auth/me on every page — so a logged-out visitor was bounced off
      any public page, including the claim link. Now it only redirects when a token existed
      (a lapsed session), and never on /login or /set-password.

13. **Firestore → Postgres migration DONE (2026-08-01)** — scripts written and validated
    against the real export.
    - `export/export_all.py` → `export/full/*.json` (13 collections, ~19MB, ~2 min; no
      per-doc subcollection scan, which is what made the first attempt crawl).
    - `api/prisma/migrate-firestore.ts` — **dry run by default**, `--commit` to write.
      Idempotent (upserts on natural keys); re-running produced identical counts.
      Run: `DATABASE_URL=... npx tsx prisma/migrate-firestore.ts --commit`
    - Validated into a scratch DB (`mjk_migrate`) in **23 seconds**:
      216 users / 345 user-regions / 23 regions / 20,868 patients / 25,090 documents /
      8,703 facilities / 359 visits / 1,561 visit images / 26 doc types / 9 tasks.
    - Files are NOT migrated: every Document has `s3Key = null` + `legacyUrl`. Schema
      changed to make `s3Key` nullable (Document + VisitImage) and
      `GET /documents/:id/url` returns the legacy URL with `legacy: true` when there's
      no S3 object. **UI must keep tolerating that.**
    - **Bugs found only by running against real data:**
      1. 12 region notification emails referenced regions that existed nowhere else
         (WARD1-5, Andheri-East/West) and were being dropped. Migration now creates
         regions from the `email` collection too — which also closed the ANDHERI
         districts mapping gap.
      2. `auto-map-districts` matched by arbitrary prefix order. Fixed to prefer exact,
         then LONGEST match. Prod contains truncated duplicates ("Dad" vs "Dadar",
         "Mal" vs "Malad") where the wrong pick silently blanks dozens of staff.
      3. **Still unresolvable by matching: "Goregoan" (34 staff) vs "Goreg" (1 staff)**
         — GOREGAON/Goregoan have transposed letters so neither is a prefix of the
         other. Auto-map gives GOREGAON to "Goreg", leaving 34 staff with 0 patients.
         Added a `review` array to the auto-map response + a red warning card on the
         Regions page. **An admin must fix this mapping by hand after migrating.**
      4. Firestore ids are 20-char auto-ids, not UUIDs, so `ParseUUIDPipe` made every
         migrated document and task unreachable (400). Replaced with `EntityIdPipe`
         (src/common) on documents/tasks/visits; users keep UUID validation.
    - Source-data cleanups the NGO should make: junk regions "Goreg", "Dad", "Mal",
      WARD1-5 (0 staff), and non-geographic "Geo-Tagging"/"Adherance" region tags.
    - All 216 migrated users have `passwordHash = null` → they use the claim flow.

14. **Transport backend BUILT (2026-08-01)** — see TRANSPORT-SCHEMA.md.
    - **Schema recovered without the MySQL dump**: the old Eloquent models declare
      `$fillable`, controllers show the semantics. Dump no longer needed.
    - Decisions: separate Flutter app for couriers; **UP/Mahoba operation is CLOSED so
      Transport reuses the existing Mumbai `Facility` registry** (5,638 PVTHF collection
      points, 796 PVTLAB labs) rather than its own site table; invoicing rebuilt.
    - Models: Sample, SampleLeg (4 stages), Specimen, TestType, CourierAssignment,
      CourierPing, TransportInvoice(+Item); Role gained COURIER; Facility gained
      latitude/longitude/locationSetAt/photoKey.
    - The old 46-column `add_sample_box_detail` (same 5 measurements repeated with four
      column prefixes) is normalised into one SampleLeg row per stage.
    - API: /transport/samples (list, by-qr, create, legs, photos), /transport/queue
      (the 4 home tiles), /transport/geofence-check, /transport/ping,
      /transport/specimens, /transport/test-types, /transport/invoices(+preview).
    - **Site coordinates gap solved by self-capture**: Mumbai facilities have addresses
      but no lat/lng. The first confirmed arrival at a site saves the courier's GPS as
      that site's location; the geofence isn't enforced until then. Verified working —
      0 m at the site, correctly rejecting a point 4.9 km away.
    - Stage ordering enforced (out-of-order and duplicate stages rejected);
      `geofenceOverridden` records the "Proceed anyway" case so admins can see it.
    - **Kilometre billing deliberately NOT replicated**: the old code summed the four raw
      odometer readings (`$val15+$val25+$val35+$val45`), billing 6,505 km for a 23 km
      trip. New code bills distance actually driven (max−min reading) and returns
      `legacyReadingTotal` so the NGO can compare with historical invoices.
      **Needs the NGO to confirm before go-live.** (Related old bug found:
      `'to_actual_kilometer' => $data['to_sample_date_time']` writes a timestamp into a
      kilometre column.)
    - Invoices mark what they billed (Sample.invoicedAt / SampleLeg.invoicedAt) so a
      re-run cannot double-bill — verified.
    - **Still to build: the MJK Transport Flutter app** (courier-facing four-stage flow)
      and admin screens for samples/invoices.

15. **MJK Transport courier app BUILT (2026-08-01)** — `~/mjk-rebuild/transport-app`.
    Flutter, same theme/api/auth as MJK Field. `flutter analyze` clean.
    APK at `~/Downloads/MJK-Transport.apk` (66 MB), built against the LAN IP.
    - Screens: sign-in → home (4 queue tiles + "Scan a sample"), QR scanner
      (mobile_scanner, with manual-entry fallback), sample details form,
      sample detail (stage progress), record-leg screen, sites list with arrival
      check + Navigate, per-status sample lists.
    - `core/location.dart` — `LocationService`: permission handling, single
      high-accuracy fix for arrival, and a `distanceFilter: 50` position stream
      that POSTs breadcrumbs to /transport/ping. **The device never decides
      whether the courier is "there"** — it reports lat/lng/accuracy/capturedAt
      and the mock-provider flag, and the server rules.
    - Route tracking starts when a stage is recorded and stops after the final
      delivery.
    - Record-leg screen leads with the location verdict, then odometer photo +
      reading (labelled "cross-check only — distance is measured by GPS"),
      cold-chain temperature (pickup and lab handover only), and a signature pad
      for handover stages. A failed check requires an explicit "Record anyway",
      which is stored as `geofenceOverridden`.
    - Android manifest: INTERNET (again only in debug/profile by default),
      ACCESS_FINE/COARSE_LOCATION, CAMERA, and the dev-only cleartext config.
      iOS Info.plist got the location/camera/photo usage strings — without them
      iOS silently fails at runtime and App Store review rejects the build.
    - **Still to build: admin screens for transport** (samples list, verification
      trail, invoices) in the Next.js panel.

16. **Transport admin screens BUILT (2026-08-01)** — `/transport` and
    `/transport/invoices` in the Next.js panel (both admin-only, added to the sidebar).
    - Samples list: search by QR/Nikshay/patient, status filter, route + courier,
      GPS distance, and a **"Check" badge on any run with a non-VERIFIED or
      overridden stage** so problems surface without opening each one.
    - Slide-over shows the run details plus the **verification trail**: every stage's
      verdict (Location verified / Away from site / Stale / Poor accuracy / Mock
      location / Impossible movement), metres from site, accuracy, odometer,
      temperature, who signed, a map link for the recorded coordinates, and the
      odometer/box/signature photos via signed URLs.
    - Invoice generator: kind + district + date range + rate, **Preview before
      Generate**. The preview states plainly that distance comes from the GPS track,
      shows the odometer cross-check and what the old system would have billed, and
      flags any run with no GPS track (billed from the odometer instead). Per-run
      table shows GPS vs odometer source per line.
    - Demo data on mjk_migrate: 13 runs across 4 districts, 50 legs, 15 flagged.
      Preview for Dadar reads **₹624 (52 km GPS)** vs **27,547 km** the old rule
      would have billed — a useful screen to show the NGO.

17. **Four gaps closed before the demo (2026-08-02)** — verified against `mjk_migrate`
    with curl + playwright; all QA rows removed afterwards.
    a. **Single-facility add/edit/delete UI.** `/facilities` gained an "Add facility"
       button and Edit/Delete in the slide-over (`POST /facilities` and
       `PATCH /:hfid` existed but nothing called them). Blank fields PATCH as `null`
       so clearing works; district/type use `<datalist>` of existing values so new
       spellings are a deliberate act, not a typo. `DELETE` now refuses a facility
       referenced by visits/runs/legs and says what is in the way (it would have hit
       a foreign key otherwise). Coordinates stay courier-captured — not editable here.
    b. **COURIER role is assignable.** `SetRoleDto` was `@IsIn(['ADMIN','STAFF'])`, so
       the enum value was unreachable. Users list now has a 3-way role Select.
       **The role is a real boundary:** patients/visits/tasks/documents/document-types/
       analytics/regions controllers got class-level `@Roles('ADMIN','STAFF')`;
       transport/facilities/masters are explicitly `+COURIER`. Verified: courier gets
       403 on all six, 200 on transport+facilities; staff unchanged. Self-demote guard
       is now `role !== 'ADMIN'` (was only blocking STAFF). A courier signing into the
       admin panel is redirected to /facilities and sees only that nav item.
    c. **Sample options page** (`/transport/masters`): add/rename/remove specimens and
       test types, with sample counts. Rename added to the API (`PATCH`), delete now
       409s when in use — history keeps its meaning; renaming is the intended edit.
    d. **Invoice detail + export.** Clicking a generated invoice opens a slide-over
       with its lines, **Download CSV** (UTF-8 BOM — Excel mangles ₹ and Marathi names
       without it) and **Print / Save as PDF** (self-contained HTML in a new tab →
       browser print dialog; no PDF library). Verified: CSV totals 11+24+17 = 52 km,
       ₹132+288+204 = ₹624, matching the invoice.
    - Also fixed: sidebar used `startsWith`, so /transport/invoices lit up Transport
      too — now longest-match wins. Header showed "Field staff" for couriers.
    - **`brew services` is broken on this Mac** (Ruby `stop_timeout` error). Start
      Postgres with:
      `/opt/homebrew/opt/postgresql@16/bin/pg_ctl -D /opt/homebrew/var/postgresql@16 -l /opt/homebrew/var/log/postgresql@16.log start`
      A stale `postmaster.pid` after a reboot blocks startup; check the PID is really
      Postgres before clearing it.

18. **Demo deployment prepared — BLOCKED ON AWS PERMISSIONS (2026-08-02).**
    User decided: **demo runs on generated fake data, no domain**, real migration
    happens only after NGO approval.
    - **`prisma/seed-demo.ts`** — a full invented dataset (refuses to run without
      `DEMO_SEED=1` because it wipes everything; fixed RNG seed so re-runs are
      identical). 8 wards, 2 admins + 8 staff + 3 couriers + 2 pending approvals,
      96 facilities (60% with coordinates — the rest await first arrival, matching
      the real state), 177 patients, 177 documents with real placeholder JPEGs on
      disk, 35 visits, 25 tasks, 36 transport runs with GPS tracks and 18
      deliberately failed location checks so the verification trail has content.
      One patient in an unmapped district (SION) keeps the regions warning honest.
      Local DB: **`mjk_demo`**, `STORAGE_DIR=./storage-demo`.
    - **`deploy/`** — provision.sh (Ubuntu 24.04: Node 22, PM2, nginx, Postgres,
      certbot, ufw; generates .env with a fresh JWT secret), nginx.conf,
      deploy.sh, ecosystem.config.js, README.md runbook.
    - **No domain → `<dashed-ip>.nip.io`.** nip.io resolves the name to the IP, so
      Let's Encrypt issues a real cert and the demo is HTTPS from day one. Needs an
      **Elastic IP**: the APKs compile `API_BASE` in, so a changing IP means
      reinstalling on every tester's phone.
    - **admin-web is now `output: 'export'`** + `trailingSlash` (nginx try_files).
    - **CI/CD**: `.github/workflows/deploy.yml` — push to main → typecheck, build,
      rsync, `prisma migrate deploy`, `pm2 startOrReload`, smoke test. Known-hosts
      is pinned, not keyscanned. **CI does not cover the Flutter apps** — a
      sideloaded APK never auto-updates.
    - **Git repo initialised** (359 files, first commit). `.gitignore` excludes
      `export/dump|full|samples` — 26 MB of REAL patient records that must never
      be pushed. Verified: 0 such files tracked, no secrets in the staged content.
    - **BLOCKER: `mjk-app-user` has S3 only.** `aws ec2 describe-regions` →
      AccessDenied, same for rds/iam. Nothing can be provisioned until that user
      gets EC2 rights (or a console session does it). Also: default region is
      **eu-north-1**; the demo should be **ap-south-1** (Mumbai).
    - Cost estimate: t3.small + 30 GB gp3 + EIP ≈ **$18/mo** in ap-south-1.

### Running the demo on the laptop (2026-08-03)
**All three front-ends run locally with no network at all** — the two Flutter
apps are built for **web** (`flutter build web`, Chrome target) and served as
static files, so the NGO sees the real apps in a browser window without phones,
emulators or wifi. `transport-app` had no web target; `flutter create
--platforms=web .` added one. All deps (geolocator, mobile_scanner, signature,
image_picker) work on web.
- Ports: panel 3100, MJK Field 3200, MJK Transport 3300. API base is
  **http://localhost:3000/api** in every build — nothing depends on the LAN IP.
- **GPS on web**: the browser reports the laptop's real position, which is
  nowhere near the seeded Mumbai facilities, so every arrival check would fail.
  Set Chrome DevTools > Sensors > Location to **19.030687, 72.855729**
  (CARE POLYCLINIC, DADAR) and the geofence passes. Verified end to end under
  playwright: signing in, the site list, and an arrival that saved the site's
  coordinates ("Location saved for this site") all work in the browser.
- **Demoing on a real Android phone** (2026-08-03): `demo.sh` serves `demo-apk/`
  on :3400 — open `http://<lan-ip>:3400` on the phone and install from there, no
  cable needed. APKs rebuilt against `http://192.168.29.73:3000/api`; verified
  INTERNET/FINE_LOCATION/CAMERA are in the release manifest and that a courier
  login succeeds through the LAN IP (macOS firewall already allows node).
  **The phone reports its real position**, so either use a site still showing
  "No GPS yet" (first arrival sets it — `location.service.verify` returns
  VERIFIED when the site has no coordinates) or run
  `./demo.sh relocate <lat> <lng>`, which shifts every sited facility by one
  offset so the layout — and therefore the pass/fail geofence story — survives.
  The Flutter **web** builds are useless on a phone browser: camera and
  geolocation need a secure context, and the LAN IP is plain HTTP.
- **QR scanning works in the browser.** mobile_scanner drives the webcam on web;
  verified by feeding chromium a generated QR through
  `--use-file-for-fake-video-capture`, which decoded and opened the sample form.
  `demo-qr/index.html` is a printable sheet of codes (6 unused + runs at each
  stage); the scan screen also has "Enter code manually" as a fallback.
- **Photo capture had to be made web-safe (2026-08-03).** The record-leg screen
  held photos as `dart:io File` and wrote the signature PNG to a temp file —
  both throw in a browser, so the evidence half of the flow was dead on web and
  would have failed *after* the leg had already POSTed. Now `ApiClient.uploadBytes`
  + an in-memory `UploadFile`; on web the cropper is skipped (`kIsWeb`) because
  image_cropper needs platform views the web build lacks. Verified end to end:
  a four-stage run recorded from the browser with an uploaded odometer photo and
  a drawn signature, showing correctly in the admin verification trail.
- **`serve -s` was wrong for the admin panel.** The blanket rewrite to index.html
  made a direct link or a refresh on /transport/ render the *dashboard*. The Next
  export writes a real index.html per route, so the panel is served WITHOUT -s;
  the two Flutter apps still need it.


`./demo.sh start|status|stop|reseed` — brings up Postgres, the API (on **mjk_demo**
with `STORAGE_DIR=./storage-demo`) and the static panel on :3100, then prints the
URLs and the demo logins. It clears a stale `postmaster.pid` automatically and
**warns when the LAN IP no longer matches the API base baked into the panel build**
— that mismatch is invisible until a login silently fails, and it also means the
APKs need rebuilding. Phone access: same wifi, `http://<lan-ip>:3100`.

## Next up 🔨 (in order)

### Phase B leftover — ASK USER
- Region email notification on upload (old `email` collection mapped region→email).
  Keep it? If yes: SES in prod, log-only in dev. Not built yet.

### Phase E — Next.js admin frontend — ALL PAGES BUILT (2026-08-01)
Location: `~/mjk-rebuild/admin-web` (Next 16, React 19, Tailwind 4, static-export safe).
Run: API `cd ~/mjk-rebuild/api && npm run start:prod` (:3000);
UI `cd ~/mjk-rebuild/admin-web && npx next build && npx serve out -p 3100 -s`
(**`next start` no longer works** — `output: 'export'` is on as of 2026-08-02;
use `next dev` while developing).
Screenshots: `node shots.mjs` / `shots3.mjs` with SHOT_DIR set (playwright installed).

Pages: login, dashboard (action-queue first), patients (search + slide-over + doc
lightbox + upload + Nikshay import + admin inline edit), facilities (+import),
visits (+photos, staff/date filters), tasks, users (approvals, role, region picker),
regions & districts (mapping + unmapped warning), analytics (charts), audit log.

**UI decisions in force:** clean clinical (teal accent, navy ink, #F7F9FB canvas,
dark mode); collapsible sidebar (drawer on phone); slide-over patient panel; fully
responsive incl. phone; staff get a trimmed nav (patients/facilities/visits/tasks).

**Frontend conventions:**
- `src/lib/api.ts` — fetch wrapper, JWT in localStorage, 401 → clears token + /login.
- `src/lib/auth.tsx` — AuthProvider; restores session via /auth/me (DB re-check).
- `src/components/ui.tsx` — Button/Input/Select/Field/Card/Badge/StatusBadge/Spinner/
  EmptyState/ErrorNote/SlideOver/Modal + **Portal**. ALL overlays go through Portal:
  a lightbox rendered inside a slide-over paints *under* it otherwise, whatever the
  z-index (stacking context trap — this was a real bug).
- `src/components/charts.tsx` — BarList / FollowUpBars / TrendChart.
  **Chart palette is the dataviz skill's validated documented palette**, NOT the UI
  accent: slot1 blue #2a78d6/#3987e5, slot2 orange #eb6834/#d95926 (validated
  PASS on all six checks in both modes); status good #0ca30c / warning #fab219 for
  done-vs-pending (state, not identity — always with a text label). Single-series
  bars use one hue and no legend; 2-series trend has a legend + crosshair tooltip;
  "View as table" keeps every value reachable without hovering.
- Query-param/state-driven detail views — no dynamic routes, so `output: 'export'`
  stays possible for S3+CloudFront.

### PPSA mobile — BUILT (2026-08-01), `~/mjk-rebuild/ppsa` (app name "MJK Field")
Flutter 3.44.8 / Dart 3.12.2, SDK cloned per-user to `~/development/flutter`
(shared Mac — never brew-cask it), PATH added to ~/.zshrc.
Packages: http, provider, flutter_secure_storage, image_picker, image_cropper,
cached_network_image, intl. `flutter analyze` clean, widget test passes.

Screens: sign in / register, pending-approval gate, bottom nav with
Patients (search + infinite scroll) → Patient detail (details, follow-up chips,
document grid w/ signed-URL thumbnails, camera|gallery → crop → upload),
Visits (list + Record visit: facility search, doctor, reason, switches,
Nikshay IDs, multi-photo), Tasks (own only, toggle done), Profile (own regions,
server, sign out).

- **API base is compile-time**: `--dart-define=API_BASE=...`; default
  `http://10.0.2.2:3000/api` (Android emulator → host). Web build for verification
  used `http://localhost:3000/api`.
- JWT lives in **flutter_secure_storage** (keychain/keystore), not shared prefs.
- Theme mirrors the admin palette exactly (`lib/theme.dart`) so both read as one product.
- **Verified running against the real API** by adding a temporary web target and
  driving it with playwright — staff login showed exactly the 4 district-scoped
  patients, proving the backend scoping carries through to mobile.
- Bugs found and fixed during that verification:
  1. Long Nikshay status strings overflowed the card → pill label now Flexible+ellipsis.
  2. Profile listed ALL regions (it fetched /regions). **API gap**: staff had no way
     to read their own assignment (/users/:id is admin-only). Added regions to
     **GET /auth/me**, and login now follows up with /auth/me to populate them.

**Android build — WORKING (2026-08-01).** Toolchain, all per-user:
- Android SDK at `~/Library/Android/sdk` (cmdline-tools 19.0, platform-tools,
  platforms 35+36, build-tools 36.0.0). ANDROID_HOME exported in ~/.zshrc.
- **JDK 21 (Temurin) at `~/development/jdk/jdk-21.0.12+8`** — the Mac's Java 26 is
  incompatible with the project's Gradle 9.1; `flutter config --jdk-dir=...` points
  Flutter at 21. Don't remove it.
- Build: `flutter build apk --release --dart-define=API_BASE=http://<host>:3000/api`
- **Two release-only blockers found and fixed in android/app/src/main/AndroidManifest.xml:**
  1. Flutter puts `INTERNET` permission only in the debug/profile manifests — a release
     APK has NO network access until it's declared in the main manifest. Added.
  2. Android 9+ blocks cleartext HTTP. Added `res/xml/network_security_config.xml`
     which keeps cleartext **off by default** and allows it only for dev hosts
     (10.0.2.2, localhost, 127.0.0.1, the LAN IP). **Narrow/remove this once the API
     is behind HTTPS** — it exists only for on-device testing.
  Also set android:label to "MJK Field".
- Latest APK copied to `~/Downloads/MJK-Field.apk` (51 MB), built against
  http://192.168.29.73:3000/api (laptop LAN IP — rebuild if the IP changes).

**Still to do for PPSA:** iOS needs Xcode (App Store, user must install) + CocoaPods.
Consider screenshot blocking (old app used flutter_windowmanager) and offline
queueing for uploads on poor networks. Not built.

### Odometer photo dropped for a position panel (2026-08-03)
The record-leg screen no longer asks for a photo of the odometer: a picture of a
dial proves a number was displayed, not where the courier was. In its place a
**Position** card shows the exact fix the stage will be recorded with —
coordinates, accuracy, distance to the site, whether the site has a location yet,
and a "Check my location again" button. The odometer *reading* stays as the
cross-check; the sample-box photo and the signature are untouched.

`demo-apk/locate.js` (port 3401, localhost only, started by demo.sh) serves a
one-button page: allow location once and `relocate-demo.ts` moves the demo sites
to you. It anchors on a real collection point so **that site sits exactly at your
position** — anchoring on the cluster centroid left the nearest site ~500 m away,
outside the 300 m geofence, so every arrival check failed and the demo proved
nothing. The other sites land 1-2 km out, which keeps the failure case honest.

### NGO feedback, meeting of 2026-08-03
Priorities changed: **Transport app + web admin only**. The Field (PPSA) app is
parked — do not spend time on it.
1. **Signed-at timestamp — DONE.** The signature pad now carries a live ticking
   clock, and the pad *and* the clock are captured together via a
   RepaintBoundary, so the time is baked into the uploaded PNG rather than
   living in a separate editable field. Verified: the stored image is 970×518
   and reads "3 Aug 2026, 11:40:53 PM · Signed at".
2. **UI direction — FIRST PASS DONE.** The reference is the same old-app video
   (~/Documents/VID-20260731-WA0003.mp4), "modern version of this". Frames
   extracted with ffmpeg scene detection show the language they recognise:
   **sky-blue header (~#4A9CBB) with a centred white title, a white sheet with
   rounded top corners tucked under it, big full-width blue action buttons**, and
   — importantly — the **date/time printed inside the signature box, bottom
   right**, which is exactly the feature they asked for.
   Applied: `transport-app/lib/theme.dart` now carries the blue (deepened to
   #2C8FB4 so white text clears 4.5:1 — the original did not), blue AppBar with
   centred white title, 12–14px radii, filled inputs, 54px primary buttons;
   `SheetBody` in widgets/common.dart is the rounded white sheet. The admin
   panel's accent moved to the same blue in globals.css so the two read as one
   product. Still to do if they want it: the site cards with photo thumbnails
   and "Navigate here" / "Already reached" buttons from the old list screen.
3. **Home collection from a patient's house — ON HOLD, idea only.** No fixed
   site to geofence against. Sketch: bind the visit to the patient's registered
   address geocoded once by an admin, require an OTP to the patient's phone or a
   patient signature, keep the continuous track from the last verified site, and
   flag anything where the courier never left the road. Do not build until
   deployment is done.
4. **Deploy first** — the NGO wants to demo on a live URL themselves. A new AWS
   account exists; credentials not yet on this machine (`~/.aws` still holds
   only the old `mjk-app-user` in 310544499073, S3-only).

### Camera back-gesture crash (2026-08-04)
Reported: tapping the sample-box photo opens the camera, and swiping back from
it closes the app. Two causes addressed, neither reproducible from this machine:
- `android:enableOnBackInvokedCallback="true"` — on Android 13+ without it the
  system can finish the activity on a back gesture instead of routing it to
  Flutter, which presents as the app closing itself.
- Android destroying MainActivity while the camera is in front (normal on a
  low-memory phone). `android:largeHeap="true"` makes it less likely, and
  `_recoverLostPhoto()` in record_leg_screen calls
  `ImagePicker().retrieveLostData()` on init and on resume, so a photo taken
  just before the kill is picked up when the courier reopens that stage. Only
  one photo remains on the screen (the odometer one was removed), so there is no
  ambiguity about which slot it belongs to.
- **Reproduce reliably** with Developer options → "Don't keep activities" ON.
- **Not covered:** typed odometer/temperature/name are still lost if the process
  dies. Persisting a per-stage draft would fix that — not built.

### Phase F — Migration
- Full Firestore export (no subcollection scan) → import scripts into Postgres.
- **PATIENT FILE MIGRATION IS OUT OF SCOPE** — confirmed by the NGO 2026-08-01. The
  ~25k documents on cillyfox.com / ppsa.mjkngo.in do NOT need moving. Document rows
  can still be imported from LOGS with `legacyUrl` kept for reference; `s3Key` will be
  empty for historical rows, so the UI must tolerate a document with no retrievable
  file. New uploads go to S3 as normal. No server access needed from the user.
- Users: migrate with firebaseUid, passwordHash=null → account-claim flow (BUILT, see below).

### LIVE (2026-08-04) — https://52-66-64-79.nip.io
AWS account **321043733133**, user `mjk-deploy`, profile `mjk`, region
**ap-south-1**. One t3.small (`i-01aac00fb9b0091de`, Ubuntu 24.04) with Elastic
IP **52.66.64.79**, security group `sg-03413ff76443ba0ad` (22 from the office IP
only, 80/443 open). SSH key `~/.ssh/mjk-demo.pem` — **the only copy**.
Let's Encrypt cert for `52-66-64-79.nip.io`, auto-renewing.

- Panel: https://52-66-64-79.nip.io · API: `/api` · APK: `/app/`
- Data: **generated demo data** (`SEED=1` on first deploy). No real records.
- Deploy: `HOST=52-66-64-79.nip.io SSH_TARGET=ubuntu@52.66.64.79 SSH_KEY=~/.ssh/mjk-demo.pem deploy/deploy.sh`
  (add `SEED=1` only to wipe and reload demo data).

**Five things that broke on the way, all fixed in the scripts:**
1. `/srv/mjk` was owned by a service user while deploys arrive as `ubuntu` —
   provision.sh now uses `ubuntu` throughout.
2. `deploy.sh` passed the SSH key to rsync but not to ssh. Both now come from
   one `SSH_KEY` variable.
3. **Backticks inside the unquoted heredoc ran on the laptop** and their output
   was injected into the remote script (`bash: line 4: added: command not found`).
   Never put backticks in that block.
4. `npm ci` fails on the server: the lockfile is written on macOS/arm64 and omits
   linux-only optional deps (`@emnapi/*`). Uses `npm install --omit=dev` instead.
   Both lockfiles also had to be resynced locally.
5. `prisma.config.ts` was not in the rsync list, so `prisma migrate deploy` had
   no datasource url; and `dotenv` was a devDependency, so with `--omit=dev`
   nothing read `.env`. Config file now shipped, dotenv moved to dependencies.

**APKs live at `/app/`, served from `/srv/mjk/downloads`** — deliberately outside
the web root, which every deploy rsyncs with `--delete`.

### Phase G — AWS deploy (superseded by the section above)
- VPC: EC2 public subnet, RDS private. nginx TLS (certbot) → NestJS (PM2).
- S3 + CloudFront for admin-web static export and for docs bucket (OAC, signed URLs).
- Backups: RDS automated snapshots daily. CloudWatch basic alarms.
- CI later if user wants (gh actions → rsync/ssm deploy).

## Key security notes (from old system — fix in migration comms)
- Old Transport repo has committed .env with live MySQL creds (198.71.227.95) — advise rotation.
- Old admin password stored in plaintext Firestore doc.
- cillyfox.com serves patient files over plain HTTP.
- Hardcoded Google Maps API key in Transport repo.

## Gotchas learned
- **ES2023 class fields**: every declared DTO property exists as an own key set to
  undefined, so `Object.keys(dto).length` is useless for "did the client send only X?".
  Test for defined *values* instead (bit us in TasksService.update).
- Prisma BigInt columns aren't JSON-serializable — map to string in controllers.
- Kill stale `node dist/src/main` before smoke tests or you test the previous build.

## Conventions in the codebase
- Guards: `@UseGuards(JwtAuthGuard, RolesGuard)` + `@Roles('ADMIN')` at controller or route level
- DTOs: class-validator, global ValidationPipe (whitelist+transform), prefix /api
- Services throw Nest HTTP exceptions; admin mutations write AuditLog
- Prisma client imported from `../../generated/prisma/client`; PrismaService is @Global()
- Test flow: `npm run build && npm run start:prod` then curl (kill stale `node dist/src/main`
  processes first — stale servers caused phantom 404s once)
