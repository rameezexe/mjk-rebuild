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
SEED="${SEED:-0}"          # SEED=1 to load master geography/labs (idempotent, safe to re-run)
SSH_KEY="${SSH_KEY:-}"     # optional identity file, e.g. ~/.ssh/mjk-demo.pem
APP_DIR=/srv/mjk

# One place to define how we reach the box, so rsync and ssh cannot disagree
# about which key to use.
SSH_OPTS=()
[[ -n "$SSH_KEY" ]] && SSH_OPTS=(-i "$SSH_KEY")
ssh_run() { ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "$@"; }
RSH="ssh ${SSH_OPTS[*]}"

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
rsync -az -e "$RSH" --delete api/dist api/package.json api/package-lock.json \
  api/prisma.config.ts api/prisma api/generated "$SSH_TARGET:$APP_DIR/api/"
rsync -az -e "$RSH" --delete admin-web/out/ "$SSH_TARGET:$APP_DIR/web/"
rsync -az -e "$RSH" deploy/ecosystem.config.js "$SSH_TARGET:$APP_DIR/"

echo "==> Restarting"
ssh_run bash -se <<EOF
set -euo pipefail
cd $APP_DIR/api
# NOTE: this heredoc is unquoted so \$HOST and friends expand locally — never
# put backticks in here, they run on the laptop and their output lands in the
# middle of the remote script.
# install, not ci: the lockfile is written on macOS/arm64 and omits optional
# native deps that only exist on linux/x64 (@emnapi/*), which makes a strict ci
# refuse the tree. install starts from the same lockfile and fills in the rest.
npm install --omit=dev --no-audit --no-fund
# dotenv is a dev dependency, so prisma.config.ts cannot read .env on the
# server. Export it here instead — prisma migrate needs DATABASE_URL.
set -a; . /srv/mjk/api/.env; set +a
npx prisma migrate deploy
if [ "$SEED" = "1" ]; then
  echo "Seeding master geography and labs (idempotent)"
  npx tsx prisma/seed-programme.ts
fi
cd $APP_DIR
pm2 startOrReload ecosystem.config.js --update-env
pm2 save
EOF

echo "==> Done: https://$HOST"
