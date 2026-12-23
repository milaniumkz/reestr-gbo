'use strict';
const assert=require('node:assert/strict'),crypto=require('node:crypto'),fs=require('node:fs');
const {encrypt}=require('./envelope.cjs');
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
 const password=crypto.randomBytes(15).toString('base64url');
 const envelope=encrypt({bin,phone,password},fs.readFileSync(process.argv[2],'utf8'));
 const passwordHash=await deps('bcryptjs').hash(password,12);
 await db.$transaction(async tx=>{
  const org=await tx.organization.create({data:{bin,name:'ТЕСТОВЫЙ ИО — проверяющий',type:'inspection_org',status:'active',region:'Астана',address:'Учебный контур',accreditationValidFrom:new Date('2026-01-01'),accreditationValidUntil:new Date('2030-12-31')}});
  const user=await tx.user.create({data:{phone,fullName:'Проверяющий — учебный кабинет',passwordHash,mustChangePassword:false,roles:{create:[{role:'inspection_org'}]},memberships:{create:roles.map(role=>({role,organizationId:org.id}))}},include:{memberships:true,roles:true}});
  assert.deepEqual(user.memberships.map(m=>m.role).sort(),[...roles].sort());
  assert(user.memberships.every(m=>m.organizationId===org.id));
  assert.deepEqual(user.roles.map(r=>r.role),['inspection_org']);
  await tx.balance.create({data:{organizationId:org.id,amount:10000000,currency:'KZT'}});
  await tx.auditLog.create({data:{action:'sandbox.reviewer.created',entity:'user',entityId:user.id,metadata:{roles,organizationId:org.id}}});
 });
 console.log(JSON.stringify(envelope));
}
run().catch(e=>{console.error(e.code||'Sandbox setup failed');process.exitCode=1}).finally(()=>db.$disconnect());
