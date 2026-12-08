#!/usr/bin/env bash
set -euo pipefail
server="${DEPLOY_USER:-root}@${DEPLOY_HOST:?}"
op="${SANDBOX_OPERATION:?}"
[[ "$op" == provision || "$op" == update || "$op" == verify ]]
remote=$(ssh "$server" 'mktemp -d /tmp/reestr-sandbox.XXXXXX')
[[ "$remote" =~ ^/tmp/reestr-sandbox.[a-zA-Z0-9]+$ ]]
trap 'ssh "$server" "rm -rf -- \"$remote\""' EXIT
rsync -az ops/sandbox/ "$server:$remote/ops/"
if [[ "$op" != verify ]]; then
 rsync -az --exclude node_modules --exclude .env --exclude '.env.*' --exclude dist backend/ "$server:$remote/backend/"
 rsync -az backend/dist/ "$server:$remote/backend/dist/"
 # Use independent dependency copies; never hardlink mutable production files.
 rsync -az build/web/ "$server:$remote/web/"
 rsync -az backend/node_modules/ "$server:$remote/backend/node_modules/"
 rsync -az --exclude .env --exclude '.env.*' --exclude node_modules --exclude .next admin/ "$server:$remote/admin/"
 rsync -az --exclude cache admin/.next/ "$server:$remote/admin/.next/"
 rsync -az admin/node_modules/ "$server:$remote/admin/node_modules/"
fi
if [[ "$op" == provision ]]; then
 [[ "$SANDBOX_DELIVERY_PUBLIC_KEY" =~ ^[A-Za-z0-9+/=]+$ ]]
 printf '%s' "$SANDBOX_DELIVERY_PUBLIC_KEY" | ssh "$server" "umask 077; cat > '$remote/delivery-public-key'"
fi
ssh "$server" bash "$remote/ops/provision.sh" "$remote" "$op" "$(git rev-parse HEAD)"
if [[ "$op" == provision ]]; then
 scp "$server:/opt/reestr-test/private/access.enc.json" "$RUNNER_TEMP/test-environment-access.enc.json"
fi
