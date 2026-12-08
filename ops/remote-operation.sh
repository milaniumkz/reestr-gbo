#!/usr/bin/env bash
set -euo pipefail

OPERATION="${1:?operation is required}"
DEPLOY_HOST="${DEPLOY_HOST:?DEPLOY_HOST is required}"
DEPLOY_USER="${DEPLOY_USER:-root}"
APP_DIR="${APP_DIR:-/opt/reestr/app}"
SERVER="${DEPLOY_USER}@${DEPLOY_HOST}"

case "$OPERATION" in
  status)
    ssh "$SERVER" "set -e; echo VERSION; cat '${APP_DIR}/VERSION' 2>/dev/null || true; echo SERVICES; systemctl --no-pager --full status reestr-backend reestr-admin | sed -n '1,80p'; echo HEALTH; curl -fsS http://127.0.0.1:3000/api/v1/health || true"
    ;;
  logs)
    ssh "$SERVER" 'bash -se' <<'REMOTE'
free -m
df -h /opt
systemctl is-active reestr-backend reestr-admin reestr-test-backend reestr-test-admin || true
curl --max-time 5 -s -o /dev/null -w 'Production local health HTTP %{http_code}\n' http://127.0.0.1:3000/api/v1/health || true
set -a
source /opt/reestr/app/backend/.env
set +a
cd /opt/reestr/app/backend
node <<'JS'
const {PrismaClient}=require('@prisma/client');
(async()=>{const db=new PrismaClient();try{
const events=await db.technicalEvent.findMany({where:{createdAt:{gte:new Date('2026-12-08T08:35:00Z')},OR:[{result:{not:'success'}},{severity:'error'}]},orderBy:{createdAt:'desc'},take:500,select:{result:true,severity:true,details:true}});
const counts={};for(const e of events){const d=e.details||{};const code=String(d.code||d.errorCode||'unspecified').replace(/[^A-Z_]/g,'').slice(0,48)||'unspecified';const status=Number(d.statusCode||d.status)||0;const message=String(d.message||d.error||'');const reason=['DRAFT_IN_USE','DRAFT_LEASE_REQUIRED','Черновик сейчас редактирует','Откройте общий черновик','Черновик изменён','Не удалось сохранить','Войдите заново'].find(x=>message.includes(x))||'other';const k=[e.result,e.severity,status,code,reason,Object.keys(d).sort().join(',')].join('/');counts[k]=(counts[k]||0)+1;}
console.log(JSON.stringify({eventStatusCounts:counts}));
const drafts=await db.inspectionDraft.findMany({where:{userId:'26cb4109-ca37-4d61-ac46-c47ab1f71b42'},orderBy:{updatedAt:'desc'},take:1,select:{version:true,files:true}});
console.log(JSON.stringify({latestDraftExists:drafts.length===1,version:drafts[0]?.version,storedFileCount:Object.keys(drafts[0]?.files||{}).length}));
}finally{await db.$disconnect()}})().catch(()=>{console.error('Diagnostic query failed');process.exit(1)});
JS
python3 - <<'PYCOUNTS'
import re,json,collections
counts=collections.Counter()
with open('/var/log/nginx/access.log') as f:
 for line in f:
  if '/inspection-drafts/b5e10647-f203-4ba6-b475-598a11bcc8f5' not in line:continue
  m=re.search(r'"(GET|POST|PUT) [^ ]+ HTTP/[^" ]+" (\d{3})',line)
  if m:
   suffix='file' if '/files/' in line else ('heartbeat' if '/heartbeat' in line else ('claim' if '/claim' in line else ('release' if '/release' in line else 'fields')))
   counts[m[1]+'/'+suffix+'/'+m[2]]+=1
print(json.dumps({'draftHttpStatusCounts':dict(counts)}))
PYCOUNTS
REMOTE
    ;;
  restart)
    ssh "$SERVER" "systemctl restart reestr-backend reestr-admin && systemctl reload nginx && curl -fsS http://127.0.0.1:3000/api/v1/health"
    ;;
  rollback)
    ssh "$SERVER" "set -euo pipefail; previous=\$(ls -1dt /opt/reestr/releases/* 2>/dev/null | sed -n '2p'); test -n \"\$previous\"; rsync -a --delete \"\$previous/backend/\" '${APP_DIR}/backend/'; rsync -a --delete \"\$previous/admin/\" '${APP_DIR}/admin/'; rsync -a --delete \"\$previous/ops/\" '${APP_DIR}/ops/'; rsync -a --delete \"\$previous/build/web/\" '${APP_DIR}/build/web/'; systemctl restart reestr-backend reestr-admin; systemctl reload nginx; echo \"Rolled back to \$previous\""
    ;;
  *)
    echo "Unsupported operation: $OPERATION" >&2
    exit 2
    ;;
esac
