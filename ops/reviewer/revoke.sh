#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ "$(id -u)" == 0 ]]
mode="${1:?expected exercise or revoke}"
case "$mode" in exercise|revoke) ;; *) exit 2;; esac
test -f /opt/ersi-reviewer/VERSION
flag=/etc/ersi-reviewer/enabled
saved=/etc/ersi-reviewer/enabled.exercise
test -f "$flag" && test ! -L "$flag" && test ! -e "$saved"
exec 9>/run/lock/ersi-reviewer-access.lock
flock -n 9
health() { curl -fsS -o /dev/null --max-time 6 https://ersigbo.kz/api/v1/health; }
health
if [[ "$mode" == revoke ]]; then
  rm -- "$flag"
  systemctl disable --now ersi-reviewer
  health
  echo 'Reviewer account revoked; production API healthy.'
  exit
fi
restore() {
  local status=$?
  trap - EXIT
  if test -f "$saved"; then
    mv -- "$saved" "$flag"
    systemctl restart ersi-reviewer || exit 1
  fi
  health || exit 1
  exit "$status"
}
trap restore EXIT
trap 'exit 1' TERM INT HUP
mv -- "$flag" "$saved"
echo 'Reviewer temporarily disabled for external acceptance.'
sleep 40
echo 'Closing exercise; restoring reviewer with all previous sessions discarded.'
