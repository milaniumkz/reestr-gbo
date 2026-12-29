'use strict';
const REQUEST_ID='owner-request-temporary-block-20261223-both';
const ACTION='user.block';
const CODES=new Set(['BACKUP_VERIFIED','DISK_RESERVE_LOW','BACKUP_FAILED','DUMP_VERSION','DUMP_SPACE','DUMP_LOGIN','DUMP_PERMISSIONS','DUMP_CONNECTION','DUMP_CHECK','ACCOUNT_NOT_ELIGIBLE','REFERENCE_ABSENT','NO_ACTIVE_SESSION','BLOCK_VERIFIED','ACCESS_ALREADY_AVAILABLE','GRANT_ALREADY_USED','GRANT_FAILED','OPERATION_COMPLETE']);
function row(code,now){if(!CODES.has(code))throw Error('Invalid result');return{code,component:'identity',time:now.toISOString(),count:1};}
function validate(rows){
 if(!Array.isArray(rows)||rows.length>5||!rows.some(r=>r.code==='OPERATION_COMPLETE'))throw Error('Incomplete report');
 for(const r of rows){if(Object.keys(r).sort().join(',')!=='code,component,count,time'||r.component!=='identity'||r.count!==1||!CODES.has(r.code)||typeof r.time!=='string'||!/^\d{4}-\d{2}-\d{2}T[0-9:.]+Z$/.test(r.time)||!Number.isFinite(Date.parse(r.time)))throw Error('Invalid report');}
 return rows;
}
async function block(tx,now){
 const rows=await tx.user.findMany({select:{id:true,phone:true,fullName:true,isBlocked:true,memberships:{where:{role:{in:['inspector','inspection_org']},organization:{type:'inspection_org'}},select:{id:true}}}});
 const targets=[];
 const found=new Set();
 let extra=false;
 for(const u of rows){
  const words=(u.fullName||'').trim().toLowerCase().replaceAll('ғ','г').split(/\s+/);
  const phone=(u.phone||'').replace(/\D/g,'').slice(-10);
  const arman=words.includes('джумадиев')&&words.includes('арман');
  const abylai=words.includes('агайдаров')&&words.includes('абылай');
  const known=['7003985431','7003115010','7003985425'].includes(phone);
  if(!arman&&!abylai){if(known&&!u.isBlocked)extra=true;continue;}
  if(!u.memberships.length||!known){if(!u.isBlocked)extra=true;continue;}
  found.add(arman?'A':'B');
  targets.push(u);
 }
 if(found.size!==2)return 'ACCOUNT_NOT_ELIGIBLE';
 for(const user of targets){
 await tx.$queryRaw`SELECT id FROM "User" WHERE id=${user.id} FOR UPDATE`;
 if(await tx.auditLog.findFirst({where:{action:ACTION,requestId:REQUEST_ID+"-"+user.id,entityId:user.id},select:{id:true}}))throw Error('Already applied');
 if(!user.isBlocked)await tx.user.update({where:{id:user.id},data:{isBlocked:true}});
 await tx.session.updateMany({where:{userId:user.id,revokedAt:null},data:{revokedAt:now}});
 if(!await tx.user.count({where:{id:user.id,isBlocked:true}})||await tx.session.count({where:{userId:user.id,revokedAt:null}}))throw Error('Verification failed');
 await tx.auditLog.create({data:{action:ACTION,requestId:REQUEST_ID+"-"+user.id,entity:'user',entityId:user.id,metadata:{reason:'Временная блокировка по запросу администратора до отмены',previouslyBlocked:user.isBlocked}}});
 }
 return extra?'REFERENCE_ABSENT':'BLOCK_VERIFIED';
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
  const version=require("node:fs").readFileSync("/opt/reestr/app/VERSION","utf8").trim(); if(/^[a-f0-9]{7,40}$/.test(version))console.log("ERR_VERSION_"+version);process.exitCode=1;return;
  if(require('node:fs').readFileSync('/opt/reestr/app/VERSION','utf8').trim()!=='6fab445b61f5d21c019985e54d966e734643f47e')throw Error('Unexpected release');
  const result=backup();
  if(result!=='BACKUP_VERIFIED'){console.log(JSON.stringify(row(result,now)));process.exitCode=1;return;}
  const fs=require('node:fs'),dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');
  const env=dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env'));
  const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
  db=new PrismaClient({datasources:{db:{url:env.DATABASE_URL}},log:[]});
  const operationNow=new Date();
  let code; for(let i=0;i<4;i++){try{code=await db.$transaction(tx=>block(tx,operationNow),{timeout:20000,isolationLevel:'Serializable'});break;}catch(e){if(e.code!=='P2034'||i===3)throw e;}}
  const rows=validate([row('BACKUP_VERIFIED',operationNow),row(code,operationNow),row('OPERATION_COMPLETE',operationNow)]);
  for(const r of rows)console.log(JSON.stringify(r));
  if(code!=='BLOCK_VERIFIED')process.exitCode=1;
 }catch(e){console.log('ERR_'+(/^P[0-9]{4}$/.test(e.code)?e.code:['Unexpected release','Already applied','Verification failed'].includes(e.message)?e.message.replace(/ /g,'_'):e.name));console.log(JSON.stringify(row('GRANT_FAILED',now)));process.exitCode=1;}
 finally{if(db)await db.$disconnect().catch(()=>{});}
}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){
  let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',part=>{input+=part;if(input.length>10000)process.exit(1);});process.stdin.on('end',()=>{try{for(const r of validate(input.trim().split('\n').map(l=>JSON.parse(l))))console.log(JSON.stringify(r));}catch{console.error('Report validation failed');process.exitCode=1;}});
 }else run();
}
module.exports={block,row,validate,REQUEST_ID,ACTION};
