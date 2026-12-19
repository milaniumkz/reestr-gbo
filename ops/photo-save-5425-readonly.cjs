'use strict';
const CODES=new Set(('HAS_POINT HAS_ADDRESS RESOLVE_OK RESOLVE_FAILED RESOLVE_BAD_REQUEST BYTES_AVAILABLE ACCOUNT_FOUND ACCOUNT_NOT_FOUND NO_RECENT_EVENTS NO_FAILED_EVENTS HTTP_SUCCESS HTTP_OTHER_FAILURE DRAFT_FOUND DRAFT_NOT_FOUND DRAFT_VERSION PRIMARY_LABEL_METADATA PRIMARY_LABEL_FILE_EXISTS PRIMARY_LABEL_CHECKSUM_MATCH LEASE_ACTIVE_SELF LEASE_ACTIVE_OTHER LEASE_MISSING_OR_EXPIRED LEASE_SESSION_ALLOWED LEASE_MATCHES_ONE_TIME_GRANT ERROR_SESSION_ALLOWED ERROR_MATCHES_ONE_TIME_GRANT DRAFT_VERSION_CONFLICT DRAFT_IN_USE DRAFT_LEASE_REQUIRED IDENTITY_REQUIRED DRAFT_PAYLOAD_REJECTED PHOTO_TOO_LARGE PHOTO_INVALID PHOTO_BLUR_REJECTED PHOTO_SCREEN_REJECTED DISK_WRITE_FAILED DB_WRITE_FAILED UNKNOWN_FAILURE REMOTE_OWNER_NAME_PRESENT REMOTE_OWNER_FIELDS_FILLED REMOTE_VEHICLE_FIELDS_FILLED DRAFT_AUTHORED_BY_INSPECTOR REMOTE_GET_SUCCESSES REQUEST_PUT_FIELDS REQUEST_POST_PHOTO CLIENT_MISMATCH_ROW_AUTHOR CLIENT_MISMATCH_FIELDS CLIENT_MISMATCH_POSITION CLIENT_MISMATCH_LINK CLIENT_MISMATCH_OTHER SOURCE_CASE_IDENTIFIED INSPECTION_DRAFT INSPECTION_SUBMITTED INSPECTION_QUALITY_APPROVED INSPECTION_APPROVED INSPECTION_OTHER INSPECTION_LABEL_FILE_EXISTS INSPECTION_LABEL_CHECKSUM_MATCH QUERY_COMPLETE QUERY_FAILED').split(' '));
for(const n of [400,401,403,404,408,409,413,415,422,429,500,502,503,504])CODES.add('HTTP_'+n);

