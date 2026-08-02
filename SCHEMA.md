# MJK Firestore — Live Schema Map (sampled 2026-07-31, project insta-95b85)

~60k docs. The live system is NEWER than the GitHub repos (visits/visit_entry added later;
timestamps run through mid-2025; old `region`/`IMAGES`/`Task`/`pdf` collections no longer exist).

## Collections

### users (216)
Doc ID = Firebase Auth UID.
- `id` (== doc id), `name`, `email`, `photoUrl` (Google avatar), `isVerified` (bool, admin-approval gate)
- `region`: string[] — list of region names (denormalized by name, not id)

### regions (11)
- `id`, `region` (name). Mumbai areas: Malad, Kandivali, Dadar, Prabhadevi, Bandra…

### NIKID (13,684) — patients
Doc ID = Nikshay ID (8-digit).
- `id` (== doc id), `diagnosis` (often null)
Thin on purpose: patient detail lives in `analysis`, files in `LOGS`.

### analysis (11,668) — Nikshay patient report data (imported from Excel)
Doc ID = Episode ID.
- `Episode ID`, `Patient Name`, `Primary Phone`, `Patient_Status` (e.g. DIAGNOSED_NOT_ON_TREATMENT_CLOSED),
  `status` ("missing"…), `Diagnosis Date` (ts), `Current District`, `Current Facility PHI`,
  `DBT`, `DM`, `HIV`, `UDST`, `Contact Tracing` (each a status string like "… Not Updated")
Field names have spaces — straight import of Nikshay Excel columns.

### LOGS (25,090) — uploaded patient documents (this is the real files table)
- `nikid`, `region`, `name` (patient), `filetype` (image/pdf/audio), `url`, `time` (ts), `id`
- URLs point to EXTERNAL hosting, not Firebase Storage:
  `http://cillyfox.com/tanmay/AllNIKID/<nikid>/<file>` and `http://ppsa.mjkngo.in//AllNIKID/...`

### visits (359) — doctor/facility visit records (newer feature, not in GitHub code)
Doc ID = UUID.
- `docId`, `StaffId` (user uid), `doctorName`, `hfid` (health facility id), `reason`,
  `isVisited` ("Yes"/"No"), `isPresent`, `image` (string[] of ppsa.mjkngo.in URLs),
  `nikishayId` (array), `timestamp`

### visit_entry (8,708) — health facility master list (newer feature)
- `hfid`, `facilityName`, `facilityAddress`, `facilityContact`, `type` (PVTHF…),
  `district`, `tbUnitName`, `contactPersonName`, `contactPersonDesignation`, `staffEmail`

### tasks (9)
- `userId`, `userName`, `taskName`, `task` (a Google Sheets doc id!), `date` (ts), `status` (bool)

### Types (19) / Types2 (7) — document/activity type configs; just `name`

### email (22) — region→email notification mapping: `region`, `email`

### admin (1) — single doc with PLAINTEXT `admin password`  ⚠️

### user_activity_logs (1) — stray experiment, ignore

## Key findings for the rebuild
1. **Files are NOT in Firebase Storage** — they're on cillyfox.com (http, no TLS) and
   ppsa.mjkngo.in. Migration must crawl LOGS/visits URLs and re-upload to S3.
2. **Admin password is plaintext in Firestore.** Replace with proper hashed auth.
3. `analysis` is an Excel import of Nikshay program data — rebuild should keep an
   import pipeline (CSV/Excel upload) rather than hand-entry.
4. Live app ≠ GitHub code: visits/facilities feature exists only in production.
   Rebuild scope must include it.
5. Users→regions is by name strings; normalize to FKs in Postgres.
6. tasks.task references Google Sheets docs — clarify if that workflow stays.

## Proposed Postgres schema (draft)
- `users` (id, name, email, photo_url, is_verified, role)
- `regions` (id, name) + `user_regions` (user_id, region_id)
- `patients` (nikshay_id PK, name, phone, status, patient_status, diagnosis_date,
  district, facility_phi, dbt, dm, hiv, udst, contact_tracing, …)  ← NIKID + analysis merged
- `documents` (id, patient_id FK, uploader_id, region_id, file_type, s3_key, created_at) ← LOGS
- `facilities` (hfid PK, name, address, contact, type, district, tb_unit, contact_person, …) ← visit_entry
- `visits` (id, staff_id FK, facility_id FK, doctor_name, reason, is_visited, is_present,
  visited_at) + `visit_images` (visit_id, s3_key) + `visit_patients` (visit_id, nikshay_id)
- `document_types` (id, name, group) ← Types/Types2
- `tasks` (id, user_id FK, name, description, due_date, is_done)  ← native tasks, Google Sheets link dropped (decision 2026-07-31); migrate old sheet contents if needed
- `region_emails` (region_id, email)
- `audit_logs` (actor_id, action, entity, entity_id, at)
