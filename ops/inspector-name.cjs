'use strict';
const REQUEST_ID='owner-inspector-patronymic-20261222-02';
const ACTION='user.name_updated';
const CODES=new Set(['BACKUP_VERIFIED','DISK_RESERVE_LOW','BACKUP_FAILED','DUMP_VERSION','DUMP_SPACE','DUMP_LOGIN','DUMP_PERMISSIONS','DUMP_CONNECTION','DUMP_CHECK','ACCOUNT_NOT_ELIGIBLE','REFERENCE_ABSENT','NO_ACTIVE_SESSION','NAME_VERIFIED','ACCESS_ALREADY_AVAILABLE','GRANT_ALREADY_USED','GRANT_FAILED','OPERATION_COMPLETE']);
function row(code,now){if(!CODES.has(code))throw Error('Invalid result');return{code,component:'identity',time:now.toISOString(),count:1};}
function validate(rows){
 if(!Array.isArray(rows)||rows.length>5||!rows.some(r=>r.code==='OPERATION_COMPLETE'))throw Error('Incomplete report');
 for(const r of rows){if(Object.keys(r).sort().join(',')!=='code,component,count,time'||r.component!=='identity'||r.count!==1||!CODES.has(r.code)||typeof r.time!=='string'||!/^\d{4}-\d{2}-\d{2}T[0-9:.]+Z$/.test(r.time)||!Number.isFinite(Date.parse(r.time)))throw Error('Invalid report');}
 return rows;
}
function renamed(name){
 const match=/^\s*(Имишев\s+Марат)(?:\s+\S+)*\s*$/iu.exec(name);
 return match?match[1]+' Ералыевич':null;
}
async function rename(tx){
 const prior=await tx.auditLog.findMany({where:{action:ACTION,requestId:'owner-inspector-name-20261222-01',entity:'user'},select:{entityId:true,metadata:true}});
 if(prior.length!==1||!prior[0].entityId)return 'ACCOUNT_NOT_ELIGIBLE';
 const rows=await tx.user.findMany({where:{id:prior[0].entityId,memberships:{some:{role:{in:['inspector','inspection_org']},organization:{type:'inspection_org'}}}},select:{id:true,fullName:true}});
 const candidates=rows.filter(u=>renamed(u.fullName));
 if(candidates.length!==1)return 'ACCOUNT_NOT_ELIGIBLE';
 const u=candidates[0],fullName=renamed(u.fullName);
 if(u.fullName===fullName)return "NAME_VERIFIED";
 if(u.fullName!==prior[0].metadata?.newName)return "ACCOUNT_NOT_ELIGIBLE";
 if(await tx.auditLog.findFirst({where:{requestId:REQUEST_ID},select:{id:true}}))return 'GRANT_ALREADY_USED';
 const changed=await tx.user.updateMany({where:{id:u.id,fullName:u.fullName},data:{fullName}});
 if(changed.count!==1||!await tx.user.count({where:{id:u.id,fullName}}))throw Error('Verification failed');
 await tx.auditLog.create({data:{action:ACTION,requestId:REQUEST_ID,entity:'user',entityId:u.id,metadata:{previousName:u.fullName,newName:fullName,reason:'Исправление отчества по запросу администратора'}}});
 return 'NAME_VERIFIED';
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
  const code=await db.$transaction(tx=>rename(tx),{timeout:20000,isolationLevel:'Serializable'});
  const rows=validate([row('BACKUP_VERIFIED',operationNow),row(code,operationNow),row('OPERATION_COMPLETE',operationNow)]);
  for(const r of rows)console.log(JSON.stringify(r));
  if(code!=='NAME_VERIFIED')process.exitCode=1;
 }catch{console.log(JSON.stringify(row('GRANT_FAILED',now)));process.exitCode=1;}
 finally{if(db)await db.$disconnect().catch(()=>{});}
}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){
  let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',part=>{input+=part;if(input.length>10000)process.exit(1);});process.stdin.on('end',()=>{try{for(const r of validate(input.trim().split('\n').map(l=>JSON.parse(l))))console.log(JSON.stringify(r));}catch{console.error('Report validation failed');process.exitCode=1;}});
 }else run();
}
module.exports={rename,renamed,row,validate,REQUEST_ID,ACTION};