const FIELD_GROUPS={ownerName:'MISMATCH_OWNER_NAME',ownerPhone:'MISMATCH_OWNER_PHONE',ownerAddress:'MISMATCH_OWNER_ADDRESS',ownerId:'MISMATCH_OWNER_ID',inspectionCertificateNumber:'MISMATCH_CERT_NUMBER',inspectionPosition:'MISMATCH_INSPECTION_POSITION',inspectionAddress:'MISMATCH_INSPECTION_ADDRESS',inspectionIssuedAt:'MISMATCH_INSPECTION_DATE',vehiclePlate:'MISMATCH_VEHICLE_PLATE',vehicleVin:'MISMATCH_VEHICLE_VIN',vehicleMakeModel:'MISMATCH_VEHICLE_MODEL',vehicleYear:'MISMATCH_VEHICLE_YEAR',vehicleColor:'MISMATCH_VEHICLE_COLOR',cylinderNumber:'MISMATCH_CYLINDER_NUMBER',cylinderMaker:'MISMATCH_CYLINDER_MAKER',cylinderVolume:'MISMATCH_CYLINDER_VOLUME',cylinderProductionDate:'MISMATCH_CYLINDER_DATE',cylinderFuel:'MISMATCH_CYLINDER_FUEL',reducerName:'MISMATCH_REDUCER',controlUnitName:'MISMATCH_CONTROL_UNIT',cylinderShape:'MISMATCH_CYLINDER_SHAPE',draftVehicleId:'MISMATCH_VEHICLE_LINK',draftInspectionId:'MISMATCH_INSPECTION_LINK',screen:'MISMATCH_SCREEN',localDraftId:'MISMATCH_DRAFT_LINK',cylinderPhotoName:'MISMATCH_PHOTO_METADATA',cylinderPhotoPosition:'MISMATCH_PHOTO_METADATA',cylinderPhotoUploaded:'MISMATCH_PHOTO_METADATA',photoReviewNotices:'MISMATCH_PHOTO_METADATA',packageDocumentNames:'MISMATCH_DOCUMENT_METADATA',packageDocumentPositions:'MISMATCH_DOCUMENT_METADATA',packageDocumentUploaded:'MISMATCH_DOCUMENT_METADATA'};
for(const code of Object.values(FIELD_GROUPS))CODES.add(code);
function event(code,component,time,count=1){if(!CODES.has(code)||!['disk','account','draft','photo','draft_fields'].includes(component)||!Number.isSafeInteger(count)||count<0)throw Error('Invalid aggregate');return{code,component,time:new Date(time).toISOString(),count};}
function classify(text){const patterns=[['DRAFT_VERSION_CONFLICT',/черновик измен[её]н/i],['DRAFT_IN_USE',/сейчас редактирует|DRAFT_IN_USE/i],['DRAFT_LEASE_REQUIRED',/откройте общий черновик|DRAFT_LEASE_REQUIRED/i],['IDENTITY_REQUIRED',/видеоидентификац|INSPECTOR_IDENTITY_REQUIRED/i],['DRAFT_PAYLOAD_REJECTED',/недопустим.*(?:шаг|данные|черновик)|недопустимые данные черновика/i],['PHOTO_TOO_LARGE',/file too large|слишком больш|LIMIT_FILE_SIZE/i],['PHOTO_INVALID',/недопустимый файл|не удалось прочитать/i],['PHOTO_BLUR_REJECTED',/мутн|размы|неразличим/i],['PHOTO_SCREEN_REJECTED',/с экрана|экран.*телефон/i],['DISK_WRITE_FAILED',/ENOSPC|no space left/i],['DB_WRITE_FAILED',/P2024|P1001|P1017/]];return patterns.filter(([,p])=>p.test(text||'')).map(([code])=>code);}
function validate(rows){if(!Array.isArray(rows)||rows.length>500||!rows.some(r=>r.code==='QUERY_COMPLETE'))throw Error('Incomplete report');for(const r of rows){if(Object.keys(r).sort().join(',')!=='code,component,count,time')throw Error('Invalid report');event(r.code,r.component,r.time,r.count);}return rows;}
async function run(){const now=new Date();let db;try{
const fs=require('node:fs'),path=require('node:path');const dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');const env=dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env'));const{PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');db=new PrismaClient({datasources:{db:{url:env.DATABASE_URL}},log:[]});
const output=[];
const rows=await db.$transaction(async tx=>{
 await tx.$executeRawUnsafe('SET TRANSACTION READ ONLY');await tx.$executeRawUnsafe("SET LOCAL statement_timeout='10s'");
 const user=await tx.user.findUnique({where:{phone:'+77003985425'},select:{id:true}});if(!user)return[event('ACCOUNT_NOT_FOUND','account',now)];
 const result=[event('ACCOUNT_FOUND','account',now)];

 const drafts=await tx.inspectionDraft.findMany({where:{userId:user.id,fields:{path:['inspectionCertificateNumber'],equals:'11393'}},take:5,select:{fields:true}});
 result.push(event('DRAFT_FOUND','draft',now,drafts.length));
 for(const d of drafts){
 result.push(event('HAS_POINT','draft',now,Number(!!d.fields.inspectionPosition)));
 result.push(event('HAS_ADDRESS','draft',now,Number(!!d.fields.inspectionAddress)));
 }
 const events=await tx.technicalEvent.findMany({where:{actorId:user.id,createdAt:{gte:new Date('2026-12-19T05:00:00Z'),lt:new Date('2026-12-19T06:05:00Z')},action:{contains:'location/resolve'}},orderBy:{createdAt:'desc'},take:30,select:{details:true}});
 if(!events.length)result.push(event('NO_RECENT_EVENTS','account',now));
 const counts={};
 for(const e of events){
 const status=Number(e.details?.statusCode);
 const key=status===400?'RESOLVE_BAD_REQUEST':status>=200&&status<300?'RESOLVE_OK':'RESOLVE_FAILED';
 counts[key]=(counts[key]||0)+1;
 }
 for(const [key,value] of Object.entries(counts))result.push(event(key,'account',now,value));
 return result;
},{timeout:25000});output.push(...rows,event('QUERY_COMPLETE','account',now));for(const r of validate(output))console.log(JSON.stringify(r));
}catch{console.log(JSON.stringify(event('QUERY_FAILED','account',now)));process.exitCode=1;}finally{if(db)await db.$disconnect().catch(()=>{});}}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',s=>{input+=s;if(input.length>100000)process.exit(1);});process.stdin.on('end',()=>{try{for(const r of validate(input.trim().split('\n').map(l=>JSON.parse(l))))console.log(JSON.stringify(r));}catch{console.error('Report validation failed');process.exitCode=1;}});}else run();
}module.exports={classify,event,validate};
