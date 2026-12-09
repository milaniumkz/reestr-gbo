#!/usr/bin/env bash
set -euo pipefail
ssh "${DEPLOY_USER:-root}@${DEPLOY_HOST:?}" 'bash -se' <<'REMOTE'
set -euo pipefail
APP_DIR=/opt/reestr/app BACKUP_SCOPE=database bash /opt/reestr/app/ops/backup-reestr.sh
set -a
source /opt/reestr/app/backend/.env
set +a
cd /opt/reestr/app/backend
node <<'JS'
const {PrismaClient}=require('@prisma/client'),{createHash}=require('node:crypto');
const {INITIAL_PASSWORD_HASH}=require('./dist/src/auth/initial-password');
const db=new PrismaClient(),userId='54119441-e58c-452f-8b74-22fc8ff62d46',organizationId='716c5c26-dfe4-4dce-b9f8-32ce3cf8d85f';
const identityHash='5bd0a7613ecb1023017de8a98d5e886a14ada80e31f0fd7780ea3b65309aab73';
const check=ok=>{if(!ok)throw Error('Account scope verification failed')};
(async()=>{
 check(process.env.APP_ENVIRONMENT!=='sandbox');
 check(typeof INITIAL_PASSWORD_HASH==='string'&&INITIAL_PASSWORD_HASH.startsWith('$2b$12$'));
 const result=await db.$transaction(async tx=>{
  await tx.$queryRaw`SELECT id FROM "User" WHERE id=${userId} FOR UPDATE`;
  const user=await tx.user.findUniqueOrThrow({where:{id:userId}}),org=await tx.organization.findUniqueOrThrow({where:{id:organizationId}});
  check(createHash('sha256').update(user.fullName+'|'+user.phone).digest('hex')===identityHash);
  check(!user.isBlocked&&org.type==='inspection_org'&&org.status==='active');
  const before=await tx.organizationMember.findMany({where:{userId}});
  const roles=await tx.userRole.findMany({where:{userId}});
  await tx.user.update({where:{id:userId},data:{passwordHash:INITIAL_PASSWORD_HASH,mustChangePassword:true,passwordVersion:{increment:1},passwordChangedAt:new Date(),failedPasswordAttempts:0,passwordLockedUntil:null}});
  const revoked=await tx.session.updateMany({where:{userId,revokedAt:null},data:{revokedAt:new Date()}});
  await tx.passwordRecovery.updateMany({where:{userId,usedAt:null},data:{usedAt:new Date()}});
  await tx.passwordRecoveryRequest.updateMany({where:{userId,status:'pending'},data:{status:'completed'}});
  const after=await tx.user.findUniqueOrThrow({where:{id:userId},include:{memberships:true,roles:true}});
  check(after.phone===user.phone&&after.fullName===user.fullName&&after.mustChangePassword&&after.passwordHash===INITIAL_PASSWORD_HASH&&after.passwordVersion===user.passwordVersion+1);
  check(after.memberships.length===before.length);
  check(after.roles.length===roles.length&&roles.every(r=>after.roles.some(n=>n.id===r.id&&n.role===r.role)));
  check(before.every(m=>after.memberships.some(n=>n.id===m.id&&n.organizationId===m.organizationId&&n.role===m.role)));
  await tx.auditLog.create({data:{action:'support.employee.access.reset',entity:'user',entityId:userId,metadata:{source:'owner-authorized-password-reset',organizationId,mustChangePassword:true,sessionsRevoked:revoked.count}}});
  return {passwordResetReady:true,mustChangePassword:true,oldSessionsRevoked:revoked.count,existingMembershipsPreserved:true};
 },{timeout:30000});
 console.log(JSON.stringify(result));
})().catch(()=>{console.error('Requested password reset failed; no partial account changes committed');process.exitCode=1}).finally(()=>db.$disconnect());
JS
REMOTE
