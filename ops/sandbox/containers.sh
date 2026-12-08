#!/usr/bin/env bash
set -euo pipefail
# This service starts after the dedicated filesystem is mounted. Docker must
# never auto-start these bind mounts against an unmounted empty host directory.
mountpoint -q /opt/reestr-test/data
names=(reestr-test-postgres reestr-test-redis reestr-test-identity)
for name in "${names[@]}"; do docker start "$name" >/dev/null; done
while true; do
 sleep 5
 for name in "${names[@]}"; do
  if [[ $(docker inspect -f '{{.State.Running}}' "$name") != true ]]; then docker start "$name" >/dev/null; fi
 done
done
