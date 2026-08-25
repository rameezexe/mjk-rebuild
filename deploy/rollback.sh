#!/usr/bin/env bash
#
# Roll the CODE back to the previous release (the api.prev/web.prev snapshot the
# last deploy took). Run from the repo root:
#
#   HOST=52-66-64-79.nip.io SSH_TARGET=ubuntu@i-01aac00fb9b0091de SSH_KEY=~/.ssh/mjk-demo.pem deploy/rollback.sh
#   (SSH/rsync tunnel through AWS SSM via the "Host i-*" block in ~/.ssh/config.)
#
# This restores code only. It does NOT touch the database -- rolling back a
# patient DB is a deliberate, manual pg_restore of the pre-deploy dump (the last
# deploy printed its path; dumps are in /srv/mjk/backups and s3://.../backups/).
#
# --code-only is passed by deploy.sh's auto-rollback; it just skips the prompt.
set -euo pipefail

: "${HOST:?Set HOST}"
: "${SSH_TARGET:?Set SSH_TARGET}"
SSH_KEY="${SSH_KEY:-}"
APP_DIR=/srv/mjk

SSH_OPTS=()
[[ -n "$SSH_KEY" ]] && SSH_OPTS=(-i "$SSH_KEY")
ssh_run() { ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "$@"; }

if [ "${1:-}" != "--code-only" ]; then
  read -r -p "Roll CODE back to the previous release on $HOST? (DB is untouched) [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }
fi

echo "==> Rolling back code on the box"
ssh_run "APP_DIR='$APP_DIR' bash -se" <<'REMOTE'
set -euo pipefail
if [ ! -d "$APP_DIR/api.prev" ] || [ ! -d "$APP_DIR/web.prev" ]; then
  echo "!! No previous-release snapshot found (api.prev/web.prev). Cannot roll back." >&2
  exit 1
fi
echo "  - restoring api.prev -> api and web.prev -> web (snapshot from $(cat "$APP_DIR/.last-snapshot" 2>/dev/null || echo '?'))"
rsync -a --delete --exclude='node_modules' --exclude='.env' "$APP_DIR/api.prev/" "$APP_DIR/api/"
rsync -a --delete "$APP_DIR/web.prev/" "$APP_DIR/web/"
cd "$APP_DIR/api"
npm install --omit=dev --no-audit --no-fund
cd "$APP_DIR"
pm2 startOrReload ecosystem.config.js --update-env
pm2 save
echo "  - code rolled back + reloaded"
REMOTE

echo "==> Verifying"
web=$(curl -sS -o /dev/null -w '%{http_code}' "https://$HOST/")
api=$(curl -sS -o /dev/null -w '%{http_code}' "https://$HOST/api/auth/me")
echo "    web=$web (want 200)   api/auth/me=$api (want 401)"
[ "$web" = "200" ] && [ "$api" = "401" ] \
  && echo "==> Rollback OK: https://$HOST" \
  || echo "!! Still unhealthy after rollback -- investigate (pm2 logs mjk-api)."
