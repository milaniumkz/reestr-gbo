#!/usr/bin/env bash
set -euo pipefail
umask 077
src="${1:?expected private stage directory}"
build="${2:?expected reviewed commit}"
[[ "$src" =~ ^/tmp/ersi-reviewer-v2\.[A-Za-z0-9]{10}$ && "$build" =~ ^[a-f0-9]{40}$ ]]
[[ "$(id -u)" == 0 ]]
app=/opt/ersi-reviewer
conf=/etc/ersi-reviewer
host=review.89-207-255-42.sslip.io
[[ "$(cat "$app/VERSION")" == ac3ac9ee9bcb5cfc3f395041c03ede6f87239645 ]]
test -f "$conf/enabled" && test ! -e "$conf/enabled.exercise"
exec 9>/run/lock/ersi-reviewer-access.lock
flock -n 9
systemctl is-active --quiet ersi-reviewer
health() {
  for p in / /admin/ /api/v1/health; do curl -fsS -o /dev/null --max-time 6 "https://ersigbo.kz$p"; done
}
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
db() { runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d "$dbname" -p "$port" "$@"; }
[[ "$(db -Atc "SELECT (to_regnamespace('ersi_review') IS NOT NULL AND to_regclass('ersi_review.workspace_v2') IS NULL AND to_regclass('ersi_review.workspace_secret_v2') IS NULL)")" == t ]]
# Use the established recent DB-only snapshot from this reviewer handoff;
# this update adds two reviewer-owned objects, no product rows/migrations.
find /opt/reestr/backups -maxdepth 3 -path '*/reviewer-stage.*/*/postgres.dump' -mmin -120 -size +0c -print -quit | grep -q .
cd "$src"
sha256sum --check --status bundle.tar.gz.sha256
mkdir incoming
tar --extract --gzip --file bundle.tar.gz --directory incoming --no-same-owner --no-same-permissions
for entry in reviewer-preview.js reviewer-workspace.js reviewer-external.cjs; do
  test -f "incoming/$entry"
  /usr/bin/node --check "incoming/$entry"
done
b="$(mktemp -d /opt/ersi-reviewer-rollback-v1.XXXXXXXXXX)"
cp -p "$app/VERSION" "$app/backend/dist/src/assessment/reviewer-preview.js" "$app/backend/scripts/reviewer-external.cjs" "$b/"
granted=0
changed=0
rollback() {
  rc=$?
  trap - EXIT
  if ((rc)); then
    if ((changed)); then
      install -m0640 -g ersi-reviewer "$b/reviewer-preview.js" "$app/backend/dist/src/assessment/reviewer-preview.js"
      install -m0640 -g ersi-reviewer "$b/reviewer-external.cjs" "$app/backend/scripts/reviewer-external.cjs"
      install -m0640 -g ersi-reviewer "$b/VERSION" "$app/VERSION"
      rm -f -- "$app/backend/dist/src/assessment/reviewer-workspace.js"
      systemctl restart ersi-reviewer || true
    fi
    if ((granted)); then
      db <<'SQL'
BEGIN;
DROP VIEW ersi_review.workspace_v2;
DROP TABLE ersi_review.workspace_secret_v2;
COMMIT;
SQL
    fi
  fi
  exit "$rc"
}
trap rollback EXIT
db < incoming/reviewer-workspace-v2.sql >/dev/null
granted=1
[[ "$(db -Atc "SELECT NOT has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_secret_v2','SELECT') AND has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_v2','SELECT') AND NOT has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_v2','INSERT,UPDATE,DELETE')")" == t ]]
changed=1
install -m0640 -g ersi-reviewer incoming/reviewer-preview.js "$app/backend/dist/src/assessment/reviewer-preview.js"
install -m0640 -g ersi-reviewer incoming/reviewer-workspace.js "$app/backend/dist/src/assessment/reviewer-workspace.js"
install -m0640 -g ersi-reviewer incoming/reviewer-external.cjs "$app/backend/scripts/reviewer-external.cjs"
printf '%s\n' "$build" >"$app/VERSION"
systemctl restart ersi-reviewer
ok=0
for n in {1..12}; do
  out="$(curl -fsS --max-time 4 "https://$host/" || true)"
  if [[ "$out" == *'/workspace.js'* ]] && [[ "$(curl -sS -o /dev/null --max-time 4 -w '%{http_code}' "https://$host/workspace/admin/organizations")" == 401 ]]; then
    ok=1;break
  fi
  sleep 1
done
((ok))
health
echo "Reviewer v2 $build online; unauthenticated workspace denied; normal product healthy."
