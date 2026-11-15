# MJK — working rules

This repo runs a **live production system** holding real paediatric TB patient
data for an NGO. ~6 couriers depend on it daily. Read this before touching
anything.

## Rules of engagement (non-negotiable, set by the repo owner)

- **The human runs every command that touches production.** Do not SSH to the
  box, run `deploy/deploy.sh`, or invoke AWS CLI against the NGO account.
  Explain exactly what a command does and why, hand it over, wait for the pasted
  output. Read-only inspection of this local repo is fine.
- **Get explicit approval before any code change**, with an explanation of what
  will change.
- **Before anything destructive or irreversible** (delete, overwrite, drop,
  `rm`, DB mutation, DNS/TLS change, security-group change): state the blast
  radius, confirm a backup exists, get an explicit "go".
- **No secrets in chat.** Never paste real passwords, DB URLs with credentials,
  AWS keys, or the SMTP app-password into the conversation.
- **Always back up before mutating data.**
- **One step at a time.**

## Layout

| Path | What |
|---|---|
| `api/` | NestJS 11 + Prisma. Global prefix `/api`, `ValidationPipe({ whitelist: true, transform: true })`. |
| `admin-web/` | Next.js 16, **static export**. Served by nginx as files — no server runtime in prod. |
| `transport-app/` | Flutter 3 courier app (version in `pubspec.yaml`). |
| `ppsa/` | Flutter patient-provider app. Not in the courier flow. |
| `deploy/` | Runbook and scripts: `deploy.sh`, `provision.sh`, `rollback.sh`, `mjk-backup.sh`, `nginx.conf`, `version.json`. |
| `docs/` | Design and remediation docs — see below. |

`admin-web/AGENTS.md` warns that this Next.js version differs from training
data. **Read the relevant guide in `admin-web/node_modules/next/dist/docs/`
before writing admin code**, and heed deprecation notices.

## Production shape

Single EC2 box, ap-south-1. nginx serves the static admin panel and proxies
`/api` to NestJS under pm2 (**cluster, 2 workers**) on ~1.9 GB RAM. **Postgres
runs on the same host** (database `mjk`) — not RDS. Courier photos and DB dumps
go to S3 (`mjk-transport-doc`) via the EC2 instance role, no access keys.

Access is **SSM only** — no inbound port 22. The `Host i-* mi-*` block in
`~/.ssh/config` makes ssh/rsync tunnel through SSM:

```
HOST=52-66-64-79.nip.io SSH_TARGET=ubuntu@i-01aac00fb9b0091de deploy/deploy.sh
```

`HOST` is the public nip.io name, used only for the end-to-end smoke test.
`deploy.sh` stages: build on the laptop → **pg_dump + S3 upload** → snapshot the
current release → ship → rehearse pending migrations on a throwaway `mjk_uat` →
migrate + reload → smoke test. A failed smoke test auto-rolls-back **code only**;
the DB is never auto-restored. If a migration already ran, restore the
pre-deploy dump by hand (the path is printed on failure).

## Releasing the courier app

Order matters — `version.json` is what triggers the in-app forced update, so it
goes **last**:

1. Bump `transport-app/pubspec.yaml`.
2. `flutter build apk --release --dart-define=API_BASE=https://52-66-64-79.nip.io/api`
   — run this **from `transport-app/`**; a wrong cwd fails in a way that a piped
   `| tail` will hide behind exit 0.
3. rsync to `/srv/mjk/downloads/` — the versioned copy first, then
   `MJK-Transport.apk`.
4. Update `deploy/version.json` (`latest`, and `min` only when the old build
   must be blocked). Verify with sha256 on both ends.

**Signing.** Release APKs are signed with `~/.android/debug.keystore` on the
owner's Mac (`transport-app/android/app/build.gradle.kts:36`). That file exists
in **one place only**. Losing it means no existing courier install can ever be
updated again.

## Domain rules

- **Transport has exactly two leg stages**: `COLLECT_FROM_POINT` and
  `SUBMIT_TO_LAB`. The report stages in the enum are legacy and unused.
- A **serial** identifies the patient, a **suffix** identifies the tube. So
  `Sample.qrCode` stores `0001-ETBIC-MUM/2026`, never a suffixed code. Up to six
  tubes share one serial.
- ETBIC labels carry **no checksum**. Validity is purely membership in
  `SampleLabel` — the table *is* the issued inventory.
- The account-visibility setting is informational only; it controls nothing.
  Leave it alone.

## Docs

- **`docs/REMEDIATION-PLAN.md`** — the live bug backlog: BUG-1..7 (collect-flow
  data loss, geofence), SEC-1..6, OPS-1..4, with a suggested order. **Start
  here**, at the status block near the top: it says what is done, what is shipped
  but unreleased, and which line numbers have moved since they were taken.
- **`docs/APP-UX-FIX-LIST.md`** — courier-app UX findings from the 15 Nov 2026
  code review and on-phone walkthrough, as a tick-off checklist ordered by risk,
  plus the Tamil and tutorial plans.
- `docs/qr-label-series.md` — design of the NGO ETBIC label series, and the
  questions still open with the NGO.
- `deploy/README.md` — original provisioning runbook. Written pre-launch, so
  parts of it describe a box that no longer exists in that state; `deploy.sh` and
  this file are the current truth.

The per-project `README.md` files in `api/`, `admin-web/`, `transport-app/` and
`ppsa/` are untouched framework boilerplate. They carry no project information.
