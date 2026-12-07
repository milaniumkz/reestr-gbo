#!/usr/bin/env bash
set -euo pipefail
# Uses synthetic intercepted APIs only. Never writes production records.
test_dir=$(mktemp -d)
python3 -m http.server 8797 --bind 127.0.0.1 --directory build/web >"$test_dir/http.log" 2>&1 &
server_pid=$!
trap 'kill "$server_pid" 2>/dev/null || true; rm -rf "$test_dir"' EXIT
export INSPECTION_TEST_ORIGIN=http://127.0.0.1:8797
for n in $(seq 1 50); do
  if curl -fsS "$INSPECTION_TEST_ORIGIN/" -o /dev/null; then break; fi
  sleep .1
done
kill -0 "$server_pid"
for name in native_photo_continuation draft_transport_retry server_drafts atomic_inspection_draft own_draft_priority inspection_error_preservation new_inspection_navigation inspection_destination draft_explicit_retry inspection_workspace_roles; do
  echo "Checking browser scenario: $name"
  timeout 120 node "scripts/browser/$name.test.cjs"
done
