#!/usr/bin/env bash
# Narrow release only: four draft upload files + versioned web build.
set -euo pipefail
umask 077
staged="${1:?}"; oldb="${2:?}"; oldw="${3:?}"; newb="${4:?}"; neww="${5:?}"
[[ "$staged" =~ ^/tmp/reestr-photo-release\.[A-Za-z0-9]+$ && -d "$staged" ]]
for sha in "$oldb" "$oldw" "$newb" "$neww"; do [[ "$sha" =~ ^[a-f0-9]{40}$ ]]; done
app=/opt/reestr/app
web="$app/build/web"
backuproot=/opt/reestr/backups
[[ -d "$web" && ! -L "$web" && -d "$backuproot" && ! -L "$backuproot" ]]
exec 8>/run/lock/reestr-photo-release.lock
flock -n 8 || { echo RELEASE_LOCK_BUSY; exit 1; }
files=(
 backend/src/inspections/inspection-drafts.service.ts
 backend/dist/src/inspections/inspection-drafts.service.js
 backend/dist/src/inspections/inspection-drafts.service.js.map
 backend/dist/src/inspections/inspection-drafts.service.d.ts
)
for rel in "${files[@]}"; do [[ -f "$app/$rel" && ! -L "$app/$rel" && -s "$staged/$rel" && ! -L "$staged/$rel" ]] || { echo "EXPECTED_CODE_PATH_MISSING $rel"; exit 1; }; done
[[ -f "$app/VERSION" && ! -L "$app/VERSION" ]]
# Verify every payload byte, source baseline and lock/schema compatibility.
(cd "$staged" && sha256sum -c payload.sha256 >/dev/null)
(cd "$app" && sha256sum -c "$staged/backend-inputs.sha256" >/dev/null) || { echo BASELINE_INPUT_MISMATCH; exit 1; }
node --check "$staged/backend/dist/src/inspections/inspection-drafts.service.js" >/dev/null
gate(){ echo "IDLE_GATE_CHECK=$1"; python3 -I -B "$staged/strict-idle-gate.py" "$oldb" "$oldw"; }
gate before-backup

# Existing safe database-only backup path: no filesystem media traversal, no
# purge/prune and no database restore on working instance.
if ! APP_DIR="$app" BACKUP_SCOPE=database bash "$staged/backup.sh" > "$staged/backup.log" 2> "$staged/backup.err"; then
 echo DATABASE_BACKUP_FAILED; exit 1
fi
dbbackup="$(sed -n 's/^Backup completed: //p' "$staged/backup.log")"
[[ "$dbbackup" =~ ^/opt/reestr/backups/[0-9]{8}T[0-9]{6}Z$ && -s "$dbbackup/postgres.dump" ]]
python3 - "$dbbackup/manifest.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r['scope']=='database' and r['appDir']=='/opt/reestr/app'
PY
# Decode full dump to /dev/null; not just validate its table-of-contents. No
# actual database restore or extraction of private records to the runner.
pg_restore --list "$dbbackup/postgres.dump" >/dev/null 2>"$staged/verify-db.err"
pg_restore --file=/dev/null "$dbbackup/postgres.dump" >/dev/null 2>"$staged/verify-db.err"
(cd "$dbbackup" && sha256sum postgres.dump > postgres.dump.sha256 && sha256sum -c postgres.dump.sha256 >/dev/null)
echo "DATABASE_CHECKPOINT_VERIFIED $(basename "$dbbackup")"

rb="$backuproot/photo-release-$(date -u +%Y%m%dT%H%M%SZ)-${newb:0:12}"
[[ ! -e "$rb" ]]; mkdir -m700 "$rb"
tar -czf "$rb/backend.tar.gz" -C "$app" VERSION "${files[@]}"
gzip -t "$rb/backend.tar.gz"
tar -dzf "$rb/backend.tar.gz" -C "$app" >/dev/null
(cd "$rb" && sha256sum backend.tar.gz > backend.tar.gz.sha256 && sha256sum -c backend.tar.gz.sha256 >/dev/null)
# Stage a copy of existing web directory, preserving all old versioned assets
# and native download files; after the atomic exchange the exact old directory
# remains in this private backup location, rather than being removed.
cp -a --reflink=auto "$web" "$rb/web-swap"
swap="$rb/web-swap"
[[ "$(stat -c %d "$web")" == "$(stat -c %d "$swap")" ]]
# Pin critical old frontend bytes before staging and compare the exact previous
# directory against this manifest after exchange.
old_manifest="$rb/old-web.sha256"
(cd "$web" && find . -type f -print0 | sort -z | xargs -0 sha256sum > "$old_manifest")
# No native APK is rebuilt or replaced; keep download directory unchanged.
rsync -a --chmod=D755,F644 --delay-updates --exclude=/downloads "$staged/web/" "$swap/"
[[ "$(cat "$swap/frontend-commit.txt")" == "$neww" ]]
[[ -s "$swap/main.$neww.dart.js" ]]
python3 - "$swap/release.json" "$neww" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]));assert r=={'version':sys.argv[2],'bundle':'main.'+sys.argv[2]+'.dart.js'}
PY
if [[ -d "$web/downloads" ]]; then diff -qr "$web/downloads" "$swap/downloads" > /dev/null; else [[ ! -e "$swap/downloads" ]]; fi
# Linux atomic rename exchange preserves the whole previous web directory:
# no momentary missing index/main and no overwrite of archived bytes.
exchange() {
 python3 - "$1" "$2" <<'PY'
import ctypes,os,sys
libc=ctypes.CDLL(None,use_errno=True)
fn=libc.renameat2
fn.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint]
fn.restype=ctypes.c_int
if fn(-100,os.fsencode(sys.argv[1]),-100,os.fsencode(sys.argv[2]),2)!=0:raise OSError(ctypes.get_errno(),'atomic directory exchange failed')
PY
}
mkdir "$rb/.probe-a" "$rb/.probe-b"
exchange "$rb/.probe-a" "$rb/.probe-b"
rmdir "$rb/.probe-a" "$rb/.probe-b"
(cd "$web" && sha256sum -c "$old_manifest" >/dev/null)
echo "CODE_AND_WEB_ROLLBACK_SNAPSHOTS_VERIFIED $(basename "$rb")"

