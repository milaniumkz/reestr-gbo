#!/usr/bin/env bash
set -euo pipefail
mode="${1:-inspect}"
[[ "$mode" == inspect || "$mode" == apply ]]
server="${DEPLOY_USER:-root}@${DEPLOY_HOST:?}"
remote=$(ssh "$server" 'mktemp -d /tmp/reestr-owner-repair.XXXXXX')
trap 'ssh "$server" "rm -rf -- \"$remote\""' EXIT
scp ops/repair-1188-11088.cjs "$server:$remote/fix.cjs"
ssh "$server" "bash -s -- '$remote' '$mode'" <<'REMOTE'
set -euo pipefail
work="$1";mode="$2"
if [[ "$mode" == apply ]]; then
 APP_DIR=/opt/reestr/app BACKUP_SCOPE=database bash /opt/reestr/app/ops/backup-reestr.sh
fi
set -a
source /opt/reestr/app/backend/.env
set +a
node "$work/fix.cjs" "$mode"
REMOTE
