'use strict';
const assert=require('node:assert/strict'),crypto=require('node:crypto'),fs=require('node:fs');
const deps=name=>require(require.resolve(name,{paths:[process.cwd()]}));
assert.equal(process.env.APP_ENVIRONMENT,'sandbox');
require(process.cwd()+'/dist/src/common/sandbox-environment').assertSandboxConfiguration(process.env);
const db=new (deps('@prisma/client').PrismaClient)();
const bin='990000000092',phone='+77000000092',roles=['inspector','quality_control','admin'];
const origin='https://test.89-207-255-42.sslip.io';
async function run(){
 const [{name}]=await db.$queryRaw`SELECT current_database() AS name`;
 assert.equal(name,'reestr_test');
 assert.equal((await (await fetch(origin+'/api/v1/health')).json()).environment,'sandbox');
 const passwordHash=fs.readFileSync(0,'utf8');
 assert(/^\$2[ab]\$12\$[./A-Za-z0-9]{53}$/.test(passwordHash));
 await db.$transaction(async tx=>{
  const marker='sandbox.reviewer.first_login.992092';
  const user=await tx.user.findUniqueOrThrow({where:{phone},include:{memberships:{include:{organization:true}},roles:true}});
  assert.deepEqual(user.roles.map(r=>r.role),['inspection_org']);
  assert.deepEqual(user.memberships.map(m=>m.role).sort(),[...roles].sort());
  assert(user.memberships.every(m=>m.organization.bin===bin && m.organization.status==='active'));
  assert(await tx.auditLog.findFirst({where:{entityId:user.id,action:'sandbox.reviewer.created'}}));
  assert(!await tx.auditLog.findFirst({where:{entityId:user.id,action:marker}}));
  assert.equal((await tx.technicalSetting.findUniqueOrThrow({where:{key:'inspectorVideoIdentityEnabled'}})).value,false);
  const result=await tx.user.updateMany({where:{id:user.id,passwordVersion:user.passwordVersion,isBlocked:false},data:{passwordHash,mustChangePassword:true,passwordVersion:{increment:1},failedPasswordAttempts:0,passwordLockedUntil:null}});
  assert.equal(result.count,1);
  await tx.session.updateMany({where:{userId:user.id,revokedAt:null},data:{revokedAt:new Date()}});
  await tx.auditLog.create({data:{action:marker,entity:'user',entityId:user.id,metadata:{mustChangePassword:true}}});
 },{isolationLevel:'Serializable'});
 console.log('Sandbox first login configured');
}
run().catch(e=>{console.error(e.code||'sandbox guard failed');process.exitCode=1}).finally(()=>db.$disconnect());