# Final exact, fail-closed guard immediately before the swap/restart.
gate before-publication
backend_changed=false
restart_attempted=false
web_exchanged=false
rollback() {
 rc=$?
 if [[ "$rc" != 0 ]]; then
  set +e
  echo PUBLICATION_FAILED_RESTORE_CODE_ONLY
  success=true
  if [[ "$web_exchanged" == true ]]; then
   exchange "$web" "$swap" || success=false
  fi
  if [[ "$backend_changed" == true ]]; then
   (cd "$rb" && sha256sum -c backend.tar.gz.sha256 >/dev/null) && tar -xzf "$rb/backend.tar.gz" -C "$app" || success=false
  fi
  if [[ "$restart_attempted" == true ]]; then
   systemctl restart reestr-backend || success=false
   healthy=false
   for attempt in {1..20}; do
    if curl --fail --silent --max-time 4 http://127.0.0.1:3000/api/v1/health >/dev/null; then healthy=true; break; fi
    sleep 1
   done
   [[ "$healthy" == true ]] || success=false
  fi
  [[ "$(cat "$app/VERSION")" == "$oldb" && "$(cat "$web/frontend-commit.txt")" == "$oldw" ]] || success=false
  if [[ "$success" == true ]]; then echo ROLLBACK_EXACT_PREVIOUS_CODE_OK; else echo ROLLBACK_INCOMPLETE_NEEDS_ATTENTION; fi
 fi
 exit "$rc"
}
trap rollback EXIT
atomic_install() {
 local source="$1" target="$2" tmp
 tmp="$(mktemp "$(dirname "$target")/.photo-release.XXXXXX")"
 install -m "$(stat -c %a "$target")" -o "$(stat -c %u "$target")" -g "$(stat -c %g "$target")" "$source" "$tmp"
 mv -f "$tmp" "$target"
}
backend_changed=true
for rel in "${files[@]}"; do atomic_install "$staged/$rel" "$app/$rel"; done
printf '%s\n' "$newb" > "$staged/new-version"
atomic_install "$staged/new-version" "$app/VERSION"
restart_attempted=true
systemctl restart reestr-backend
healthy=false
for attempt in {1..20}; do
 if curl --fail --silent --max-time 4 http://127.0.0.1:3000/api/v1/health >/dev/null; then healthy=true; break; fi
 sleep 1
done
[[ "$healthy" == true ]]
systemctl is-active --quiet reestr-backend
[[ "$(cat "$app/VERSION")" == "$newb" ]]
for rel in "${files[@]}"; do cmp "$staged/$rel" "$app/$rel"; done
curl --fail --silent --show-error --max-time 10 --resolve ersigbo.kz:443:127.0.0.1 https://ersigbo.kz/api/v1/health >/dev/null
# Web is static and rolling-compatible. If activity begins after the backend
# health check, leave the healthy backward-compatible backend in place instead
# of restarting it again. Do not expose the new web until another idle window.
echo IDLE_GATE_CHECK=before-web-exchange
if ! python3 -I -B "$staged/strict-idle-gate.py" "$newb" "$oldw"; then
 trap - EXIT
 echo "PARTIAL_BACKEND_ONLY_WEB_DEFERRED backend=$newb web=$oldw backup=$(basename "$rb")"
 exit 2
fi
exchange "$web" "$swap"
web_exchanged=true
[[ "$(cat "$web/frontend-commit.txt")" == "$neww" && "$(cat "$swap/frontend-commit.txt")" == "$oldw" ]]
(cd "$swap" && sha256sum -c "$old_manifest" >/dev/null)
for asset in frontend-commit.txt release.json install.js ersi-pwa-sw.js "main.$neww.dart.js"; do
 curl --fail --silent --show-error --max-time 20 --resolve ersigbo.kz:443:127.0.0.1 "https://ersigbo.kz/$asset" -o "$staged/public-verify"
 cmp "$staged/public-verify" "$web/$asset"
done
if [[ -d "$swap/downloads" ]]; then diff -qr "$swap/downloads" "$web/downloads" >/dev/null; else [[ ! -e "$web/downloads" ]]; fi
# Final markers and local/public health. No live inspection creation.
[[ "$(cat "$app/VERSION")" == "$newb" && "$(cat "$web/frontend-commit.txt")" == "$neww" ]]
curl --fail --silent --show-error --max-time 10 --resolve ersigbo.kz:443:127.0.0.1 https://ersigbo.kz/api/v1/health >/dev/null
trap - EXIT
if mv -- "$swap" "$rb/web-previous"; then :; else echo PREVIOUS_WEB_RETAINED_AT_SWAP_PATH; fi
echo "PUBLISHED backend=$newb web=$neww backup=$(basename "$rb")"
