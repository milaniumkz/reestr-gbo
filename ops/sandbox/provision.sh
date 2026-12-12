#!/usr/bin/env bash
set -euo pipefail
umask 077
trap 'status=$?; echo "Sandbox setup stopped at line $LINENO (status $status)" >&2; exit "$status"' ERR
work="${1:?}"; op="${2:?}"; version="${3:?}"
[[ "$work" =~ ^/tmp/reestr-sandbox.[a-zA-Z0-9]+$ ]]
[[ "$op" == provision || "$op" == update || "$op" == verify ]]
[[ "$version" =~ ^[a-f0-9]{40}$ ]]
base=/opt/reestr-test
if [[ "$op" == verify ]]; then
 test -s "$base/private/backend.env"
 set -a; . "$base/private/backend.env"; set +a
 [[ "${APP_ENVIRONMENT:-}" == sandbox ]]
 cd "$base/app/backend"
 node "$work/ops/verify.cjs"
 exit
fi
for command in docker nginx certbot rsync fallocate mkfs.ext4 mount openssl; do command -v "$command" >/dev/null; done
required_free=6442450944
# An installed sandbox has already reserved its two-GiB data filesystem.
# Do not require that same allocation a second time when updating its code.
if [[ -f "$base/data.img" ]] && mountpoint -q "$base/data"; then
 existing_device=$(findmnt -n -o SOURCE --target "$base/data")
 if [[ $(losetup --noheadings --output BACK-FILE "$existing_device" | xargs) == "$base/data.img" ]] && [[ $(stat -c %s "$base/data.img") == 2147483648 ]]; then required_free=268435456; fi
fi
available_free=$(df -PB1 /opt | awk 'NR==2 {print $4}')
if [[ "$available_free" -le "$required_free" ]]; then echo "Insufficient sandbox staging space: available=$available_free required=$required_free" >&2; exit 1; fi
# The only production write is a verified backup and addition of a new vhost.
# Existing production files/services and the two full media snapshots are kept.
APP_DIR=/opt/reestr/app BACKUP_SCOPE=database bash /opt/reestr/app/ops/backup-reestr.sh
curl -fsS http://127.0.0.1:3000/api/v1/health > "$work/production-health-before.json"
id reestr-test >/dev/null 2>&1 || useradd --system --home /nonexistent --shell /usr/sbin/nologin reestr-test
install -d -m755 "$base" "$base/app"
install -d -m700 "$base/private"
install -d -m755 "$base/data"
if [[ ! -f "$base/data.img" ]]; then
 [[ -z $(find "$base/data" -mindepth 1 -maxdepth 1 -print -quit) ]]
 fallocate -l 2G "$base/data.img"
 chmod 600 "$base/data.img"
 mkfs.ext4 -E nodiscard -q -F "$base/data.img"
fi
if ! mountpoint -q "$base/data"; then mount -o loop,nodev,nosuid,noexec "$base/data.img" "$base/data"; fi
source_device=$(findmnt -n -o SOURCE --target "$base/data")
[[ $(losetup --noheadings --output BACK-FILE "$source_device" | xargs) == "$base/data.img" ]]
if ! grep -q '^/opt/reestr-test/data.img ' /etc/fstab; then printf '%s\n' '/opt/reestr-test/data.img /opt/reestr-test/data ext4 loop,nodev,nosuid,noexec,nofail 0 0' >> /etc/fstab; fi
for name in storage private logs monitor redis; do install -d -m750 -o reestr-test -g reestr-test "$base/data/$name"; done
python3 "$work/ops/configure.py"
chown root:reestr-test "$base/data/redis/redis.conf"
install -m644 "$work/ops/reestrtest.slice" /etc/systemd/system/
systemctl daemon-reload
systemctl start reestrtest.slice
if ! docker network inspect reestr-test-private >/dev/null 2>&1; then docker network create reestr-test-private >/dev/null; fi
if ! docker network inspect reestr-test-identity-private >/dev/null 2>&1; then docker network create --internal reestr-test-identity-private >/dev/null; fi
test "$(docker network inspect -f '{{.Internal}}' reestr-test-identity-private)" = true
if ! docker inspect reestr-test-postgres >/dev/null 2>&1; then
 docker pull postgres:16-alpine >/dev/null
 docker run -d --name reestr-test-postgres --restart=no --network reestr-test-private --cgroup-parent reestrtest.slice --memory 192m --cpus .25 --pids-limit 96 --oom-score-adj 800 --log-opt max-size=5m --log-opt max-file=2 -p 127.0.0.1:55432:5432 --env-file "$base/private/postgres.env" -v "$base/data/postgres:/var/lib/postgresql/data" postgres:16-alpine -c shared_buffers=32MB -c max_connections=25 >/dev/null
