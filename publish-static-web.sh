#!/usr/bin/env bash
set -euo pipefail
umask 077
stage="${1:?}"; oldb=d4b9cfa79a68bf99089357b66758607362a0e3b5; oldw=84e9b83f03a935d952f913eafb2b8540e031436b; neww=92759e030d6eb99e39e6d65efdc4349e47fba06a
[[ "$stage" =~ ^/tmp/reestr-web-draft-release\.[A-Za-z0-9]+$ && -d "$stage" && ! -L "$stage" ]]
app=/opt/reestr/app; web="$app/build/web"; backuproot=/opt/reestr/backups
[[ -d "$web" && ! -L "$web" && -d "$backuproot" && ! -L "$backuproot" && -d "$stage/web" && ! -L "$stage/web" ]]
exec 8>/run/lock/reestr-photo-release.lock
flock -n 8 || { echo RELEASE_LOCK_BUSY; exit 1; }
(cd "$stage" && sha256sum -c payload.sha256 >/dev/null)
# Source and payload exact, no backend, database or runtime config mutation.
[[ "$(cat "$stage/web/frontend-commit.txt")" == "$neww" && -s "$stage/web/main.$neww.dart.js" ]]
gate(){ echo "IDLE_GATE_CHECK=$1"; python3 -I -B "$stage/strict-idle-gate.py" "$oldb" "$oldw"; }
gate before-static-backup
rb="$backuproot/web-draft-release-$(date -u +%Y%m%dT%H%M%SZ)-${neww:0:12}"
[[ ! -e "$rb" ]]; mkdir -m700 "$rb"
swap="$rb/web-swap"
old_manifest="$rb/old-web.sha256"
# All prior static files, including APKs/downloads, preserved and checksummed.
(cd "$web" && find . -type f -print0 | sort -z | xargs -0 sha256sum > "$old_manifest")
cp -a --reflink=auto "$web" "$swap"
[[ "$(stat -c %d "$web")" == "$(stat -c %d "$swap")" ]]
(cd "$swap" && sha256sum -c "$old_manifest" >/dev/null)
# Overlay copy only, never delete old versioned bundles/downloads.
rsync -a --chmod=D755,F644 --delay-updates --exclude=/downloads "$stage/web/" "$swap/"
[[ "$(cat "$swap/frontend-commit.txt")" == "$neww" && -s "$swap/main.$neww.dart.js" ]]
python3 - "$swap/release.json" "$neww" <<'PY'
import sys,json
r=json.load(open(sys.argv[1]));assert r=={'version':sys.argv[2],'bundle':'main.'+sys.argv[2]+'.dart.js'}
PY
[[ -s "$swap/main.$oldw.dart.js" ]]
cmp "$web/main.$oldw.dart.js" "$swap/main.$oldw.dart.js"
if [[ -d "$web/downloads" ]]; then diff -qr "$web/downloads" "$swap/downloads" >/dev/null; else [[ ! -e "$swap/downloads" ]]; fi
exchange(){
 python3 - "$1" "$2" <<'PY'
import ctypes,os,sys
libc=ctypes.CDLL(None,use_errno=True);fn=libc.renameat2
fn.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint];fn.restype=ctypes.c_int
if fn(-100,os.fsencode(sys.argv[1]),-100,os.fsencode(sys.argv[2]),2)!=0:raise OSError(ctypes.get_errno(),'atomic directory exchange failed')
PY
}
mkdir "$rb/.probe-a" "$rb/.probe-b"
exchange "$rb/.probe-a" "$rb/.probe-b"
rmdir "$rb/.probe-a" "$rb/.probe-b"
(cd "$web" && sha256sum -c "$old_manifest" >/dev/null)
echo "VERIFIED_STATIC_ROLLBACK_MANIFEST $(basename "$rb") sha256=$(sha256sum "$old_manifest" | cut -d ' ' -f1)"
# No stage or backup overwrite after this guard and no service restart.
gate before-static-publication
exchanged=false
rollback(){
 rc=$?
 if [[ "$rc" != 0 && "$exchanged" == true ]]; then
   set +e
   ok=true
   exchange "$web" "$swap" || ok=false
   [[ "$(cat "$web/frontend-commit.txt")" == "$oldw" && "$(cat "$app/VERSION")" == "$oldb" ]] || ok=false
   (cd "$web" && sha256sum -c "$old_manifest" >/dev/null) || ok=false
   curl -fsS --max-time 10 --resolve ersigbo.kz:443:127.0.0.1 https://ersigbo.kz/api/v1/health >/dev/null || ok=false
   if [[ "$ok" == true ]]; then echo ROLLBACK_EXACT_PREVIOUS_WEB_OK; else echo ROLLBACK_INCOMPLETE_NEEDS_ATTENTION; fi
 fi
 exit "$rc"
}
trap rollback EXIT
# Capture unchanged backend process identity before atomic swap (non-secret).
before_start="$(systemctl show reestr-backend -p ExecMainStartTimestampMonotonic --value)"
[[ "$before_start" =~ ^[0-9]+$ ]]
exchange "$web" "$swap"
exchanged=true
[[ "$(cat "$web/frontend-commit.txt")" == "$neww" && "$(cat "$swap/frontend-commit.txt")" == "$oldw" && "$(cat "$app/VERSION")" == "$oldb" ]]
(cd "$swap" && sha256sum -c "$old_manifest" >/dev/null)
for asset in frontend-commit.txt release.json install.js ersi-pwa-sw.js "main.$neww.dart.js"; do
 curl -fsS --max-time 20 --resolve ersigbo.kz:443:127.0.0.1 "https://ersigbo.kz/$asset" -o "$stage/public-verify"
 cmp "$stage/public-verify" "$web/$asset"
done
if [[ -d "$swap/downloads" ]]; then diff -qr "$swap/downloads" "$web/downloads" >/dev/null; else [[ ! -e "$web/downloads" ]]; fi
curl -fsS --max-time 10 --resolve ersigbo.kz:443:127.0.0.1 https://ersigbo.kz/api/v1/health >/dev/null
curl -fsS --max-time 10 --resolve ersigbo.kz:443:127.0.0.1 https://ersigbo.kz/admin/ >/dev/null
systemctl is-active --quiet reestr-backend nginx
[[ "$(systemctl show reestr-backend -p ExecMainStartTimestampMonotonic --value)" == "$before_start" && "$(cat "$app/VERSION")" == "$oldb" ]]
# Preserve the prior web directory in this private backup folder.
trap - EXIT
echo "PUBLISHED_STATIC_ONLY backend=$oldb web=$neww backup=$(basename "$rb") backend_restart=0"
