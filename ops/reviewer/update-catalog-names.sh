#!/usr/bin/env bash
set -euo pipefail
umask 077
src="${1:?expected staging directory}"
[[ "$src" =~ ^/tmp/ersi-reviewer-names\.[A-Za-z0-9]{10}$ && "$(id -u)" == 0 ]]
test -s "$src/replace-view.sql"
test -f /etc/ersi-reviewer/enabled
exec 9>/run/lock/ersi-reviewer-access.lock
flock -n 9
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
host=review.89-207-255-42.sslip.io
curl -fsS -o /dev/null --max-time 7 "https://$host/workspace.js"
curl -fsS -o /dev/null --max-time 7 https://ersigbo.kz/api/v1/health
db -Atc "SELECT 'CREATE OR REPLACE VIEW ersi_review.workspace_v2 WITH (security_barrier=true) AS ' || pg_get_viewdef('ersi_review.workspace_v2'::regclass,true)" >"$src/previous-view.sql"
test -s "$src/previous-view.sql"
changed=0
rollback() {
  rc=$?
  trap - EXIT
  if ((rc && changed)); then db <"$src/previous-view.sql" >/dev/null; fi
  exit "$rc"
}
trap rollback EXIT
db <"$src/replace-view.sql" >/dev/null
changed=1
read -r count < <(db -Atc "SET jit=off; SET statement_timeout='5s'; WITH visible AS (SELECT label FROM ersi_review.workspace_v2 WHERE dataset='equipment' AND label<>'Позиция оборудования') SELECT count(*) FROM visible")
[[ "$count" =~ ^[0-9]+$ && "$count" -gt 0 ]]
[[ "$(db -Atc "SELECT has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_v2','SELECT') AND NOT has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_v2','INSERT,UPDATE,DELETE') AND NOT has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_secret_v2','SELECT')")" == t ]]
[[ "$(curl -sS -o /dev/null --max-time 7 -w '%{http_code}' "https://$host/workspace/admin/equipment")" == 401 ]]
curl -fsS -o /dev/null --max-time 7 https://ersigbo.kz/api/v1/health
printf 'Equipment title projection updated: %s named rows; SELECT-only grants intact; no service restart.\n' "$count"
