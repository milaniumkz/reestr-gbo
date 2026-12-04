#!/usr/bin/env bash
set -euo pipefail
commit="$(git rev-parse HEAD)"
server="${DEPLOY_USER:-root}@${DEPLOY_HOST:?}"
export RSYNC_RSH='ssh -o ServerAliveInterval=20 -o ServerAliveCountMax=9'
(cd admin && npm ci && NEXT_PUBLIC_API_URL=/api/v1 npm run build)
remote=$(ssh "$server" 'mktemp -d /tmp/reestr-admin-patch.XXXXXX')
trap 'ssh "$server" "rm -rf -- \"$remote\""' EXIT
sha256sum admin/package.json admin/package-lock.json > "$RUNNER_TEMP/admin-patch-inputs.sha256"
scp "$RUNNER_TEMP/admin-patch-inputs.sha256" "$server:$remote/inputs.sha256"
ssh "$server" "cd /opt/reestr/app; sha256sum -c '$remote/inputs.sha256'"
rsync -az --exclude cache admin/.next/ "$server:$remote/next/"
rsync -az admin/app/ "$server:$remote/app/"
rsync -az admin/lib/ "$server:$remote/lib/"
scp ops/backup-reestr.sh "$server:$remote/backup.sh"
ssh "$server" "bash -s -- '$remote' '$commit'" <<'REMOTE'
set -euo pipefail
staged="$1"; commit="$2"; app=/opt/reestr/app
APP_DIR="$app" BACKUP_SCOPE=database bash "$staged/backup.sh"
backup="/opt/reestr/backups/admin-patch-$(date -u +%Y%m%dT%H%M%SZ)"
install -d -m700 "$backup"
tar --exclude=admin/.next/cache -czf "$backup/admin.tar.gz" -C "$app" admin/.next admin/app admin/lib VERSION
sha256sum "$app/build/web/release.json" > "$staged/preserved.sha256"
rollback() {
 status=$?
 if [[ "$status" != 0 ]]; then
  systemctl stop reestr-admin
  rm -rf -- "$app/admin/.next"
  tar -xzf "$backup/admin.tar.gz" -C "$app"
  systemctl restart reestr-admin
  echo 'Admin publication failed; previous code restored' >&2
 fi
 exit "$status"
}
trap rollback EXIT
systemctl stop reestr-admin
rsync -a --delete "$staged/next/" "$app/admin/.next/"
rsync -a --delete "$staged/app/" "$app/admin/app/"
rsync -a --delete "$staged/lib/" "$app/admin/lib/"
printf '%s\n' "$commit" > "$app/VERSION"
systemctl restart reestr-admin
healthy=false
for attempt in {1..15}; do
 if curl --fail --silent http://127.0.0.1:3001/admin/ >/dev/null; then healthy=true; break; fi
 sleep 2
done
[[ "$healthy" == true ]]
curl --fail --silent http://127.0.0.1:3000/api/v1/health >/dev/null
sha256sum -c "$staged/preserved.sha256"
trap - EXIT
REMOTE
curl --fail --silent --show-error --retry 3 https://ersigbo.kz/admin/ >/dev/null
curl --fail --silent --show-error --retry 3 https://89-207-255-42.sslip.io/admin/ >/dev/null
