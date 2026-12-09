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
const db=new PrismaClient(),userId='aa85e2ef-998d-4e3a-a3c1-07f30d70f019',organizationId='716c5c26-dfe4-4dce-b9f8-32ce3cf8d85f';
const identityHash='1b57c30ce183df2a43a639d7c9e35cdb3583507712a86267fc99d3f7e7429a4d';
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
  await tx.userRole.upsert({where:{userId_role:{userId,role:'inspection_org'}},update:{},create:{userId,role:'inspection_org'}});
  await tx.organizationMember.upsert({where:{organizationId_userId_role:{organizationId,userId,role:'quality_control'}},update:{},create:{organizationId,userId,role:'quality_control'}});
  await tx.user.update({where:{id:userId},data:{passwordHash:INITIAL_PASSWORD_HASH,mustChangePassword:true,passwordVersion:{increment:1},passwordChangedAt:new Date(),failedPasswordAttempts:0,passwordLockedUntil:null}});
  const revoked=await tx.session.updateMany({where:{userId,revokedAt:null},data:{revokedAt:new Date()}});
  await tx.passwordRecovery.updateMany({where:{userId,usedAt:null},data:{usedAt:new Date()}});
  await tx.passwordRecoveryRequest.updateMany({where:{userId,status:'pending'},data:{status:'completed'}});
  const after=await tx.user.findUniqueOrThrow({where:{id:userId},include:{memberships:true}});
  check(after.phone===user.phone&&after.fullName===user.fullName&&after.mustChangePassword&&after.passwordHash===INITIAL_PASSWORD_HASH&&after.passwordVersion===user.passwordVersion+1);
  check(after.memberships.some(m=>m.organizationId===organizationId&&m.role==='quality_control'));
  check(before.every(m=>after.memberships.some(n=>n.id===m.id&&n.organizationId===m.organizationId&&n.role===m.role)));
  await tx.auditLog.create({data:{action:'support.employee.access.reset',entity:'user',entityId:userId,metadata:{source:'owner-authorized-quality-access',organizationId,role:'quality_control',mustChangePassword:true,sessionsRevoked:revoked.count}}});
  return {qualityAccessReady:true,mustChangePassword:true,oldSessionsRevoked:revoked.count,existingMembershipsPreserved:true};
 },{timeout:30000});
 console.log(JSON.stringify(result));
})().catch(()=>{console.error('Requested quality account reset failed; no partial account changes committed');process.exitCode=1}).finally(()=>db.$disconnect());
JS
REMOTE