fi
if [[ $(docker inspect -f '{{.State.Running}}' reestr-test-postgres) != true ]]; then docker start reestr-test-postgres >/dev/null; fi
for attempt in {1..40}; do if docker exec reestr-test-postgres pg_isready -U postgres >/dev/null 2>&1; then break; fi; sleep 1; done
docker exec reestr-test-postgres pg_isready -U postgres >/dev/null
# SQL containing generated passwords is never printed to Actions or shell args.
if ! docker exec -i reestr-test-postgres psql -q -v ON_ERROR_STOP=1 -U postgres -d postgres < "$base/private/init.sql" > "$base/private/postgres-init.log" 2>&1; then echo 'Test database initialization failed; private log retained' >&2; exit 1; fi
rm -f "$base/private/init.sql"
if ! docker inspect reestr-test-redis >/dev/null 2>&1; then
 docker pull redis:7-alpine >/dev/null
 docker run -d --name reestr-test-redis --restart=no --network reestr-test-private --cgroup-parent reestrtest.slice --memory 64m --cpus .15 --pids-limit 48 --oom-score-adj 800 --log-opt max-size=5m --log-opt max-file=2 -p 127.0.0.1:6381:6379 --user "$(id -u reestr-test):$(id -g reestr-test)" -v "$base/data/redis:/data" redis:7-alpine redis-server /data/redis.conf >/dev/null
fi
if [[ $(docker inspect -f '{{.State.Running}}' reestr-test-redis) != true ]]; then docker start reestr-test-redis >/dev/null; fi
# Independent process of the exact already-deployed, immutable model image.
identity_image=$(docker inspect reestr-identity --format '{{.Image}}')
if docker inspect reestr-test-identity >/dev/null 2>&1 && [[ $(docker inspect -f '{{.Image}}' reestr-test-identity) != "$identity_image" ]]; then docker rm -f reestr-test-identity >/dev/null; fi
if ! docker inspect reestr-test-identity >/dev/null 2>&1; then
 docker run -d --name reestr-test-identity --restart=no --network reestr-test-identity-private --cgroup-parent reestrtest.slice --memory 768m --cpus 1 --pids-limit 128 --read-only --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,size=192m --oom-score-adj 800 --log-opt max-size=5m --log-opt max-file=2 "$identity_image" >/dev/null
fi
if [[ $(docker inspect -f '{{.State.Running}}' reestr-test-identity) != true ]]; then docker start reestr-test-identity >/dev/null; fi
identity_ip=$(docker inspect reestr-test-identity --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')
[[ "$identity_ip" =~ ^[0-9.]+$ ]]
ready=false
for attempt in {1..45}; do if curl -fsS --max-time 3 "http://$identity_ip:8080/health" > "$work/identity-health.json" 2>/dev/null; then if python3 - "$work/identity-health.json" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));assert v.get('ready') and v.get('liveness')
PY
 then ready=true;break;fi;fi;sleep 2;done
[[ "$ready" == true ]]
if [[ -d "$base/app/backend" && -s "$base/private/access.enc.json" ]]; then
 docker exec reestr-test-postgres pg_dump -U postgres -Fc reestr_test > "$base/private/before-update-$(date -u +%Y%m%dT%H%M%SZ).dump"
