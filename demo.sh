#!/usr/bin/env bash
#
# Start / stop / check the whole demo on this laptop.
#
#   ./demo.sh start     bring everything up and print the URLs
#   ./demo.sh status    what is running
#   ./demo.sh stop      shut it all down
#   ./demo.sh reseed    reset the demo data back to its original state
#
# Uses the mjk_demo database (generated fake data). Never touches mjk_migrate,
# which holds the real migrated patient records.
set -uo pipefail
cd "$(dirname "$0")"

PG_BIN=/opt/homebrew/opt/postgresql@16/bin
PGDATA=/opt/homebrew/var/postgresql@16
DB_URL="postgresql://rameez@localhost:5432/mjk_demo"
STORAGE=./storage-demo
LOGS=/tmp/mjk-demo
mkdir -p "$LOGS"

lan_ip() { ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null; }

start_postgres() {
  if "$PG_BIN/pg_isready" -q -h localhost -p 5432; then
    echo "  postgres   already running"
    return
  fi
  # A crash or hard reboot leaves a postmaster.pid whose PID now belongs to some
  # other process, and Postgres refuses to start until it is gone.
  if [[ -f "$PGDATA/postmaster.pid" ]]; then
    pid=$(head -1 "$PGDATA/postmaster.pid")
    if ! ps -p "$pid" -o command= 2>/dev/null | grep -q postgres; then
      echo "  postgres   clearing stale lock (pid $pid is not postgres)"
      mv "$PGDATA/postmaster.pid" "$LOGS/postmaster.pid.stale"
    fi
  fi
  "$PG_BIN/pg_ctl" -D "$PGDATA" -l "$LOGS/postgres.log" -w start >/dev/null 2>&1 \
    && echo "  postgres   started" || { echo "  postgres   FAILED — see $LOGS/postgres.log"; return 1; }
}

start_api() {
  if curl -fsS -o /dev/null --max-time 2 "http://localhost:3000/api/auth/me" 2>/dev/null \
     || [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3000/api/auth/me)" == "401" ]]; then
    echo "  api        already running"
    return
  fi
  ( cd api && DATABASE_URL="$DB_URL" STORAGE_DIR="$STORAGE" \
      nohup node dist/src/main.js > "$LOGS/api.log" 2>&1 & )
  for _ in $(seq 20); do
    sleep 0.5
    [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3000/api/auth/me)" == "401" ]] \
      && { echo "  api        started"; return; }
  done
  echo "  api        FAILED — see $LOGS/api.log"
}

start_web() {
  if [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3100/login/)" == "200" ]]; then
    echo "  panel      already running"
    return
  fi
  ( cd admin-web && nohup npx serve out -p 3100 -s > "$LOGS/web.log" 2>&1 & )
  for _ in $(seq 30); do
    sleep 0.5
    [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3100/login/)" == "200" ]] \
      && { echo "  panel      started"; return; }
  done
  echo "  panel      FAILED — see $LOGS/web.log"
}

case "${1:-start}" in
  start)
    echo "Starting…"
    start_postgres || exit 1
    start_api
    start_web

    ip=$(lan_ip)
    # The panel is built with the API URL baked in, so if the laptop moved to a
    # different network the build is pointing somewhere that no longer exists.
    baked=$(grep -rho "http://[0-9.]*:3000/api" admin-web/out/_next/static/chunks/*.js 2>/dev/null | head -1)
    if [[ -n "$ip" && "$baked" != "http://$ip:3000/api" ]]; then
      echo
      echo "  ⚠  The panel was built for ${baked:-<unknown>} but this laptop is now $ip."
      echo "     Rebuild before demoing:"
      echo "       cd admin-web && NEXT_PUBLIC_API_BASE=\"http://$ip:3000/api\" npx next build"
      echo "     The phone apps also point at the old address and need rebuilding."
    fi

    cat <<EOF

Ready.

  On this laptop     http://localhost:3100
  From a phone       http://$ip:3100        (same wifi)

  Admin      priya.desai@demo.mjkngo.in
  Staff      sneha.iyer@demo.mjkngo.in     (sees one ward only)
  Courier    ananya.mehta.courier@demo.mjkngo.in
  Password   MjkDemo2026!

  Phone apps: ~/Downloads/MJK-Field.apk and MJK-Transport.apk
EOF
    ;;

  status)
    "$PG_BIN/pg_isready" -h localhost -p 5432 >/dev/null 2>&1 \
      && echo "  postgres   up" || echo "  postgres   down"
    echo "  api        $(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3000/api/auth/me | grep -q 401 && echo up || echo down)"
    echo "  panel      $(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3100/login/ | grep -q 200 && echo up || echo down)"
    ;;

  stop)
    pkill -f "node dist/src/main" 2>/dev/null && echo "  api        stopped"
    pkill -f "serve out" 2>/dev/null && echo "  panel      stopped"
    "$PG_BIN/pg_ctl" -D "$PGDATA" stop -m fast >/dev/null 2>&1 && echo "  postgres   stopped"
    ;;

  reseed)
    echo "This wipes mjk_demo and regenerates the demo data."
    read -r -p "Continue? [y/N] " a
    [[ "$a" == [yY] ]] || exit 0
    ( cd api && DEMO_SEED=1 DATABASE_URL="$DB_URL" STORAGE_DIR="$STORAGE" \
        npx tsx prisma/seed-demo.ts )
    ;;

  *)
    echo "usage: ./demo.sh [start|status|stop|reseed]" >&2
    exit 1
    ;;
esac
