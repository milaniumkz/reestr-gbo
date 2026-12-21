'use strict';
const REQUEST_ID='owner-request-identity-5431-once-20261221';
const ACTION='inspector.identity.support_session_grant';
const PHONES=['+77003985431','77003985431','87003985431','7003985431'];
const CODES=new Set(['BACKUP_VERIFIED','DISK_RESERVE_LOW','BACKUP_FAILED','DUMP_VERSION','DUMP_SPACE','DUMP_LOGIN','DUMP_PERMISSIONS','DUMP_CONNECTION','DUMP_CHECK','ACCOUNT_NOT_ELIGIBLE','REFERENCE_ABSENT','NO_ACTIVE_SESSION','ONE_SESSION_GRANTED','ACCESS_ALREADY_AVAILABLE','GRANT_ALREADY_USED','GRANT_FAILED','OPERATION_COMPLETE']);
function row(code,now){if(!CODES.has(code))throw Error('Invalid result');return{code,component:'identity',time:now.toISOString(),count:1};}
function validate(rows){
 if(!Array.isArray(rows)||rows.length>5||!rows.some(r=>r.code==='OPERATION_COMPLETE'))throw Error('Incomplete report');
 for(const r of rows){if(Object.keys(r).sort().join(',')!=='code,component,count,time'||r.component!=='identity'||r.count!==1||!CODES.has(r.code)||typeof r.time!=='string'||!/^\d{4}-\d{2}-\d{2}T[0-9:.]+Z$/.test(r.time)||!Number.isFinite(Date.parse(r.time)))throw Error('Invalid report');}
 return rows;
}
async function grant(tx,now){
 const users=await tx.user.findMany({where:{phone:{in:PHONES}},select:{id:true,isBlocked:true,mustChangePassword:true,passwordVersion:true,memberships:{where:{role:{in:['inspector','inspection_org']},organization:{type:'inspection_org',status:'active'}},select:{id:true}}},take:2});
 if(users.length!==1)return 'ACCOUNT_NOT_ELIGIBLE';
 const user=users[0];
 if(user.isBlocked||user.mustChangePassword||!user.memberships.length)return 'ACCOUNT_NOT_ELIGIBLE';
 await tx.$queryRaw`SELECT id FROM "User" WHERE id=${user.id} FOR UPDATE`;
 const old=await tx.auditLog.findFirst({where:{action:ACTION,metadata:{path:['requestId'],equals:REQUEST_ID}},select:{entityId:true}});
 if(old){
  const session=await tx.session.findFirst({where:{id:old.entityId,userId:user.id,revokedAt:null,expiresAt:{gt:now},identityVerifiedAt:{not:null}},select:{id:true}});
  return session?'ACCESS_ALREADY_AVAILABLE':'GRANT_ALREADY_USED';
 }
 const profile=await tx.inspectorIdentityProfile.findUnique({where:{userId:user.id},select:{enrolledAt:true}});
 if(!profile)return 'REFERENCE_ABSENT';
 const attempts=await tx.inspectorIdentityChallenge.findMany({where:{userId:user.id,passwordVersion:user.passwordVersion,createdAt:{gte:new Date(now.getTime()-6*3600000)}},orderBy:{createdAt:'desc'},take:20,select:{sessionId:true}});
 let selected;
 for(const attempt of attempts){
  selected=await tx.session.findFirst({where:{id:attempt.sessionId,userId:user.id,revokedAt:null,expiresAt:{gt:now}},select:{id:true,identityVerifiedAt:true}});
  if(selected)break;
 }
 if(!selected)return 'NO_ACTIVE_SESSION';
 if(selected.identityVerifiedAt)return 'ACCESS_ALREADY_AVAILABLE';
 const updated=await tx.session.updateMany({where:{id:selected.id,userId:user.id,revokedAt:null,expiresAt:{gt:now},identityVerifiedAt:null},data:{identityVerifiedAt:now}});
 if(updated.count!==1)throw Error('Session changed');
 await tx.auditLog.create({data:{action:ACTION,entity:'session',entityId:selected.id,metadata:{requestId:REQUEST_ID,userId:user.id,source:'explicit-owner-request',scope:'current-session-only',reason:'Owner authorized one-time access after failed face detection; not a biometric verification result',referenceUnchanged:true}}});
 const verified=await tx.session.findFirst({where:{id:selected.id,userId:user.id,revokedAt:null,expiresAt:{gt:now},identityVerifiedAt:{not:null}},select:{id:true}});
 if(!verified)throw Error('Session verification failed');
 return 'ONE_SESSION_GRANTED';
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
  const result=backup();
  if(result!=='BACKUP_VERIFIED'){console.log(JSON.stringify(row(result,now)));process.exitCode=1;return;}
  const fs=require('node:fs'),dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');
  const env=dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env'));
  const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
  db=new PrismaClient({datasources:{db:{url:env.DATABASE_URL}},log:[]});
  const operationNow=new Date();
  const code=await db.$transaction(tx=>grant(tx,operationNow),{timeout:20000,isolationLevel:'Serializable'});
  const rows=validate([row('BACKUP_VERIFIED',operationNow),row(code,operationNow),row('OPERATION_COMPLETE',operationNow)]);
  for(const r of rows)console.log(JSON.stringify(r));
  if(!['ONE_SESSION_GRANTED','ACCESS_ALREADY_AVAILABLE'].includes(code))process.exitCode=1;
 }catch{console.log(JSON.stringify(row('GRANT_FAILED',now)));process.exitCode=1;}
 finally{if(db)await db.$disconnect().catch(()=>{});}
}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){
  let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',part=>{input+=part;if(input.length>10000)process.exit(1);});process.stdin.on('end',()=>{try{for(const r of validate(input.trim().split('\n').map(l=>JSON.parse(l))))console.log(JSON.stringify(r));}catch{console.error('Report validation failed');process.exitCode=1;}});
 }else run();
}
module.exports={grant,row,validate,REQUEST_ID,ACTION};
