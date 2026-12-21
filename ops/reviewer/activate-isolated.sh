#!/usr/bin/env bash
# Receives only the account password hash over SSH stdin. Never print secrets.
set -euo pipefail
umask 077
export LC_ALL=C
[[ "$(id -u)" == 0 ]]
IFS= read -r login
IFS= read -r hash
[[ "$login" =~ ^[A-Za-z0-9._-]{3,64}$ ]] || { echo "Invalid reviewer login"; exit 1; }
[[ "$hash" =~ ^\$2[aby]\$12\$[./A-Za-z0-9]{53}$ ]] || { echo 'Missing reviewer hash'; exit 1; }
root=/opt/ersi-reviewer
conf=/etc/ersi-reviewer
site=/etc/nginx/sites-available/ersi-reviewer-sslip.conf
host=review.89-207-255-42.sslip.io
ip=89.207.255.42
[[ "$(cat "$root/VERSION")" == ac3ac9ee9bcb5cfc3f395041c03ede6f87239645 ]]
test ! -e "$conf/enabled" && test ! -e "$conf/runtime.env" && test ! -e "$conf/route-disabled.bak"
grep -Fq 'ssl_reject_handshake on;' "$site"
[[ "$(getent ahostsv4 "$host" | awk '{print $1}' | sort -u)" == "$ip" ]] || { echo 'Reviewer DNS missing or does not point only to the approved server'; exit 1; }
if dig +short AAAA "$host" | grep -q .; then echo 'Unverified IPv6 destination; stopping'; exit 1; fi
[[ "$(curl -sS -o /dev/null --max-time 8 -w '%{http_code}' "http://$host/")" == 404 ]]
health() {
  curl -fsS -o /dev/null --max-time 8 https://ersigbo.kz/
  curl -fsS -o /dev/null --max-time 8 https://ersigbo.kz/admin/
  curl -fsS -o /dev/null --max-time 8 https://ersigbo.kz/api/v1/health
}
health
# Only read the endpoint from the working configuration, without sourcing or printing it.
read -r dbname port < <(python3 - <<'PY'
from pathlib import Path
from urllib.parse import urlsplit
import shlex,re
entries = []
for row in Path('/opt/reestr/app/backend/.env').read_text().splitlines():
    if row.startswith('DATABASE_URL='):
        entries.extend(shlex.split(row.split('=',1)[1], comments=True))
assert len(entries)==1
url=urlsplit(entries[0])
assert url.scheme in ('postgresql','postgres') and url.hostname in ('127.0.0.1','localhost')
assert re.fullmatch(r'[a-zA-Z0-9_]{1,63}',url.path[1:])
print(url.path[1:],url.port or 5432)
PY
)
[[ "$dbname" =~ ^[a-zA-Z_][a-zA-Z0-9_]{0,62}$ && "$port" =~ ^[0-9]{1,5}$ ]]
db() { runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d "$dbname" -p "$port" "$@"; }
[[ "$(db -Atc "SELECT (to_regclass('public.\"Inspection\"') IS NOT NULL AND to_regclass('public.\"Organization\"') IS NOT NULL AND to_regclass('public.\"Certificate\"') IS NOT NULL AND to_regnamespace('ersi_review') IS NULL AND NOT EXISTS (SELECT FROM pg_roles WHERE rolname='ersi_reviewer_reader'))")" == t ]]
[[ "$(df -Pm /opt/reestr | awk 'NR==2 {print $4}')" -ge 2048 ]]
# Established DB-only snapshot immediately before grants; does not rotate old copies.
back="$(mktemp -d /opt/reestr/backups/reviewer-stage.XXXXXXXXXX)"
timeout 150s env BACKUP_SCOPE=database BACKUP_DIR="$back" bash /opt/reestr/app/ops/backup-reestr.sh >/dev/null 2>&1
dumps=("$back"/*/postgres.dump)
[[ "${#dumps[@]}" == 1 && -s "${dumps[0]}" ]]
pg_restore --list "${dumps[0]}" >/dev/null
# Issue the exact certificate, without installing or rewriting existing vhosts.
certbot certonly --non-interactive --agree-tos --register-unsafely-without-email --webroot -w /var/www/letsencrypt --cert-name "$host" -d "$host" --deploy-hook 'systemctl reload nginx' >/dev/null
openssl x509 -checkend 86400 -noout -in "/etc/letsencrypt/live/$host/cert.pem" >/dev/null
cp -p -- "$site" "$conf/route-disabled.bak"
granted=0
changed=0
cleanup() {
  rc=$?
  if ((rc)); then
    rm -f -- "$conf/enabled" "$conf/runtime.env"
    systemctl disable --now ersi-reviewer >/dev/null 2>&1 || true
    if ((changed)); then
      install -m0644 "$conf/route-disabled.bak" "$site"
      if nginx -t >/dev/null 2>&1; then systemctl reload nginx; fi
    fi
    if ((granted)); then
      db <<'SQL'
BEGIN;
DROP VIEW ersi_review.overview_v1;
DROP SCHEMA ersi_review;
DROP ROLE ersi_reviewer_reader;
COMMIT;
SQL
    fi
  fi
  exit "$rc"
}
trap cleanup EXIT
db <"$root/ops/reviewer/reviewer-read-only.sql" >/dev/null
granted=1
dbsecret="$(openssl rand -hex 32)"
[[ "$dbsecret" =~ ^[0-9a-f]{64}$ ]]
# Local stdin only, no passphrase in GitHub outputs, shell args or service logs.
# Keep psql error output private; this statement is fixed except for validated hex.
printf "ALTER ROLE ersi_reviewer_reader LOGIN PASSWORD '%s';\n" "$dbsecret" | db >/dev/null 2>&1
{
  printf "REVIEWER_DATABASE_URL='postgresql://ersi_reviewer_reader:%s@127.0.0.1:%s/%s'\n" "$dbsecret" "$port" "$dbname"
  printf "REVIEWER_PASSWORD_HASH='%s'\n" "$hash"
  printf 'REVIEWER_ORIGIN=https://%s\nREVIEWER_USERNAME=%s\n' "$host" "$login"
} >"$conf/runtime.env"
chmod 0600 "$conf/runtime.env"
unset hash login dbsecret
install -m0644 /dev/null "$conf/enabled"
systemctl daemon-reload
systemctl start ersi-reviewer
for n in {1..10}; do
  if curl -fsS -o /dev/null --max-time 2 -H "Host: $host" http://127.0.0.1:18327/; then break; fi
  sleep 1
done
curl -fsS -o /dev/null --max-time 3 -H "Host: $host" http://127.0.0.1:18327/
[[ "$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 -H "Host: $host" http://127.0.0.1:18327/review/admin/dashboard)" == 401 ]]
changed=1
sed 's/review[.]ersigbo[.]kz/review.89-207-255-42.sslip.io/g' "$root/ops/reviewer/https-vhost.conf.example" >"$site"
chmod 0644 "$site"
nginx -t
systemctl reload nginx
curl -fsS --max-time 6 "https://$host/" | grep -Fq 'Кабинет проверяющего'
[[ "$(curl -sS -o /dev/null -w '%{http_code}' --max-time 6 "https://$host/review/admin/dashboard")" == 401 ]]
health
# Keep reversible disable marker root-owned, enable only after all non-authenticated edge checks pass.
systemctl enable ersi-reviewer >/dev/null
echo 'Reviewer HTTPS available; unauthenticated projection denied; main pages and API verified. Do not hand over before the authorized external acceptance.'
