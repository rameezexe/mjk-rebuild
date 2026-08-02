#!/usr/bin/env bash
#
# Build locally, ship, restart. Run from the repo root:
#
#   HOST=13-234-56-78.nip.io SSH_TARGET=ubuntu@13.234.56.78 deploy/deploy.sh
#
# The same script is what CI runs, so a manual deploy and an automated one are
# never two different code paths.
set -euo pipefail

: "${HOST:?Set HOST, e.g. 13-234-56-78.nip.io}"
: "${SSH_TARGET:?Set SSH_TARGET, e.g. ubuntu@13.234.56.78}"
SEED="${SEED:-0}"          # SEED=1 to (re)load demo data — this WIPES the database
APP_DIR=/srv/mjk

echo "==> Building API"
pushd api >/dev/null
npm ci
npm run build
popd >/dev/null

echo "==> Building admin panel"
pushd admin-web >/dev/null
npm ci
NEXT_PUBLIC_API_BASE="https://$HOST/api" npx next build
popd >/dev/null

echo "==> Shipping"
# --delete keeps the server from accumulating files that no longer exist in the
# build; storage/ and .env live outside these paths and are never touched.
rsync -az --delete api/dist api/package.json api/package-lock.json \
  api/prisma api/generated "$SSH_TARGET:$APP_DIR/api/"
rsync -az --delete admin-web/out/ "$SSH_TARGET:$APP_DIR/web/"
rsync -az deploy/ecosystem.config.js "$SSH_TARGET:$APP_DIR/"

echo "==> Restarting"
ssh "$SSH_TARGET" bash -se <<EOF
set -euo pipefail
cd $APP_DIR/api
npm ci --omit=dev
npx prisma migrate deploy
if [ "$SEED" = "1" ]; then
  echo "Seeding demo data (this wipes the database)"
  DEMO_SEED=1 npx tsx prisma/seed-demo.ts
fi
cd $APP_DIR
pm2 startOrReload ecosystem.config.js --update-env
pm2 save
EOF

echo "==> Done: https://$HOST"
