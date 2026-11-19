#!/usr/bin/env bash
#
# Nightly database backup. Install at /usr/local/bin/mjk-backup.sh and run from
# root's crontab:
#
#   45 20 * * * /usr/local/bin/mjk-backup.sh >> /var/log/mjk-backup.log 2>&1
#
# The box clock is UTC, so 45 20 is 02:15 IST -- what is installed (OPS-2).
#
# Mirrors the pre-deploy backup in deploy.sh (same database, same bucket) but
# writes under backups/nightly/ so the two retention policies stay independent:
# a burst of deploys must not rotate away the nightly history, and vice versa.
#
# S3 access uses the EC2 instance role -- there are no keys on this box.
set -euo pipefail

# cron provides a near-empty PATH and the AWS CLI lives in /usr/local/bin, which
# is not on it. Setting PATH here is what keeps this working at 02:15.
PATH=/usr/local/bin:/usr/bin:/bin

BK_DIR=/srv/mjk/backups
BUCKET=s3://mjk-transport-doc/backups/nightly
TS="$(date +%Y%m%d-%H%M%S)"
DUMP="$BK_DIR/nightly-$TS.dump"

mkdir -p "$BK_DIR"

# Dump to a temp file and promote it only once it is non-empty. `pg_dump > file`
# still leaves a truncated file if the dump dies midway, and that broken file
# would become both the newest local copy and the one uploaded -- while the
# retention sweep below rotated the good dumps out. Verify before promoting.
TMP="$DUMP.part"
sudo -u postgres pg_dump -Fc mjk > "$TMP"
if [ ! -s "$TMP" ]; then
  echo "$(date -Is) FAIL: pg_dump produced an empty file" >&2
  rm -f "$TMP"
  exit 1
fi
mv "$TMP" "$DUMP"
echo "$(date -Is) dumped $(du -h "$DUMP" | cut -f1) -> $DUMP"

aws s3 cp "$DUMP" "$BUCKET/mjk-$TS.dump" --only-show-errors
echo "$(date -Is) uploaded -> $BUCKET/mjk-$TS.dump"

# Keep the 7 most recent local dumps; S3 holds the long tail and the bucket is
# versioned. The glob is deliberately nightly-* so this can never touch the
# predeploy-*.dump files that deploy.sh relies on for rollback.
ls -1t "$BK_DIR"/nightly-*.dump 2>/dev/null | tail -n +8 | xargs -r rm -f
