#!/bin/bash
set -euo pipefail
umask 077
cd "$1"
sha256sum -c bundle.tar.gz.sha256
tar xzf bundle.tar.gz reviewer-preview.js
node --check reviewer-preview.js
app=/opt/ersi-reviewer
target=$app/backend/dist/src/assessment/reviewer-preview.js
[[ $(cat "$app/VERSION") == f907b61217268ff01351960b4b8be3ef1ef69158 ]]
b=$(mktemp -d /opt/reestr/backups/reviewer-entry.XXXXXXXX)
cp -p "$target" "$app/VERSION" "$b/"
rollback(){
 cp -p "$b/reviewer-preview.js" "$target"
 cp -p "$b/VERSION" "$app/VERSION"
 systemctl restart ersi-reviewer
}
trap rollback ERR
install -m0640 -g ersi-reviewer reviewer-preview.js "$target"
printf '%s\n' "$2" > "$app/VERSION"
systemctl restart ersi-reviewer
url=https://review.89-207-255-42.sslip.io
code(){ curl --max-time 6 -sS -o /dev/null -w '%{http_code}' -H 'Sec-Fetch-Site: cross-site' -H 'Sec-Fetch-Mode: navigate' -H 'Sec-Fetch-Dest: document' "$url$1"; }
for n in {1..10}; do if [[ $(code /) == 200 ]];then break;fi;sleep 2;done
[[ $(code /) == 200 ]]
[[ $(code /workspace/admin/organizations) == 403 ]]
trap - ERR
