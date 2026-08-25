#!/usr/bin/env bash
#
# One-time provisioning for the MJK demo server.
# Target: fresh Ubuntu 24.04 EC2 instance with an Elastic IP attached.
#
#   scp -r deploy ubuntu@<ip>:~ && ssh ubuntu@<ip> 'sudo bash deploy/provision.sh'
#
# Idempotent: safe to re-run.
set -euo pipefail

# Deploys arrive over SSH as `ubuntu`, and PM2 runs under the same account, so
# that is who owns the tree. A separate service user would only be worth it if
# deploys came in some other way.
APP_USER=ubuntu
APP_DIR=/srv/mjk
DB_NAME=mjk
DB_USER=mjk

# No domain yet, so the host is derived from the Elastic IP via nip.io, which
# resolves <dashed-ip>.nip.io -> that IP. That gives us a real hostname, which is
# what Let's Encrypt needs to issue a certificate — without it there is no HTTPS,
# and without HTTPS the mobile apps would be sending credentials in the clear.
PUBLIC_IP="$(curl -fsS --max-time 5 http://169.254.169.254/latest/meta-data/public-ipv4 || true)"
if [[ -z "$PUBLIC_IP" ]]; then
  echo "Could not read the instance public IP. Set PUBLIC_IP=... and re-run." >&2
  exit 1
fi
HOST="${HOST:-${PUBLIC_IP//./-}.nip.io}"
echo "Provisioning for https://${HOST}"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
  curl ca-certificates gnupg git nginx postgresql postgresql-contrib \
  certbot python3-certbot-nginx ufw unattended-upgrades

# Node 22 LTS
if ! command -v node >/dev/null || [[ "$(node -v)" != v22* ]]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y -qq nodejs
fi
# Pin npm to the same major used to write the lockfile. Node 22 ships npm 10,
# which reads an npm 11 lockfile differently and fails `npm ci` on optional
# native deps that npm 11 omits from the tree.
npm install -g npm@11 pm2@latest >/dev/null

mkdir -p "$APP_DIR"/{api,web,storage,logs,downloads}
chown -R "$APP_USER:$APP_USER" "$APP_DIR"

# ------------------------------------------------------------------ Postgres
# The demo runs Postgres on the box: the data is seeded and disposable, so RDS
# would be paying for durability we do not need yet. Move to RDS before any real
# patient data lands here.
DB_PASS_FILE=/root/.mjk-db-pass
if [[ ! -f "$DB_PASS_FILE" ]]; then
  openssl rand -base64 30 | tr -d '\n/+=' > "$DB_PASS_FILE"
  chmod 600 "$DB_PASS_FILE"
fi
DB_PASS="$(cat "$DB_PASS_FILE")"

sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$DB_USER'" | grep -q 1 || \
  sudo -u postgres psql -c "CREATE ROLE $DB_USER LOGIN PASSWORD '$DB_PASS'"
sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" | grep -q 1 || \
  sudo -u postgres psql -c "CREATE DATABASE $DB_NAME OWNER $DB_USER"

# ----------------------------------------------------------------- app env
ENV_FILE="$APP_DIR/api/.env"
if [[ ! -f "$ENV_FILE" ]]; then
  cat > "$ENV_FILE" <<EOF
DATABASE_URL="postgresql://$DB_USER:$DB_PASS@localhost:5432/$DB_NAME"
JWT_SECRET=$(openssl rand -hex 32)
JWT_EXPIRES_IN=30d
STORAGE_DIR=$APP_DIR/storage
PUBLIC_URL=https://$HOST
WEB_URL=https://$HOST
PORT=3000
NODE_ENV=production

# Storage: set to 's3' and fill in credentials after running setup-s3.sh
STORAGE_DRIVER=local
AWS_REGION=ap-south-1
S3_BUCKET=mjk-transport-doc
# AWS_ACCESS_KEY_ID=
# AWS_SECRET_ACCESS_KEY=

# Email OTP (leave blank to print codes to the API log instead)
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
# SMTP_USER=
# SMTP_PASS=
# SMTP_FROM=
EOF
  chown "$APP_USER:$APP_USER" "$ENV_FILE"
  chmod 600 "$ENV_FILE"
fi

# -------------------------------------------------------------------- nginx
sed "s/__HOST__/$HOST/g" "$(dirname "$0")/nginx.conf" > /etc/nginx/sites-available/mjk
ln -sf /etc/nginx/sites-available/mjk /etc/nginx/sites-enabled/mjk
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl reload nginx

# ------------------------------------------------------------------ firewall
ufw allow OpenSSH
ufw allow 'Nginx Full'
ufw --force enable

# ----------------------------------------------------------------------- TLS
# nip.io is a public wildcard resolver, so the HTTP-01 challenge works with no
# DNS setup at all. Swap to the real domain later with a second certbot run.
certbot --nginx -n --agree-tos --redirect \
  -m "${CERTBOT_EMAIL:-admin@example.com}" -d "$HOST" || {
    echo "certbot failed — the site is still up on HTTP. Fix DNS/ports and re-run." >&2
  }

systemctl enable --now nginx postgresql

echo
echo "Provisioned. Host: https://$HOST"
echo "Next: run deploy/deploy.sh from your laptop (or let GitHub Actions do it)."
