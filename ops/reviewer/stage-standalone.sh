#!/usr/bin/env bash
# Intentionally does not provision a database, enable a systemd unit or touch nginx.
set -euo pipefail
umask 077
src="${1:?expected private staging directory}"
build="${2:?expected reviewed commit}"
[[ "$build" =~ ^[0-9a-f]{40}$ ]]
[[ "$src" =~ ^/tmp/ersi-reviewer-stage\.[a-zA-Z0-9]{10}$ ]]
[[ "$(id -u)" == 0 ]] || { echo 'Staging requires the approved production deployment identity'; exit 1; }
for p in /opt/ersi-reviewer /etc/ersi-reviewer /etc/systemd/system/ersi-reviewer.service; do
  test ! -e "$p" && test ! -L "$p" || { echo 'Reviewer paths already exist; refusing to overwrite'; exit 1; }
done
! getent passwd ersi-reviewer >/dev/null || { echo 'Reviewer system user already exists'; exit 1; }
test "$(uname -m)" = x86_64 || { echo 'Bundle compiled for x86_64 only'; exit 1; }
test -x /usr/bin/node
/usr/bin/node -e 'if(Number(process.versions.node.split(".")[0])<20)process.exit(1)'
systemctl is-active --quiet reestr-backend
systemctl is-active --quiet nginx
curl -fsS --max-time 5 http://127.0.0.1:3000/api/v1/health >/dev/null
test -z "$(ss -H -lnt 'sport = :18327')"
[[ "$(df -Pm /opt | awk 'NR==2 {print $4}')" -ge 512 ]]
cd "$src"
sha256sum --check --status bundle.tar.gz.sha256
mkdir incoming
tar --extract --gzip --file bundle.tar.gz --directory incoming --no-same-owner --no-same-permissions
test -f incoming/backend/dist/src/assessment/reviewer-preview.js
test -f incoming/backend/scripts/reviewer-external.cjs
test -f incoming/ops/reviewer/ersi-reviewer.service
/usr/bin/node --check incoming/backend/scripts/reviewer-external.cjs
/usr/bin/node -e 'const p=process.argv[1];require(p+"/backend/node_modules/@prisma/client");require(p+"/backend/node_modules/bcryptjs");' "$src/incoming"
# Unprivileged, noninteractive, no roles in the product itself.
useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin ersi-reviewer
install -d -m0750 -o root -g ersi-reviewer /opt/ersi-reviewer /etc/ersi-reviewer
cp -R incoming/. /opt/ersi-reviewer/
chown -R root:ersi-reviewer /opt/ersi-reviewer
chmod -R g+rX,go-w,o-rwx /opt/ersi-reviewer
install -m0644 incoming/ops/reviewer/ersi-reviewer.service /etc/systemd/system/ersi-reviewer.service
printf '%s\n' "$build" >/opt/ersi-reviewer/VERSION
chmod 0640 /opt/ersi-reviewer/VERSION
# No daemon-reload, enable, start, production DB change or nginx reload here.
test ! -e /etc/ersi-reviewer/enabled
test ! -e /etc/ersi-reviewer/runtime.env
test -z "$(ss -H -lnt 'sport = :18327')"
curl -fsS --max-time 5 http://127.0.0.1:3000/api/v1/health >/dev/null
printf 'Reviewer %s staged disabled; no DB account or HTTPS route; product health OK.\n' "$build"
