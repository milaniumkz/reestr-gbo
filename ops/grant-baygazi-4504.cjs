const {PrismaClient,Prisma}=require('@prisma/client');
const bcrypt=require('bcryptjs');
const db=new PrismaClient();
const id='fd0aa85c-1031-4cd9-87eb-00a7c504a31e',org='716c5c26-dfe4-4dce-b9f8-32ce3cf8d85f';
const operationId='baygazi-4504-three-roles-20261204';
(async()=>{
 const hash=Prisma.dmmf.datamodel.models.find(m=>m.name==='User').fields.find(f=>f.name==='passwordHash').default;
 if(!await bcrypt.compare('123456',hash))throw Error('Unexpected temporary password policy');
 await db.$transaction(async tx=>{
  await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${id},1))`;
  const user=await tx.user.findUniqueOrThrow({where:{id}}),organization=await tx.organization.findUniqueOrThrow({where:{id:org}});
  if(user.phone!=='+77052574504'||user.isBlocked||organization.bin!=='220340010835'||organization.type!=='inspection_org'||organization.status!=='active')throw Error('Account scope mismatch');
  if(await tx.auditLog.findFirst({where:{entityId:id,action:'support.account.configure',metadata:{path:['operationId'],equals:operationId}}})){console.log('Already applied; no password changes');return;}
  const roles=await tx.organizationMember.findMany({where:{userId:id,organizationId:org},select:{role:true}});
  if(!roles.some(m=>m.role==='inspector'))throw Error('Expected existing inspector membership');
  for(const role of ['inspector','quality_control','admin'])await tx.organizationMember.upsert({where:{organizationId_userId_role:{organizationId:org,userId:id,role}},update:{},create:{organizationId:org,userId:id,role}});
  await tx.userRole.upsert({where:{userId_role:{userId:id,role:'inspection_org'}},update:{},create:{userId:id,role:'inspection_org'}});
  await tx.user.update({where:{id},data:{passwordHash:hash,mustChangePassword:true,passwordVersion:{increment:1},failedPasswordAttempts:0,passwordLockedUntil:null}});
  const sessions=await tx.session.updateMany({where:{userId:id,revokedAt:null},data:{revokedAt:new Date()}});
  await tx.passwordRecovery.updateMany({where:{userId:id,usedAt:null},data:{usedAt:new Date()}});
  await tx.passwordRecoveryRequest.updateMany({where:{userId:id,status:'pending'},data:{status:'completed'}});
  await tx.auditLog.create({data:{actorId:'5e0944a8-f163-48c2-a62f-efff903e420b',action:'support.account.configure',entity:'user',entityId:id,metadata:{operationId,organizationId:org,previousRoles:roles.map(m=>m.role),roles:['inspector','quality_control','admin'],mustChangePassword:true,revokedSessions:sessions.count,reason:'Owner requested three Baygazi roles and temporary-password reset'}}});
 });
 const user=await db.user.findUniqueOrThrow({where:{id},select:{mustChangePassword:true,memberships:{where:{organizationId:org},select:{role:true}}}});
 console.log(JSON.stringify({userId:id,organizationId:org,...user,activeSessions:await db.session.count({where:{userId:id,revokedAt:null,expiresAt:{gt:new Date()}}})}));
})().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>db.$disconnect());
