'use strict';
const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const {encrypt}=require('./envelope.cjs');
const {PrismaClient}=require(require.resolve('@prisma/client',{paths:[process.cwd()]}));
const bcrypt=require(require.resolve('bcryptjs',{paths:[process.cwd()]}));
const ts=require(require.resolve('typescript',{paths:[process.cwd()]}));
const db=new PrismaClient(),base='/opt/reestr-test';
(async()=>{
 const u=new URL(process.env.DATABASE_URL||'');
 if(process.env.APP_ENVIRONMENT!=='sandbox'||u.hostname!=='127.0.0.1'||u.port!=='55432'||u.pathname!=='/reestr_test'||u.username!=='reestr_test')throw Error('Only the isolated test database may be seeded');
 const [{name}]=await db.$queryRaw`SELECT current_database() AS name`;
 if(name!=='reestr_test')throw Error('Wrong database');
 const delivery=path.join(base,'private/access.enc.json');
 const keyFile=process.argv[2];
 if(fs.existsSync(delivery)){
  if(keyFile&&crypto.createHash('sha256').update(Buffer.from(fs.readFileSync(keyFile,'utf8').trim(),'base64').toString()).digest('hex')!==JSON.parse(fs.readFileSync(delivery)).fingerprint)throw Error('Initial delivery belongs to another key; passwords were not reset');
  console.log('Existing sandbox data and account passwords preserved');return;
 }
 if(!keyFile||await db.user.count()!==0)throw Error('Initial provisioning requires an empty sandbox and a delivery key');
 const password='GboTest-'+crypto.randomBytes(15).toString('base64url');
 const accounts=[
  {phone:'+77750454945',name:'Администратор тестового контура',roles:['super_admin'],members:[]},
  {phone:'+77000000011',name:'Тестовый инспектор 1',roles:['inspection_org'],members:['inspector']},
  {phone:'+77000000012',name:'Тестовый инспектор 2',roles:['inspection_org'],members:['inspector']},
  {phone:'+77000000013',name:'Тестовый отдел качества',roles:['inspection_org'],members:['quality_control']},
  {phone:'+77000000014',name:'Тестовый руководитель',roles:['inspection_org'],members:['admin']},
  {phone:'+77000000015',name:'Тестовый сотрудник — три роли',roles:['inspection_org'],members:['inspector','quality_control','admin']},
 ];
 const hash=await bcrypt.hash(password,12),bin='990000000001';
 const pem=Buffer.from(fs.readFileSync(keyFile,'utf8').trim(),'base64').toString();
 const envelope=encrypt({url:'https://test.89-207-255-42.sslip.io',adminUrl:'https://test.89-207-255-42.sslip.io/admin/',bin,password,accounts:accounts.map(({phone,name,members})=>({phone,name,roles:members.length?members:['super_admin']}))},pem);
 // Reuse the reference dictionaries from the same source, without executing the
 // general demo seed or reading/copying production people, sessions or records.
 const ast=ts.createSourceFile('seed.ts',fs.readFileSync(path.join(process.cwd(),'prisma/seed.ts'),'utf8'),ts.ScriptTarget.Latest,true);
 const dictionaries={};
 function visit(n){if(ts.isVariableDeclaration(n)&&['sharedGboBrands','cylinderManufacturers'].includes(n.name.getText(ast))){if(!n.initializer||!ts.isArrayLiteralExpression(n.initializer)||!n.initializer.elements.every(ts.isStringLiteral))throw Error('Reference dictionary must be static');dictionaries[n.name.getText(ast)]=n.initializer.elements.map(v=>v.text);}ts.forEachChild(n,visit);}visit(ast);
 if(!dictionaries.sharedGboBrands?.length||!dictionaries.cylinderManufacturers?.length)throw Error('Reference dictionaries unavailable');
 await db.$transaction(async tx=>{
  const org=await tx.organization.create({data:{type:'inspection_org',status:'active',bin,name:'ТЕСТОВЫЙ ИО — проверка черновиков',region:'Астана',address:'Тестовая организация',accreditationValidFrom:new Date('2026-01-01'),accreditationValidUntil:new Date('2030-12-31')}});
  let admin;const inspectors=[];
  for(const a of accounts){const user=await tx.user.create({data:{phone:a.phone,fullName:a.name,passwordHash:hash,mustChangePassword:false,roles:{create:a.roles.map(role=>({role}))}}});if(a.roles.includes('super_admin'))admin=user;if(a.members.length===1&&a.members[0]==='inspector')inspectors.push(user);
   for(const role of a.members)await tx.organizationMember.create({data:{userId:user.id,organizationId:org.id,role}});
  }
  for(const [index,user] of inspectors.entries()){const id=crypto.randomUUID();await tx.inspectionDraft.create({data:{id,userId:user.id,organizationId:org.id,fields:{localDraftId:id,organizationId:org.id,screen:15,inspectionCertificateNumber:String(900001+index),ownerKind:'individual',ownerName:'Тестовый владелец — черновик '+(index+1),ownerAddress:'Тестовый адрес',inspectionIssuedAt:new Date().toISOString().slice(0,10)}}});}
  await tx.balance.create({data:{organizationId:org.id,amount:10000000,currency:'KZT'}});
  await tx.tariff.createMany({data:[{code:'inspection_single',name:'Одна инспекция ТС',amount:2500,periodDays:730},{code:'org_monthly',name:'Месячный пакет ИО',amount:45000,periodDays:30}]});
  const data=[];for(const type of ['reducer','control_unit'])for(const name of dictionaries.sharedGboBrands)data.push({type,name});for(const name of dictionaries.cylinderManufacturers)data.push({type:'cylinder_manufacturer',name});await tx.gboEquipmentItem.createMany({data,skipDuplicates:true});
  await tx.technicalSetting.create({data:{key:'inspectorVideoIdentityEnabled',value:false,updatedBy:admin.id,reason:'Owner requested temporary video verification pause only in the sandbox'}});
  await tx.auditLog.create({data:{actorId:admin.id,action:'sandbox.initialized',entity:'organization',entityId:org.id,metadata:{productionDataCopied:false,independentDatabase:true}}});
 });
 fs.writeFileSync(delivery,JSON.stringify(envelope),{mode:0o600,flag:'wx'});
 console.log('Clean sandbox ready: six accounts, two inspectors, quality, manager and three-role employee; no production data copied');
})().catch(()=>{console.error('Sandbox seed failed; inspect only the private sandbox state. No password reset performed.');process.exitCode=1;}).finally(()=>db.$disconnect());
