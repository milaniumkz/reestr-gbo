#!/usr/bin/env bash
set -euo pipefail
umask 077
src="${1:?expected staging directory}"
build="${2:?expected reviewed commit}"
[[ "$src" =~ ^/tmp/ersi-issued-v3\.[A-Za-z0-9]{10}$ && "$build" =~ ^[a-f0-9]{40}$ && "$(id -u)" == 0 ]]
app=/opt/ersi-reviewer
conf=/etc/ersi-reviewer
host=review.89-207-255-42.sslip.io
dropdir=/etc/systemd/system/ersi-reviewer.service.d
drop="$dropdir/issued-storage.conf"
[[ "$(cat "$app/VERSION")" == ad5b46e17583123d65c654abed1095949b1d5cba ]]
test -f "$conf/enabled" && test ! -e "$conf/enabled.exercise"
test ! -e "$drop" && test ! -L "$drop"
exec 9>/run/lock/ersi-reviewer-access.lock
flock -n 9
health() { for p in / /admin/ /api/v1/health; do curl -fsS -o /dev/null --max-time 6 "https://ersigbo.kz$p"; done; }
health
read -r dbname port bucket < <(python3 - <<'PY'
from pathlib import Path
from urllib.parse import urlsplit
import shlex,re
def pick(file, keys):
    vals={}
    for line in Path(file).read_text().splitlines():
        key,sep,value=line.partition('=')
        if sep and key in keys:
            assert key not in vals
            v=shlex.split(value,comments=True)
            assert len(v)<=1
            vals[key]=v[0] if v else ''
    return vals
u=urlsplit(pick('/etc/ersi-reviewer/runtime.env', {'REVIEWER_DATABASE_URL'})['REVIEWER_DATABASE_URL'])
assert u.scheme=='postgresql' and u.hostname=='127.0.0.1' and u.username=='ersi_reviewer_reader'
assert re.fullmatch(r'[a-zA-Z0-9_]{1,63}',u.path[1:]) and u.port
x=pick('/opt/reestr/app/backend/.env',{'STORAGE_DRIVER','S3_BUCKET','LOCAL_STORAGE_PATH'})
assert x.get('STORAGE_DRIVER')=='local', 'Production storage is not local; no media permissions changed'
assert x.get('LOCAL_STORAGE_PATH','/opt/reestr/storage')=='/opt/reestr/storage', 'Unexpected storage root'
b=x.get('S3_BUCKET','ersi-gbo')
assert re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{1,62}',b)
print(u.path[1:],u.port,b)
PY
)
[[ "$dbname" =~ ^[a-zA-Z_][a-zA-Z0-9_]{0,62}$ && "$port" =~ ^[0-9]{1,5}$ && "$bucket" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{1,62}$ ]]
test "$(realpath "/opt/reestr/storage/$bucket")" = "/opt/reestr/storage/$bucket"
getent group reestr-backend >/dev/null
db(){ runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d "$dbname" -p "$port" "$@"; }
[[ "$(db -Atc "SELECT to_regclass('ersi_review.issued_media_v3') IS NULL")" == t ]]
find /opt/reestr/backups -maxdepth 3 -path '*/reviewer-stage.*/*/postgres.dump' -mmin -120 -size +0c -print -quit | grep -q .
cd "$src"
sha256sum --check --status bundle.tar.gz.sha256
mkdir incoming
tar -xzf bundle.tar.gz -C incoming --no-same-owner --no-same-permissions
for f in reviewer-preview.js reviewer-workspace.js reviewer-issued-media.js reviewer-external.cjs; do
  test -f "incoming/$f"; /usr/bin/node --check "incoming/$f"
done
b="$(mktemp -d /opt/ersi-reviewer-rollback-v2.XXXXXXXXXX)"
cp -p "$app/VERSION" "$app/backend/dist/src/assessment/"{reviewer-preview,reviewer-workspace}.js "$app/backend/scripts/reviewer-external.cjs" "$b/"
cp -p "$conf/runtime.env" "$src/private-runtime-rollback"
granted=0
changed=0
rollback(){
 rc=$?
 trap - EXIT
 if ((rc)); then
   if ((changed)); then
     for f in reviewer-preview.js reviewer-workspace.js; do install -m0640 -g ersi-reviewer "$b/$f" "$app/backend/dist/src/assessment/$f"; done
     install -m0640 -g ersi-reviewer "$b/reviewer-external.cjs" "$app/backend/scripts/reviewer-external.cjs"
     install -m0640 -g ersi-reviewer "$b/VERSION" "$app/VERSION"
     install -m0600 "$src/private-runtime-rollback" "$conf/runtime.env"
     rm -f -- "$drop" "$app/backend/dist/src/assessment/reviewer-issued-media.js"
     systemctl daemon-reload
     systemctl restart ersi-reviewer || true
   fi
   if ((granted)); then db -c 'DROP VIEW ersi_review.issued_media_v3;' >/dev/null; fi
 fi
 rm -f -- "$src/private-runtime-rollback"
 exit "$rc"
}
trap rollback EXIT
db <incoming/reviewer-issued-media.sql >/dev/null
granted=1
# Read metadata internally; no names, identifiers or contents appear in deployment logs.
readable=0
while IFS= read -r key; do
  if [[ "$key" =~ ^(certificates|inspections)/[a-zA-Z0-9._/-]+$ ]] &&
     runuser -u ersi-reviewer -g ersi-reviewer -G reestr-backend -- test -r "/opt/reestr/storage/$bucket/$key"; then
    readable=1; break
  fi
done < <(db -Atc "SET jit=off; SET statement_timeout='6s'; SELECT object_key FROM ersi_review.issued_media_v3 WHERE bucket='$bucket' LIMIT 40")
((readable)) || { echo 'No eligible file readable under the dedicated service identity; leaving current cabinet unchanged.'; exit 1; }
changed=1
for f in reviewer-preview.js reviewer-workspace.js reviewer-issued-media.js; do install -m0640 -g ersi-reviewer "incoming/$f" "$app/backend/dist/src/assessment/$f"; done
install -m0640 -g ersi-reviewer incoming/reviewer-external.cjs "$app/backend/scripts/reviewer-external.cjs"
printf 'REVIEWER_ISSUED_BUCKET=%s\n' "$bucket" >>"$conf/runtime.env"
install -d -m0755 "$dropdir"
cat >"$drop" <<'UNIT'
[Service]
SupplementaryGroups=reestr-backend
InaccessiblePaths=
InaccessiblePaths=-/opt/reestr/app -/opt/reestr/releases -/opt/reestr/backup -/opt/reestr/backups -/etc/reestr -/var/log/reestr -/var/lib/postgresql
UNIT
printf 'ReadOnlyPaths=/opt/reestr/storage/%s\n' "$bucket" >>"$drop"
chmod 0644 "$drop"
printf '%s\n' "$build" >"$app/VERSION"
systemctl daemon-reload
systemctl restart ersi-reviewer
ok=0
token=00000000000000000000000000000000
for n in {1..12}; do
  if [[ "$(curl -sS -o /dev/null --max-time 4 -w '%{http_code}' "https://$host/issued-documents/$token")" == 401 ]] &&
     curl -fsS --max-time 4 "https://$host/workspace.js" | grep -Fq '/issued-documents/'; then ok=1;break; fi
  sleep 1
done
((ok))
health
echo 'Issued certificate viewer online; unauthenticated route denied; product home, admin and API healthy.'
