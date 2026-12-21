#!/usr/bin/env bash
set -euo pipefail
umask 077
exec 9>"${BACKUP_LOCK_FILE:-/run/lock/reestr-backup.lock}"
flock -n 9 || { echo "Backup already in progress" >&2; exit 1; }

APP_DIR="${APP_DIR:-/opt/reestr/app}"
BACKUP_DIR="${BACKUP_DIR:-/opt/reestr/backups}"
ENV_FILE="${ENV_FILE:-$APP_DIR/backend/.env}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
BACKUP_SCOPE="${BACKUP_SCOPE:-full}"
[[ "$BACKUP_SCOPE" == full || "$BACKUP_SCOPE" == database ]] || exit 1

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing env file: $ENV_FILE" >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
install -d -m 0700 "$BACKUP_DIR"
target="$BACKUP_DIR/$timestamp"
mkdir -p "$target"

if ! pg_dump "${DATABASE_URL%%\?*}" --format=custom --no-owner --no-acl --file "$target/postgres.dump"; then
  # A database-only deployment checkpoint must include tables owned by other roles.
  [[ "$BACKUP_SCOPE" == database && "$EUID" == 0 ]] || exit 1
  export DATABASE_URL
  read -r dbport dbname < <(python3 - <<'PYDB'
import os,re,urllib.parse
u=urllib.parse.urlsplit(os.environ['DATABASE_URL'])
name=urllib.parse.unquote(u.path[1:])
if u.hostname in ('localhost','127.0.0.1') and re.fullmatch('[A-Za-z0-9_]+',name):
    print(u.port or 5432,name)
PYDB
  )
  (cd / && runuser -u postgres -- pg_dump -h /var/run/postgresql -p "$dbport" -Fc --no-owner --no-acl -d "$dbname") > "$target/postgres.dump"
fi
pg_restore --list "$target/postgres.dump" >/dev/null

storage_root="${LOCAL_STORAGE_PATH:-/opt/reestr/storage}"
# A third full archive must not consume the application's operating reserve.
# Keep both completed snapshots; fail before tar if another one cannot fit.
if [[ "$BACKUP_SCOPE" == full ]]; then
  storage_bytes=0
  if [[ -d "$storage_root" ]]; then storage_bytes="$(du -sb "$storage_root" | cut -f1)"; fi
  available_bytes="$(df -PB1 "$BACKUP_DIR" | awk 'NR==2 {print $4}')"
  headroom_bytes="${BACKUP_HEADROOM_BYTES:-2147483648}"
  [[ "$headroom_bytes" =~ ^[0-9]+$ ]]
  required_bytes=$((storage_bytes + headroom_bytes + storage_bytes / 100 + 1048576))
  if (( available_bytes < required_bytes )); then
    echo "Insufficient backup space: available=$available_bytes required=$required_bytes; completed snapshots preserved" >&2
    exit 1
  fi
fi
file_list=''
cleanup_backup() {
  local status=$?
  if [[ -n "$file_list" ]]; then rm -f -- "$file_list"; fi
  if [[ "$BACKUP_SCOPE" == full && ! -f "$target/manifest.json" ]]; then
    rm -f -- "$target/storage.tar.gz"
  fi
  return "$status"
}
trap cleanup_backup EXIT
if [[ "$BACKUP_SCOPE" == database ]]; then
  : # Policy/session operations change PostgreSQL only; existing full backups remain intact.
elif [[ -d "$storage_root" ]]; then
  # Freeze the entry list after pg_dump. New uploads are not referenced by that
  # database snapshot. Avoid recursive directory reads while uploads add files,
  # but still fail if a listed object disappears, cannot be read or changes.
  file_list="$(mktemp "$target/.storage-files.XXXXXX")"
  (cd "$storage_root" && find . -print0) > "$file_list"
  tar -C "$storage_root" --no-recursion --null --verbatim-files-from \
    --files-from "$file_list" -czf "$target/storage.tar.gz"
  rm -f "$file_list"
else
  tar -czf "$target/storage.tar.gz" --files-from /dev/null
fi

cat > "$target/manifest.json" <<JSON
{
  "createdAt": "$timestamp",
  "appDir": "$APP_DIR",
  "database": "postgres",
  "scope": "$BACKUP_SCOPE",
  "storageRoot": "$storage_root",
  "retentionDays": $RETENTION_DAYS
}
JSON

if [[ "$BACKUP_SCOPE" == full ]]; then
  python3 "$APP_DIR/ops/prune-backups.py" "$BACKUP_DIR"
fi
echo "Backup completed: $target"
