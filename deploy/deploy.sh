#!/usr/bin/env bash
#
# One-command deploy with built-in safety net. Run from the repo root:
#
#   HOST=52-66-64-79.nip.io SSH_TARGET=ubuntu@i-01aac00fb9b0091de SSH_KEY=~/.ssh/mjk-demo.pem deploy/deploy.sh
#
# SSH/rsync reach the box through AWS SSM (see the "Host i-* mi-*" block in
# ~/.ssh/config) so no inbound port 22 is required. HOST stays the public nip.io
# name (used only for the end-to-end smoke test over HTTPS).
#
# Stages: BUILD (laptop) -> BACKUP db (box: local + S3) -> SNAPSHOT current
# release -> ship -> REHEARSE migrations on a throwaway mjk_uat (only if any are
# pending) -> migrate + reload -> SMOKE test. If the smoke test fails the CODE is
# auto-rolled-back to the snapshot; the DB is NOT auto-restored (see below).
#
# DB SAFETY: a failed deploy that already ran a migration leaves the schema
# changed. Code rollback alone may not fix that -- restore the pre-deploy dump
# manually (path is printed on failure). We never auto-restore patient data.
set -euo pipefail

: "${HOST:?Set HOST, e.g. 52-66-64-79.nip.io}"
: "${SSH_TARGET:?Set SSH_TARGET, e.g. ubuntu@52.66.64.79}"
SEED="${SEED:-0}"          # SEED=1 to load master geography/labs (idempotent)
SSH_KEY="${SSH_KEY:-}"     # optional identity file, e.g. ~/.ssh/mjk-demo.pem
APP_DIR=/srv/mjk
TS="$(date +%Y%m%d-%H%M%S)"

SSH_OPTS=()
[[ -n "$SSH_KEY" ]] && SSH_OPTS=(-i "$SSH_KEY")
ssh_run() { ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "$@"; }
RSH="ssh ${SSH_OPTS[*]}"

# ----------------------------------------------------------------------------
echo "==> [1/6] Building API + admin panel (laptop)"
# Regenerate the Prisma client before building. api/generated/ is gitignored and
# shipped as-is below, so without this it is whatever was last generated on this
# laptop -- after a Prisma upgrade, a client that no longer matches the runtime.
pushd api >/dev/null; npm ci; npx prisma generate; npm run build; popd >/dev/null
pushd admin-web >/dev/null; npm ci; NEXT_PUBLIC_API_BASE="https://$HOST/api" npx next build; popd >/dev/null

# ----------------------------------------------------------------------------
echo "==> [2/6] Backup DB + snapshot current release (box)"
# Quoted heredoc: nothing expands locally. We inject TS via the command prefix.
ssh_run "TS='$TS' APP_DIR='$APP_DIR' bash -se" <<'REMOTE'
set -euo pipefail
BK_DIR="$APP_DIR/backups"
mkdir -p "$BK_DIR"
DUMP="$BK_DIR/predeploy-$TS.dump"
echo "  - pg_dump -> $DUMP"
sudo -u postgres pg_dump -Fc mjk > "$DUMP"
echo "  - upload -> s3://mjk-transport-doc/backups/predeploy/mjk-$TS.dump"
aws s3 cp "$DUMP" "s3://mjk-transport-doc/backups/predeploy/mjk-$TS.dump" --only-show-errors
# Snapshot the current build artifacts (NOT node_modules, NOT .env) so a code
# rollback is a fast rsync-back. Record which dump pairs with this snapshot.
if [ -d "$APP_DIR/api" ]; then
  rsync -a --delete --exclude='node_modules' --exclude='.env' "$APP_DIR/api/" "$APP_DIR/api.prev/"
  rsync -a --delete "$APP_DIR/web/" "$APP_DIR/web.prev/"
  echo "$TS" > "$APP_DIR/.last-snapshot"
fi
# Retention: keep the 7 most recent local dumps (S3 keeps the rest; bucket is versioned).
ls -1t "$BK_DIR"/predeploy-*.dump 2>/dev/null | tail -n +8 | xargs -r rm -f
echo "  - backup + snapshot done"
REMOTE

