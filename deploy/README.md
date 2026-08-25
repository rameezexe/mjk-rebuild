# Deployment runbook

One EC2 box: nginx serves the static admin panel and proxies `/api` to NestJS
(PM2), with Postgres on the same instance. This is a single-box starter setup —
see the warning at the bottom before any real patient data goes on it.

## What you need first

- An AWS user that can create EC2 resources. The current `mjk-app-user` has S3
  only (`aws ec2 describe-regions` → AccessDenied), so nothing here can run yet.
- Region: **ap-south-1 (Mumbai)** — the current default of eu-north-1 puts every
  request on a round trip to Stockholm.
- A GitHub repo, for the Actions workflow.

## 1. Instance

- Ubuntu 24.04, **t3.small** (2 vCPU / 2 GB), 30 GB gp3.
- **Allocate an Elastic IP and attach it.** The mobile apps compile the API URL
  in, so a changing IP means rebuilding and reinstalling both APKs.
- Security group: 22 from your IP only, 80 and 443 from anywhere.

## 2. Provision

```bash
scp -r deploy ubuntu@<ip>:~
ssh ubuntu@<ip> 'sudo CERTBOT_EMAIL=you@example.com bash deploy/provision.sh'
```

Installs Node 22, PM2, nginx, Postgres, certbot and ufw; creates the database and
`/srv/mjk/api/.env` with a generated JWT secret; issues a Let's Encrypt cert.

**Hostname without a domain:** the script derives `<dashed-ip>.nip.io` from the
Elastic IP. nip.io resolves that name to that IP, which is enough for Let's
Encrypt to issue a real certificate — so the box is HTTPS from day one and the
apps never send credentials in the clear. Point a real domain at it later and
re-run certbot.

## 3. Deploy

```bash
HOST=13-234-56-78.nip.io SSH_TARGET=ubuntu@13.234.56.78 SEED=1 deploy/deploy.sh
```

`SEED=1` loads the master geography and lab lists (`seed-programme.ts`). It is
idempotent — safe to run on the first deploy and again later if the master lists
change. The first admin is created separately with
`ADMIN_EMAIL=… ADMIN_PASSWORD=… npx tsx prisma/seed.ts`. After the first deploy,
pushing to `main` deploys automatically via `.github/workflows/deploy.yml`.

### GitHub setup

| Kind     | Name                  | Value                                  |
| -------- | --------------------- | -------------------------------------- |
| Variable | `DEMO_HOST`           | `13-234-56-78.nip.io`                  |
| Secret   | `DEPLOY_SSH_KEY`      | private key of a deploy-only keypair    |
| Secret   | `DEPLOY_SSH_TARGET`   | `ubuntu@13.234.56.78`                  |
| Secret   | `DEPLOY_KNOWN_HOSTS`  | output of `ssh-keyscan <ip>`, pinned   |

## 4. Mobile apps

Rebuild both APKs against the demo host **once it exists**:

```bash
cd ppsa           && flutter build apk --release --dart-define=API_BASE=https://<host>/api
cd ../transport-app && flutter build apk --release --dart-define=API_BASE=https://<host>/api
```

Then **delete the cleartext exception** in each app's
`android/app/src/main/res/xml/network_security_config.xml` — it exists only for
LAN testing over plain HTTP and has no reason to survive once the API is on TLS.

CI does not touch the apps. A sideloaded APK never auto-updates, so every mobile
fix means a new file for every tester.

## First admin

There is no seeded account. Create the first admin once, on the box, with real
credentials:

```bash
cd /srv/mjk/api
set -a; . .env; set +a
ADMIN_EMAIL=admin@yourdomain npx tsx prisma/seed.ts   # ADMIN_PASSWORD prompts or set inline
```

Everyone else self-registers in the app and the first admin approves them from
the Users page.

## Before real patient data goes on this box

The current setup is a single-box starter. Real records need:

- **RDS Postgres** in a private subnet with automated snapshots — right now the
  database lives on the instance and dies with it.
- **S3** for documents instead of the local disk, private with signed URLs.
- Backups and a restore you have actually tested.
- The security-group SSH rule narrowed, and a real domain on the certificate.

## Cost (ap-south-1, rough)

t3.small ~$15/mo + 30 GB gp3 ~$2.50/mo + Elastic IP (free while attached) ≈
**$18/mo**. Stopping the instance between demos cuts the compute part.