fi
systemctl stop reestr-test-backend reestr-test-admin >/dev/null 2>&1 || true
install -d -m755 "$base/app/ops"
install -m755 "$work/ops/containers.sh" "$base/app/ops/containers.sh"
for component in backend admin; do
 if [[ -f "$work/reuse-$component-dependencies" ]]; then
  test -d "$base/app/$component/node_modules"
  cmp "$work/$component/package-lock.json" "$base/app/$component/package-lock.json"
  rsync -a --delete --exclude node_modules "$work/$component/" "$base/app/$component/"
 else
  rsync -a --delete "$work/$component/" "$base/app/$component/"
 fi
done
install -d -m755 "$base/app/web"
rsync -a --delete --exclude downloads "$work/web/" "$base/app/web/"
python3 - "$base/app/web/manifest.json" <<'PYMANIFEST'
import json,sys
p=sys.argv[1];v=json.load(open(p));v.update(name='ЕРСИ ГБО — ТЕСТ',short_name='ЕРСИ ТЕСТ',id='/sandbox');open(p,'w').write(json.dumps(v,ensure_ascii=False))
PYMANIFEST
printf 'User-agent: *\nDisallow: /\n' > "$base/app/web/robots.txt"
# Files served by nginx and Node must be readable by their unprivileged users.
chmod -R a+rX "$base/app"
install -d -m750 -o reestr-test -g reestr-test "$base/app/admin/.next/cache"
printf '%s\n' "$version" > "$base/app/VERSION"
set -a; . "$base/private/backend.env"; set +a
 [[ "${APP_ENVIRONMENT:-}" == sandbox ]]
cd "$base/app/backend"
node -e 'require("./dist/src/common/sandbox-environment").assertSandboxConfiguration(process.env)'
./node_modules/.bin/prisma migrate deploy
if [[ "$op" == provision ]]; then node "$work/ops/seed.cjs" "$work/delivery-public-key"; fi
install -m644 "$work/ops/reestr-test-containers.service" /etc/systemd/system/
install -m644 "$work/ops/reestr-test-backend.service" /etc/systemd/system/
install -m644 "$work/ops/reestr-test-admin.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now reestr-test-containers reestr-test-backend reestr-test-admin >/dev/null
for attempt in {1..30}; do if curl -fsS http://127.0.0.1:3102/api/v1/health > "$work/test-health.json"; then break;fi;sleep 2;done
python3 - "$work/test-health.json" <<'PY'
import json,sys
assert json.load(open(sys.argv[1])).get('environment')=='sandbox'
PY
install -d -m755 /var/www/letsencrypt
if [[ ! -f /etc/letsencrypt/live/test.89-207-255-42.sslip.io/fullchain.pem ]]; then
 cat > /etc/nginx/sites-available/reestr-test <<'NGINX'
server {
 listen 80;
 server_name test.89-207-255-42.sslip.io;
 location /.well-known/acme-challenge/ { root /var/www/letsencrypt; }
 location / { return 404; }
}
NGINX
 ln -sfn /etc/nginx/sites-available/reestr-test /etc/nginx/sites-enabled/reestr-test
 nginx -t
 systemctl reload nginx
 (umask 022;certbot certonly --webroot -w /var/www/letsencrypt -d test.89-207-255-42.sslip.io --non-interactive --agree-tos --register-unsafely-without-email)
fi
cat > /etc/nginx/conf.d/reestr-test-identity.conf <<NGINX
server {
 listen 127.0.0.1:8095;
 server_name localhost;
 client_max_body_size 20m;
 location / { proxy_pass http://$identity_ip:8080; proxy_read_timeout 95s; }
}
NGINX
install -m644 "$work/ops/nginx.conf" /etc/nginx/sites-available/reestr-test
ln -sfn /etc/nginx/sites-available/reestr-test /etc/nginx/sites-enabled/reestr-test
nginx -t
systemctl reload nginx
curl -fsS https://ersigbo.kz/api/v1/health >/dev/null
node "$work/ops/verify.cjs"
echo 'Independent test environment ready; production backend and storage preserved'
