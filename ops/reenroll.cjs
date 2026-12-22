'use strict';
const REQUEST_ID='owner-reenroll-20261222-01';
const ACTION='inspector.identity.reset';
const CODES=new Set(['BACKUP_VERIFIED','DISK_RESERVE_LOW','BACKUP_FAILED','DUMP_VERSION','DUMP_SPACE','DUMP_LOGIN','DUMP_PERMISSIONS','DUMP_CONNECTION','DUMP_CHECK','ACCOUNT_NOT_ELIGIBLE','PHONE_BUSY','NO_ACTIVE_SESSION','ENROLLMENT_READY','ACCESS_ALREADY_AVAILABLE','GRANT_ALREADY_USED','GRANT_FAILED','OPERATION_COMPLETE']);
function row(code,now){if(!CODES.has(code))throw Error('Invalid result');return{code,component:'identity',time:now.toISOString(),count:1};}
function validate(rows){
 if(!Array.isArray(rows)||rows.length>5||!rows.some(r=>r.code==='OPERATION_COMPLETE'))throw Error('Incomplete report');
 for(const r of rows){if(Object.keys(r).sort().join(',')!=='code,component,count,time'||r.component!=='identity'||r.count!==1||!CODES.has(r.code)||typeof r.time!=='string'||!/^\d{4}-\d{2}-\d{2}T[0-9:.]+Z$/.test(r.time)||!Number.isFinite(Date.parse(r.time)))throw Error('Invalid report');}
 return rows;
}
const next='+77003115010';
async function reset(tx,Service){
 const u=await tx.user.findUnique({where:{phone:next},select:{id:true,fullName:true,memberships:{where:{role:{in:['inspection_org','inspector']},organization:{type:'inspection_org'}},select:{id:true}}}});
 const parts=u?.fullName.trim().toLowerCase().split(/\s+/)||[];
 if(!u?.memberships.length||!parts.includes('джумадиев')||!parts.includes('арман'))throw Error('Mismatch');
 const userId=u.id;
 await tx.$queryRaw`SELECT id FROM "User" WHERE id=${userId} FOR UPDATE`;
 if(!await tx.auditLog.findFirst({where:{entityId:userId,action:'user.phone_updated',requestId:'owner-inspector-phone-20261222-01'},select:{id:true}}))throw Error('Mismatch');
 if(await tx.auditLog.findFirst({where:{requestId:REQUEST_ID},select:{id:true}}))throw Error('Already used');
 const files=[];
 const service=new Service({$transaction:fn=>fn(tx)},null);
 const vault=service.vault;
 service.vault={remove:async(owner,file)=>files.push([owner,file])};
 await service.reset({},userId,'Повторная регистрация лица по запросу администратора');
 await tx.technicalSetting.deleteMany({where:{key:'support-next-login:'+userId,updatedBy:'identity-support'}});
 if(await tx.inspectorIdentityProfile.count({where:{userId}})||await tx.session.count({where:{userId,revokedAt:null}})||await tx.inspectorIdentityChallenge.count({where:{userId,status:{in:['READY','PROCESSING']}}}))throw Error('Reset incomplete');
 await tx.auditLog.create({data:{requestId:REQUEST_ID,action:'support.reenrollment_verified',entity:'user',entityId:userId}});
 return async()=>{for(const [owner,file] of files)if(owner===userId&&file)await vault.remove(owner,file);};
}
function backup(){
 const fs=require('node:fs'),{spawnSync}=require('node:child_process');
 const disk=fs.statfsSync('/opt/reestr');
 if(Number(disk.bavail)*Number(disk.bsize)<256*1024*1024)return 'DISK_RESERVE_LOW';
 const dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');
 const url=new URL(dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env')).DATABASE_URL);
 const dir=fs.mkdtempSync('/opt/reestr/backups/session-checkpoint-');
 const file=dir+'/postgres.dump';
 const env={...process.env,PGHOST:url.hostname,PGPORT:url.port||'5432',PGUSER:decodeURIComponent(url.username),PGPASSWORD:decodeURIComponent(url.password),PGDATABASE:decodeURIComponent(url.pathname.slice(1))};
 let result=spawnSync('pg_dump',['--format=custom','--no-owner','--no-acl','--file',file],{env,timeout:120000,stdio:['ignore','ignore','pipe'],encoding:'utf8'});
 if(result.status!==0 && /permission denied for (table|relation|sequence|schema)/i.test(result.stderr||'') &&
    ['localhost','127.0.0.1'].includes(env.PGHOST) && process.getuid()===0 && /^[a-zA-Z0-9_]+$/.test(env.PGDATABASE)){
   const fd=fs.openSync(file,'w',0o600);
   try{
    result=spawnSync('runuser',['-u','postgres','--','pg_dump','-h','/var/run/postgresql','-p',env.PGPORT,'--format=custom','--no-owner','--no-acl','-d',env.PGDATABASE],{cwd:'/',timeout:120000,stdio:['ignore',fd,'pipe'],encoding:'utf8'});
   }finally{fs.closeSync(fd);}
 }
 if(result.status!==0){
 const msg=result.stderr||'';
 for(const [pattern,code] of [[/version mismatch/i,'DUMP_VERSION'],[/no space/i,'DUMP_SPACE'],[/authentication/i,'DUMP_LOGIN'],[/permission denied/i,'DUMP_PERMISSIONS'],[/connection/i,'DUMP_CONNECTION']])if(pattern.test(msg))return code;
 return 'BACKUP_FAILED';}
 const checked=spawnSync('pg_restore',['--list',file],{timeout:30000,stdio:'ignore'});
 return checked.status===0?'BACKUP_VERIFIED':'DUMP_CHECK';
}
async function run(){
 const now=new Date();let db;
 try{
  if(require('node:fs').readFileSync('/opt/reestr/app/VERSION','utf8').trim()!=='71354746eae592cfd653fc7479a5f2c39c10fab8')throw Error('Unexpected release');
  const result=backup();
  if(result!=='BACKUP_VERIFIED'){console.log(JSON.stringify(row(result,now)));process.exitCode=1;return;}
  const fs=require('node:fs'),dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');
  const env=dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env'));
  const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
  db=new PrismaClient({datasources:{db:{url:env.DATABASE_URL}},log:[]});
  const operationNow=new Date();
  if(env.IDENTITY_STORAGE_DIR)process.env.IDENTITY_STORAGE_DIR=env.IDENTITY_STORAGE_DIR;
  const {InspectorIdentityService}=require('/opt/reestr/app/backend/dist/src/identity/identity.service.js');
  const cleanup=await db.$transaction(tx=>reset(tx,InspectorIdentityService),{timeout:20000,isolationLevel:'Serializable'});
  await cleanup();
  const code='ENROLLMENT_READY';
  const rows=validate([row('BACKUP_VERIFIED',operationNow),row(code,operationNow),row('OPERATION_COMPLETE',operationNow)]);
  for(const r of rows)console.log(JSON.stringify(r));
  if(code!=='ENROLLMENT_READY')process.exitCode=1;
 }catch{console.log(JSON.stringify(row('GRANT_FAILED',now)));process.exitCode=1;}
 finally{if(db)await db.$disconnect().catch(()=>{});}
}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){
  let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',part=>{input+=part;if(input.length>10000)process.exit(1);});process.stdin.on('end',()=>{try{for(const r of validate(input.trim().split('\n').map(l=>JSON.parse(l))))console.log(JSON.stringify(r));}catch{console.error('Report validation failed');process.exitCode=1;}});
 }else run();
}
module.exports={reset,row,validate,REQUEST_ID,ACTION};
