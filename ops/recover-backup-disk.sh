#!/usr/bin/env bash
set -euo pipefail
# Failed 2026-11-30 nightly archive exhausted the root volume. Keep its DB
# dump and both completed snapshots; remove only this unfinished tarball.
exec 9>/run/lock/reestr-backup.lock
flock -n 9
failed=/opt/reestr/backups/20261130T023125Z
[[ -d "$failed" && ! -L "$failed" && ! -e "$failed/manifest.json" ]]
for stamp in 20261129T023343Z 20261129T102809Z; do
  snapshot="/opt/reestr/backups/$stamp"
  test -s "$snapshot/manifest.json"
  test -s "$snapshot/storage.tar.gz"
  pg_restore --list "$snapshot/postgres.dump" >/dev/null
done
if [[ -f "$failed/storage.tar.gz" && ! -L "$failed/storage.tar.gz" ]]; then
  stat -c 'Removing unfinished backup archive only: %n (%s bytes)' "$failed/storage.tar.gz"
  rm -- "$failed/storage.tar.gz"
fi
df -h /
systemctl restart reestr-backend
for attempt in {1..20}; do
  if curl --fail --silent http://127.0.0.1:3000/api/v1/health; then exit 0; fi
  sleep 2
done
systemctl --no-pager --full status reestr-backend
exit 1
