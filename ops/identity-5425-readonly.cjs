'use strict';
// Narrow owner-requested diagnostic: one supplied phone, read-only transaction,
// no photos, videos, biometric templates, IDs or free-text output.
const CODES=new Set(['ACCOUNT_FOUND','ACCOUNT_NOT_FOUND','ACCOUNT_AMBIGUOUS','USER_BLOCKED','PASSWORD_CHANGE_REQUIRED','REFERENCE_PRESENT','REFERENCE_ABSENT','NO_RECENT_ATTEMPTS','HISTORY_LIMIT','STATUS_READY','STATUS_PROCESSING','STATUS_REJECTED','STATUS_VERIFIED','STATUS_FAILED','STATUS_EXPIRED','STATUS_OTHER','FACE_MISMATCH','FACE_MATCH_UNCERTAIN','FACE_MISSING','MULTIPLE_FACES','VIDEO_UNREADABLE','ENGINE_UNAVAILABLE','REFERENCE_UNAVAILABLE','VIDEO_REUSED','CHALLENGE_EXPIRED','REFERENCE_RESET','BLUR','LIVENESS_UNCERTAIN','NEUTRAL_POSE_REQUIRED','RETURN_TO_CENTER_REQUIRED','MOTION_REQUIRED','OTHER_REJECTION','BROWSER_IOS_SAFARI','BROWSER_IOS_CHROME','BROWSER_IOS_OTHER','BROWSER_ANDROID_CHROME','BROWSER_ANDROID_SAMSUNG','BROWSER_ANDROID_OTHER','BROWSER_OTHER','QUERY_COMPLETE','QUERY_FAILED']);
const PATTERNS=[
 ['FACE_MISMATCH',/лицо не совпадает с эталоном/i],
 ['FACE_MATCH_UNCERTAIN',/недостаточно уверенное совпадение/i],
 ['FACE_MISSING',/лицо часто пропадает|лицо не найдено|не обнаружено лицо/i],
 ['MULTIPLE_FACES',/только одно лицо|несколько лиц/i],
 ['VIDEO_UNREADABLE',/не удалось прочитать видео/i],
 ['ENGINE_UNAVAILABLE',/сервис видеопроверки недоступен|видеопроверка временно недоступна/i],
 ['REFERENCE_UNAVAILABLE',/эталон недоступен/i],
 ['VIDEO_REUSED',/повтор ранее использованной|запись уже использовалась/i],
 ['REFERENCE_RESET',/привязка сброшена/i],
 ['CHALLENGE_EXPIRED',/срок проверки ист[её]к/i],
 ['BLUR',/размыто|недостаточно ч[её]тких кадров/i],
 ['LIVENESS_UNCERTAIN',/живое лицо|подтвердить живое|PAD/i],
 ['RETURN_TO_CENTER_REQUIRED',/после каждого движения|снова смотрите прямо/i],
 ['NEUTRAL_POSE_REQUIRED',/в начале.*смотрите прямо|в начале записи смотрите прямо/i],
 ['MOTION_REQUIRED',/поворот|морг|движени|TURN_LEFT|TURN_RIGHT|BLINK/i],
];
function classify(reason){
 if(typeof reason!=='string'||!reason.trim())return [];
 const codes=PATTERNS.filter(([,pattern])=>pattern.test(reason)).map(([code])=>code);
 return codes.length?codes:['OTHER_REJECTION'];
}
function event(code,time,count=1){
 if(!CODES.has(code)||!Number.isSafeInteger(count)||count<0)throw Error('Invalid aggregate');
 return {code,component:'identity',time:new Date(time).toISOString(),count};
}
function validate(rows){
 if(!Array.isArray(rows)||rows.length>300)throw Error('Invalid report');
 for(const r of rows){
  if(!r||Object.keys(r).sort().join(',')!=='code,component,count,time'||r.component!=='identity'||typeof r.time!=='string'||!/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$/.test(r.time))throw Error('Invalid report');
  event(r.code,r.time,r.count);
 }
 if(!rows.some(r=>r.code==='QUERY_COMPLETE'&&r.count===1))throw Error('Incomplete report');
 return rows;
}
async function run(){
 const now=new Date();let db;
 try{
  const fs=require('node:fs');
  const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
  const dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');
  const env=dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env'));
  db=new PrismaClient({datasources:{db:{url:env.DATABASE_URL}},log:[]});
  const result=await db.$transaction(async tx=>{
   await tx.$executeRawUnsafe('SET TRANSACTION READ ONLY');
   await tx.$executeRawUnsafe("SET LOCAL statement_timeout = '10s'");
   const users=await tx.user.findMany({where:{phone:{in:['+77003985425','77003985425','87003985425','7003985425']}},select:{id:true,isBlocked:true,mustChangePassword:true},take:2});
   const rows=[];
   if(users.length!==1){rows.push(event(users.length?'ACCOUNT_AMBIGUOUS':'ACCOUNT_NOT_FOUND',now));return rows;}
   const user=users[0];rows.push(event('ACCOUNT_FOUND',now));
   if(user.isBlocked)rows.push(event('USER_BLOCKED',now));
   if(user.mustChangePassword)rows.push(event('PASSWORD_CHANGE_REQUIRED',now));
   const profile=await tx.inspectorIdentityProfile.findUnique({where:{userId:user.id},select:{enrolledAt:true}});
   rows.push(event(profile?'REFERENCE_PRESENT':'REFERENCE_ABSENT',profile?.enrolledAt||now));
   const attempts=await tx.inspectorIdentityChallenge.findMany({where:{userId:user.id,createdAt:{gte:new Date(now.getTime()-7*86400000)}},select:{status:true,reason:true,createdAt:true,completedAt:true,sessionId:true},orderBy:{createdAt:'desc'},take:50});
   if(!attempts.length)rows.push(event('NO_RECENT_ATTEMPTS',now));
   if(attempts.length===50)rows.push(event('HISTORY_LIMIT',now));
   const browsers=new Map();
   for(const attempt of attempts){
    const time=attempt.completedAt||attempt.createdAt;
    const status='STATUS_'+attempt.status;
    rows.push(event(CODES.has(status)?status:'STATUS_OTHER',time));
    if(!browsers.has(attempt.sessionId)){const e=await tx.technicalEvent.findFirst({where:{actorId:user.id,sessionId:attempt.sessionId,device:{not:null}},orderBy:{createdAt:'desc'},select:{device:true}});const ua=e?.device||'';let code='BROWSER_OTHER';if(/iphone|ipad|ipod/i.test(ua))code=/CriOS/i.test(ua)?'BROWSER_IOS_CHROME':/Safari/i.test(ua)?'BROWSER_IOS_SAFARI':'BROWSER_IOS_OTHER';else if(/Android/i.test(ua))code=/SamsungBrowser/i.test(ua)?'BROWSER_ANDROID_SAMSUNG':/Chrome|Chromium|EdgA/i.test(ua)?'BROWSER_ANDROID_CHROME':'BROWSER_ANDROID_OTHER';browsers.set(attempt.sessionId,code);}
    rows.push(event(browsers.get(attempt.sessionId),time));
    for(const code of classify(attempt.reason))rows.push(event(code,time));
   }
   return rows;
  },{timeout:20000});
  result.push(event('QUERY_COMPLETE',now));
  for(const r of validate(result))process.stdout.write(JSON.stringify(r)+'\n');
 }catch{
  process.stdout.write(JSON.stringify(event('QUERY_FAILED',now))+'\n');process.exitCode=1;
 }finally{if(db)await db.$disconnect().catch(()=>{});}
}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){
  let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',part=>{input+=part;if(input.length>100000)process.exit(1);});process.stdin.on('end',()=>{try{const rows=validate(input.trim().split('\n').map(l=>JSON.parse(l)));for(const row of rows)console.log(JSON.stringify(row));}catch{console.error('Report validation failed');process.exitCode=1;}});
 }else run();
}
module.exports={classify,event,validate,CODES};
