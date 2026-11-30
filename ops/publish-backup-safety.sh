#!/usr/bin/env bash
set -euo pipefail
server="${DEPLOY_USER:-root}@${DEPLOY_HOST:?}"
staged=$(ssh "$server" 'mktemp /tmp/reestr-backup-policy.XXXXXX')
trap 'ssh "$server" "rm -f -- \"$staged\""' EXIT
scp ops/backup-reestr.sh "$server:$staged"
ssh "$server" "bash -s -- '$staged'" <<'REMOTE'
set -euo pipefail
staged="$1"
bash -n "$staged"
APP_DIR=/opt/reestr/app BACKUP_SCOPE=database bash "$staged"
# Protect against a concurrent nightly backup. This update changes scripts only.
exec 9>/run/lock/reestr-backup.lock
flock -n 9
rollback="/opt/reestr/backups/backup-policy-$(date -u +%Y%m%dT%H%M%SZ)"
install -d -m700 "$rollback"
cp -p /usr/local/bin/backup-reestr.sh "$rollback/scheduled-backup.sh"
cp -p /opt/reestr/app/ops/backup-reestr.sh "$rollback/app-backup.sh"
install -m750 "$staged" /usr/local/bin/backup-reestr.sh
install -m750 "$staged" /opt/reestr/app/ops/backup-reestr.sh
cmp "$staged" /usr/local/bin/backup-reestr.sh
cmp "$staged" /opt/reestr/app/ops/backup-reestr.sh
systemctl reset-failed reestr-backup
printf '%s\n' 'Scheduled and deployment backups now reserve disk space and discard incomplete storage archives.'
df -h /
REMOTE