# ----------------------------------------------------------------------------
echo "==> [3/6] Shipping build artifacts (box)"
# --delete prunes stale files; storage/ and .env live outside these paths.
rsync -az -e "$RSH" --delete api/dist api/package.json api/package-lock.json \
  api/prisma.config.ts api/prisma api/generated "$SSH_TARGET:$APP_DIR/api/"
rsync -az -e "$RSH" --delete admin-web/out/ "$SSH_TARGET:$APP_DIR/web/"
rsync -az -e "$RSH" deploy/ecosystem.config.js "$SSH_TARGET:$APP_DIR/"

# ----------------------------------------------------------------------------
echo "==> [4/6] Install, rehearse migrations, migrate, reload (box)"
ssh_run "SEED='$SEED' APP_DIR='$APP_DIR' bash -se" <<'REMOTE'
set -euo pipefail
cd "$APP_DIR/api"
# install, not ci: the lockfile is written on macOS/arm64 and omits linux-only
# optional native deps (@emnapi/*); a strict ci refuses the tree.
npm install --omit=dev --no-audit --no-fund
# dotenv is a dev dep, so prisma.config.ts can't read .env on the server.
set -a; . "$APP_DIR/api/.env"; set +a

# --- Migration rehearsal: only if there are pending migrations ---------------
STATUS="$(npx prisma migrate status 2>&1 || true)"
if echo "$STATUS" | grep -qiE 'have not yet been applied|pending'; then
  echo "  - pending migrations detected -> rehearsing on mjk_uat"
  DUMP="$(ls -1t "$APP_DIR"/backups/predeploy-*.dump | head -1)"
  sudo -u postgres dropdb --if-exists mjk_uat
  sudo -u postgres createdb -O mjk mjk_uat
  # Benign restore warnings (extension comments) are fine; migrate is the gate.
  sudo -u postgres pg_restore -d mjk_uat "$DUMP" >/dev/null 2>&1 || true
  UAT_URL="$(printf '%s' "$DATABASE_URL" | sed -E 's#/mjk(\?|$)#/mjk_uat\1#')"
  if ! DATABASE_URL="$UAT_URL" npx prisma migrate deploy; then
    echo "  !! REHEARSAL FAILED -- migrations do NOT apply cleanly."
    echo "  !! Prod DB was NOT touched. Aborting deploy."
    sudo -u postgres dropdb --if-exists mjk_uat
    exit 1
  fi
  sudo -u postgres dropdb --if-exists mjk_uat
  echo "  - rehearsal passed"
else
  echo "  - no pending migrations; skipping rehearsal"
fi

# --- Real migration + reload -------------------------------------------------
npx prisma migrate deploy
if [ "$SEED" = "1" ]; then
  echo "  - seeding master geography and labs (idempotent)"
  npx tsx prisma/seed-programme.ts
fi
cd "$APP_DIR"
pm2 startOrReload ecosystem.config.js --update-env
pm2 save
echo "  - deployed + reloaded"
REMOTE

# ----------------------------------------------------------------------------
echo "==> [5/6] Smoke test (end-to-end via public URL)"
web=$(curl -sS -o /dev/null -w '%{http_code}' "https://$HOST/")
api=$(curl -sS -o /dev/null -w '%{http_code}' "https://$HOST/api/auth/me")
login=$(curl -sS -o /dev/null -w '%{http_code}' "https://$HOST/login/")
echo "    web=$web (want 200)   api/auth/me=$api (want 401)   login=$login (want 200)"

if [ "$web" = "200" ] && [ "$api" = "401" ] && [ "$login" = "200" ]; then
  echo "==> [6/6] Smoke test PASSED. Deploy complete: https://$HOST"
else
  echo "==> [6/6] SMOKE TEST FAILED -- auto-rolling back code to previous release"
  SSH_KEY="$SSH_KEY" HOST="$HOST" SSH_TARGET="$SSH_TARGET" bash "$(dirname "$0")/rollback.sh" --code-only || true
  echo ""
  echo "!! Code was rolled back. If this deploy RAN A MIGRATION, the DB schema is"
  echo "!! already changed and may need a manual restore of the pre-deploy dump:"
  echo "!!   on box: ls -t $APP_DIR/backups/predeploy-*.dump | head -1"
  echo "!!   restore: sudo -u postgres pg_restore -d mjk --clean --if-exists <dump>"
  echo "!!   (also in S3: s3://mjk-transport-doc/backups/predeploy/)"
  exit 1
fi
