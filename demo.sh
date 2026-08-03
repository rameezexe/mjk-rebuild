#!/usr/bin/env bash
#
# Start / stop / check the whole demo on this laptop.
#
#   ./demo.sh start     bring everything up and print the URLs
#   ./demo.sh status    what is running
#   ./demo.sh stop      shut it all down
#   ./demo.sh build     rebuild the panel + both apps after code changes
#   ./demo.sh reseed    reset the demo data back to its original state
#   ./demo.sh relocate <lat> <lng>
#                       move the demo sites to where you are, so a real phone's
#                       GPS lands on them (the laptop demo does not need this)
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

# Serve a directory of static files and wait for it to answer.
#
# `single` (-s) rewrites every path to index.html, which the Flutter apps need
# because their routing is entirely in Dart. The admin panel must NOT get it:
# the Next export writes a real index.html per route, and the blanket rewrite
# makes a direct link or a page refresh land on the dashboard instead.
serve_static() {
  local label=$1 dir=$2 port=$3 path=${4:-/} single=${5:-}
  if [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://localhost:$port$path")" == "200" ]]; then
    printf '  %-10s already running\n' "$label"
    return
  fi
  if [[ ! -d "$dir" ]]; then
    printf '  %-10s NOT BUILT — see ./demo.sh build\n' "$label"
    return
  fi
  ( nohup npx serve "$dir" -p "$port" $single > "$LOGS/$label.log" 2>&1 & )
  for _ in $(seq 40); do
    sleep 0.5
    [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://localhost:$port$path")" == "200" ]] \
      && { printf '  %-10s started\n' "$label"; return; }
  done
  printf '  %-10s FAILED — see %s/%s.log\n' "$label" "$LOGS" "$label"
}

case "${1:-start}" in
  start)
    echo "Starting…"
    start_postgres || exit 1
    start_api
    serve_static panel     admin-web/out              3100 /login/
    serve_static field     ppsa/build/web             3200 / -s
    serve_static transport transport-app/build/web    3300 / -s
    serve_static apps      demo-apk                   3400
    # Localhost-only helper that moves the demo sites to your real position.
    if [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:3401/)" != "200" ]]; then
      ( nohup node demo-apk/locate.js > "$LOGS/locate.log" 2>&1 & )
      sleep 1
    fi
    printf '  %-10s up\n' "locate"

    # Everything is built against localhost, so the demo does not care whether
    # there is wifi. Anything still pointing at a LAN address would break the
    # moment the laptop changes network, so say so.
    stale=$(grep -rhoE "http://192\.168\.[0-9.]+:3000/api" \
      admin-web/out/_next/static/chunks/*.js 2>/dev/null | head -1)
    [[ -n "$stale" ]] && {
      echo
      echo "  ⚠  The panel is built for $stale, not localhost. Rebuild:"
      echo "       cd admin-web && NEXT_PUBLIC_API_BASE=http://localhost:3000/api npx next build"
    }

    cat <<EOF

Ready — everything runs on this laptop, no network needed.

  Admin panel        http://localhost:3100
  MJK Field  (PPSA)  http://localhost:3200
  MJK Transport      http://localhost:3300

  Admin      priya.desai@demo.mjkngo.in
  Staff      sneha.iyer@demo.mjkngo.in     (sees Dadar only)
  Courier    ananya.mehta.courier@demo.mjkngo.in
  Password   MjkDemo2026!

  QR codes to scan   open demo-qr/index.html in a second window
                     (green = unused, starts a new run)

  For the GPS demo, set Chrome's location once, in the Transport tab:
    DevTools (⌥⌘I) > ⋮ > More tools > Sensors > Location > Other…
    19.030687, 72.855729   CARE POLYCLINIC, DADAR  (collection point)
    19.019677, 72.862041   AASTHA DIAGNOSTICS, DADAR  (the lab)

  On a real phone   join the same wifi, then open on the phone:
                      http://$(lan_ip):3400        (download + install the apps)

  Use YOUR location  open http://localhost:3401 and click the button once.
                     It puts a real collection point exactly where you are, and
                     leaves the rest 1-2 km away so the geofence still fails
                     when it should. Do this before the demo, not during.
EOF
    ;;

  status)
    "$PG_BIN/pg_isready" -h localhost -p 5432 >/dev/null 2>&1 \
      && echo "  postgres   up" || echo "  postgres   down"
    for s in "api:3000:/api/auth/me:401" "panel:3100:/login/:200" \
             "field:3200:/:200" "transport:3300:/:200" "apps:3400:/:200" \
             "locate:3401:/:200"; do
      IFS=: read -r label port path want <<< "$s"
      got=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://localhost:$port$path")
      [[ "$got" == "$want" ]] && printf '  %-10s up\n' "$label" || printf '  %-10s down\n' "$label"
    done
    ;;

  build)
    # Rebuild all three front-ends against localhost. Only needed after code
    # changes — the checked-in builds are already correct.
    export PATH="$PATH:$HOME/development/flutter/bin"
    ( cd admin-web && NEXT_PUBLIC_API_BASE=http://localhost:3000/api npx next build )
    ( cd api && npm run build )
    for app in ppsa transport-app; do
      ( cd "$app" && flutter build web --release \
          --dart-define=API_BASE=http://localhost:3000/api )
    done
    echo "Built. Run ./demo.sh stop && ./demo.sh start"
    ;;

  stop)
    pkill -f "node dist/src/main" 2>/dev/null && echo "  api        stopped"
    pkill -f "node_modules/.bin/serve" 2>/dev/null && echo "  web apps   stopped"
    pkill -f "demo-apk/locate.js" 2>/dev/null && echo "  locate     stopped"
    "$PG_BIN/pg_ctl" -D "$PGDATA" stop -m fast >/dev/null 2>&1 && echo "  postgres   stopped"
    ;;

  relocate)
    if [[ $# -lt 3 ]]; then
      echo "usage: ./demo.sh relocate <lat> <lng>" >&2
      echo "  Get the numbers from Google Maps: long-press your spot, copy the pair." >&2
      exit 1
    fi
    ( cd api && DATABASE_URL="$DB_URL" npx tsx prisma/relocate-demo.ts "$2" "$3" )
    ;;

  reseed)
    echo "This wipes mjk_demo and regenerates the demo data."
    read -r -p "Continue? [y/N] " a
    [[ "$a" == [yY] ]] || exit 0
    ( cd api && DEMO_SEED=1 DATABASE_URL="$DB_URL" STORAGE_DIR="$STORAGE" \
        npx tsx prisma/seed-demo.ts )
    ;;

  *)
    echo "usage: ./demo.sh [start|status|stop|build|reseed|relocate <lat> <lng>]" >&2
    exit 1
    ;;
esac
