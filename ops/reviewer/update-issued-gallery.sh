#!/usr/bin/env bash
set -euo pipefail
umask 077
src="${1:?expected staging directory}"
build="${2:?expected reviewed commit}"
[[ "$src" =~ ^/tmp/ersi-issued-gallery\.[A-Za-z0-9]{10}$ && "$build" =~ ^[a-f0-9]{40}$ && "$(id -u)" == 0 ]]
app=/opt/ersi-reviewer
conf=/etc/ersi-reviewer
host=review.89-207-255-42.sslip.io
[[ "$(cat "$app/VERSION")" == c06d358821c1d6320be916c0ceca7cae6c349f9e ]]
test -f "$conf/enabled" && test ! -e "$conf/enabled.exercise"
test -f /etc/systemd/system/ersi-reviewer.service.d/issued-storage.conf
exec 9>/run/lock/ersi-reviewer-access.lock
flock -n 9
health(){ for p in / /admin/ /api/v1/health; do curl -fsS -o /dev/null --max-time 6 "https://ersigbo.kz$p"; done; }
health
read -r dbname port < <(python3 - <<'PY'
from pathlib import Path
from urllib.parse import urlsplit
import shlex,re
lines=[l.partition('=')[2] for l in Path('/etc/ersi-reviewer/runtime.env').read_text().splitlines() if l.startswith('REVIEWER_DATABASE_URL=')]
assert len(lines)==1
u=urlsplit(shlex.split(lines[0])[0])
assert u.scheme=='postgresql' and u.hostname=='127.0.0.1' and u.username=='ersi_reviewer_reader'
assert re.fullmatch(r'[a-zA-Z0-9_]{1,63}',u.path[1:]) and u.port
print(u.path[1:],u.port)
PY
)
[[ "$dbname" =~ ^[a-zA-Z_][a-zA-Z0-9_]{0,62}$ && "$port" =~ ^[0-9]{1,5}$ ]]
db(){ runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d "$dbname" -p "$port" "$@"; }
find /opt/reestr/backups -maxdepth 3 -path '*/reviewer-stage.*/*/postgres.dump' -mmin -120 -size +0c -print -quit | grep -q .
cd "$src"
sha256sum --check --status bundle.tar.gz.sha256
mkdir incoming
tar -xzf bundle.tar.gz -C incoming --no-same-owner --no-same-permissions
for f in reviewer-preview.js reviewer-workspace.js reviewer-issued-media.js reviewer-external.cjs; do
  test -f "incoming/$f"; /usr/bin/node --check "incoming/$f"
done
b="$(mktemp -d /opt/ersi-reviewer-rollback-gallery.XXXXXXXXXX)"
cp -p "$app/VERSION" "$app/backend/dist/src/assessment/"{reviewer-preview,reviewer-workspace,reviewer-issued-media}.js "$app/backend/scripts/reviewer-external.cjs" "$b/"
db -Atc "SELECT 'CREATE OR REPLACE VIEW ersi_review.issued_media_v3 WITH (security_barrier=true) AS ' || pg_get_viewdef('ersi_review.issued_media_v3'::regclass,true)" >"$b/prior-view.sql"
test -s "$b/prior-view.sql"
counts(){ db -Atc "SET jit=off; SET statement_timeout='10s'; SELECT count(*) FROM ersi_review.issued_media_v3 WHERE kind IN ('scan-primary','scan-secondary')"; }
before="$(counts || true)"
granted=0
changed=0
rollback(){
 rc=$?
 trap - EXIT
 if ((rc)); then
   if ((granted)); then db <"$b/prior-view.sql" >/dev/null; fi
   if ((changed)); then
     for f in reviewer-preview.js reviewer-workspace.js reviewer-issued-media.js; do install -m0640 -g ersi-reviewer "$b/$f" "$app/backend/dist/src/assessment/$f"; done
     install -m0640 -g ersi-reviewer "$b/reviewer-external.cjs" "$app/backend/scripts/reviewer-external.cjs"
     install -m0640 -g ersi-reviewer "$b/VERSION" "$app/VERSION"
     systemctl restart ersi-reviewer || true
   fi
 fi
 exit "$rc"
}
trap rollback EXIT
db <incoming/replace-issued-view.sql >/dev/null
granted=1
[[ "$(db -Atc "SELECT NOT has_table_privilege('ersi_reviewer_reader','public.\"StorageObject\"','SELECT') AND has_table_privilege('ersi_reviewer_reader','ersi_review.issued_media_v3','SELECT') AND NOT has_table_privilege('ersi_reviewer_reader','ersi_review.issued_media_v3','INSERT,UPDATE,DELETE')")" == t ]]
after="$(counts || true)"
if [[ "$before" =~ ^[0-9]+$ && "$after" =~ ^[0-9]+$ ]]; then
  ((after >= before))
  printf 'Approved scan count before: %s; after: %s (metadata only).\n' "$before" "$after"
fi
changed=1
for f in reviewer-preview.js reviewer-workspace.js reviewer-issued-media.js; do install -m0640 -g ersi-reviewer "incoming/$f" "$app/backend/dist/src/assessment/$f"; done
install -m0640 -g ersi-reviewer incoming/reviewer-external.cjs "$app/backend/scripts/reviewer-external.cjs"
printf '%s\n' "$build" >"$app/VERSION"
systemctl restart ersi-reviewer
ok=0
token=00000000000000000000000000000000
for n in {1..12}; do
  js="$(curl -fsS --max-time 4 "https://$host/workspace.js" || true)"
  if [[ "$js" == *'Показать ещё файлы'* ]] &&
     [[ "$(curl -sS -o /dev/null --max-time 4 -w '%{http_code}' "https://$host/issued-documents/$token?page=0")" == 401 ]]; then ok=1;break;fi
  sleep 1
done
((ok))
health
echo 'Issued gallery online; paginated anonymous route denied; existing product healthy.'
