#!/usr/bin/env bash
# Add only the review host's empty HTTP/ACME route and reject TLS until issued.
set -euo pipefail
umask 027
[[ "$(id -u)" == 0 ]]
test -f /opt/ersi-reviewer/VERSION
test ! -e /etc/ersi-reviewer/enabled
test -z "$(ss -H -lnt 'sport = :18327')"
host=review.89-207-255-42.sslip.io
site=/etc/nginx/sites-available/ersi-reviewer-sslip.conf
link=/etc/nginx/sites-enabled/ersi-reviewer-sslip.conf
[[ ! -e "$site" && ! -L "$site" && ! -e "$link" && ! -L "$link" ]]
config="$(nginx -T 2>/dev/null)"
grep -Fq '/etc/nginx/sites-enabled/*' <<<"$config"
if grep -Ei '^\s*server_name\s+[^;]*\breview\.89-207-255-42\.sslip\.io\b' <<<"$config" >/dev/null; then
  echo 'Reviewer hostname already exists in nginx; refusing to replace'; exit 1
fi
unset config
test -d /var/www/letsencrypt
health() { curl -fsS -o /dev/null --max-time 6 https://ersigbo.kz/api/v1/health; }
health
tmp="$(mktemp /tmp/ersi-reviewer-route.XXXXXXXXXX)"
failed() {
  rc=$?
  if ((rc)); then
    rm -f -- "$link" "$site"
    nginx -t >/dev/null 2>&1 && systemctl reload nginx
  fi
  rm -f -- "$tmp"
  exit "$rc"
}
trap failed EXIT
cat >"$tmp" <<'NGINX'
server {
    listen 80;
    server_name review.89-207-255-42.sslip.io;
    location ^~ /.well-known/acme-challenge/ {
        root /var/www/letsencrypt;
        default_type text/plain;
        try_files $uri =404;
    }
    location / { add_header X-ERSI-Review-Route disabled always; return 404; }
}
server {
    listen 443 ssl;
    server_name review.89-207-255-42.sslip.io;
    ssl_reject_handshake on;
}
NGINX
install -m0644 "$tmp" "$site"
ln -s "$site" "$link"
nginx -t
systemctl reload nginx
ready=0
for n in {1..10}; do
  headers="$(curl --noproxy '*' -sS -D - -o /dev/null --max-time 2 --resolve "$host:80:127.0.0.1" "http://$host/" | tr -d '\r' || true)"
  if grep -q '^HTTP/1.1 404' <<<"$headers" && grep -qi '^X-ERSI-Review-Route: disabled$' <<<"$headers" &&
       ! curl --noproxy '*' -ksS -o /dev/null --max-time 2 --resolve "$host:443:127.0.0.1" "https://$host/" 2>/dev/null; then
    ready=1; break
  fi
  sleep 1
done
((ready)) || { echo 'Reviewer HTTP marker and TLS gate not confirmed after reload'; exit 1; }
health
echo 'Reviewer hostname isolated: HTTP default 404, TLS blocked pending certificate, normal API healthy.'
