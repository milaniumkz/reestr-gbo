'use strict';
const CODES=new Set(('BYTES_AVAILABLE ACCOUNT_FOUND ACCOUNT_NOT_FOUND NO_RECENT_EVENTS NO_FAILED_EVENTS HTTP_SUCCESS HTTP_OTHER_FAILURE DRAFT_FOUND DRAFT_NOT_FOUND DRAFT_VERSION PRIMARY_LABEL_METADATA PRIMARY_LABEL_FILE_EXISTS PRIMARY_LABEL_CHECKSUM_MATCH LEASE_ACTIVE_SELF LEASE_ACTIVE_OTHER LEASE_MISSING_OR_EXPIRED LEASE_SESSION_ALLOWED LEASE_MATCHES_ONE_TIME_GRANT ERROR_SESSION_ALLOWED ERROR_MATCHES_ONE_TIME_GRANT DRAFT_VERSION_CONFLICT DRAFT_IN_USE DRAFT_LEASE_REQUIRED IDENTITY_REQUIRED DRAFT_PAYLOAD_REJECTED PHOTO_TOO_LARGE PHOTO_INVALID PHOTO_BLUR_REJECTED PHOTO_SCREEN_REJECTED DISK_WRITE_FAILED DB_WRITE_FAILED UNKNOWN_FAILURE REMOTE_OWNER_NAME_PRESENT REMOTE_OWNER_FIELDS_FILLED REMOTE_VEHICLE_FIELDS_FILLED DRAFT_AUTHORED_BY_INSPECTOR REMOTE_GET_SUCCESSES REQUEST_PUT_FIELDS REQUEST_POST_PHOTO CLIENT_MISMATCH_ROW_AUTHOR CLIENT_MISMATCH_FIELDS CLIENT_MISMATCH_POSITION CLIENT_MISMATCH_LINK CLIENT_MISMATCH_OTHER SOURCE_CASE_IDENTIFIED INSPECTION_DRAFT INSPECTION_SUBMITTED INSPECTION_QUALITY_APPROVED INSPECTION_APPROVED INSPECTION_OTHER INSPECTION_LABEL_FILE_EXISTS INSPECTION_LABEL_CHECKSUM_MATCH QUERY_COMPLETE QUERY_FAILED').split(' '));
for(const n of [400,401,403,404,408,409,413,415,422,429,500,502,503,504])CODES.add('HTTP_'+n);

const FIELD_GROUPS={ownerName:'MISMATCH_OWNER_NAME',ownerPhone:'MISMATCH_OWNER_PHONE',ownerAddress:'MISMATCH_OWNER_ADDRESS',ownerId:'MISMATCH_OWNER_ID',inspectionCertificateNumber:'MISMATCH_CERT_NUMBER',inspectionPosition:'MISMATCH_INSPECTION_POSITION',inspectionAddress:'MISMATCH_INSPECTION_ADDRESS',inspectionIssuedAt:'MISMATCH_INSPECTION_DATE',vehiclePlate:'MISMATCH_VEHICLE_PLATE',vehicleVin:'MISMATCH_VEHICLE_VIN',vehicleMakeModel:'MISMATCH_VEHICLE_MODEL',vehicleYear:'MISMATCH_VEHICLE_YEAR',vehicleColor:'MISMATCH_VEHICLE_COLOR',cylinderNumber:'MISMATCH_CYLINDER_NUMBER',cylinderMaker:'MISMATCH_CYLINDER_MAKER',cylinderVolume:'MISMATCH_CYLINDER_VOLUME',cylinderProductionDate:'MISMATCH_CYLINDER_DATE',cylinderFuel:'MISMATCH_CYLINDER_FUEL',reducerName:'MISMATCH_REDUCER',controlUnitName:'MISMATCH_CONTROL_UNIT',cylinderShape:'MISMATCH_CYLINDER_SHAPE',draftVehicleId:'MISMATCH_VEHICLE_LINK',draftInspectionId:'MISMATCH_INSPECTION_LINK',screen:'MISMATCH_SCREEN',localDraftId:'MISMATCH_DRAFT_LINK',cylinderPhotoName:'MISMATCH_PHOTO_METADATA',cylinderPhotoPosition:'MISMATCH_PHOTO_METADATA',cylinderPhotoUploaded:'MISMATCH_PHOTO_METADATA',photoReviewNotices:'MISMATCH_PHOTO_METADATA',packageDocumentNames:'MISMATCH_DOCUMENT_METADATA',packageDocumentPositions:'MISMATCH_DOCUMENT_METADATA',packageDocumentUploaded:'MISMATCH_DOCUMENT_METADATA'};
for(const code of Object.values(FIELD_GROUPS))CODES.add(code);
function event(code,component,time,count=1){if(!CODES.has(code)||!['disk','account','draft','photo','draft_fields'].includes(component)||!Number.isSafeInteger(count)||count<0)throw Error('Invalid aggregate');return{code,component,time:new Date(time).toISOString(),count};}
function classify(text){const patterns=[['DRAFT_VERSION_CONFLICT',/черновик измен[её]н/i],['DRAFT_IN_USE',/сейчас редактирует|DRAFT_IN_USE/i],['DRAFT_LEASE_REQUIRED',/откройте общий черновик|DRAFT_LEASE_REQUIRED/i],['IDENTITY_REQUIRED',/видеоидентификац|INSPECTOR_IDENTITY_REQUIRED/i],['DRAFT_PAYLOAD_REJECTED',/недопустим.*(?:шаг|данные|черновик)|недопустимые данные черновика/i],['PHOTO_TOO_LARGE',/file too large|слишком больш|LIMIT_FILE_SIZE/i],['PHOTO_INVALID',/недопустимый файл|не удалось прочитать/i],['PHOTO_BLUR_REJECTED',/мутн|размы|неразличим/i],['PHOTO_SCREEN_REJECTED',/с экрана|экран.*телефон/i],['DISK_WRITE_FAILED',/ENOSPC|no space left/i],['DB_WRITE_FAILED',/P2024|P1001|P1017/]];return patterns.filter(([,p])=>p.test(text||'')).map(([code])=>code);}
function validate(rows){if(!Array.isArray(rows)||rows.length>500||!rows.some(r=>r.code==='QUERY_COMPLETE'))throw Error('Incomplete report');for(const r of rows){if(Object.keys(r).sort().join(',')!=='code,component,count,time')throw Error('Invalid report');event(r.code,r.component,r.time,r.count);}return rows;}
async function run(){const now=new Date();let db;try{
const fs=require('node:fs'),path=require('node:path');const dotenv=require('/opt/reestr/app/backend/node_modules/dotenv');const env=dotenv.parse(fs.readFileSync('/opt/reestr/app/backend/.env'));const{PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');db=new PrismaClient({datasources:{db:{url:env.DATABASE_URL}},log:[]});
const disk=fs.statfsSync('/opt/reestr');const output=[event('BYTES_AVAILABLE','disk',now,Number(disk.bavail)*Number(disk.bsize))];
const rows=await db.$transaction(async tx=>{
 await tx.$executeRawUnsafe('SET TRANSACTION READ ONLY');await tx.$executeRawUnsafe("SET LOCAL statement_timeout='10s'");
 const user=await tx.user.findUnique({where:{phone:'+77003985425'},select:{id:true}});if(!user)return[event('ACCOUNT_NOT_FOUND','account',now)];
 const result=[event('ACCOUNT_FOUND','account',now)];
 const grant=await tx.auditLog.findFirst({where:{action:'inspector.identity.support_session_grant',metadata:{path:['requestId'],equals:'owner-request-identity-5425-once-20261218'}},select:{entityId:true}});
 const events=await tx.technicalEvent.findMany({where:{actorId:user.id,createdAt:{gte:new Date(now.getTime()-2*3600000)},OR:[{action:{contains:'inspection-drafts'}},{action:{contains:'inspections'}}]},orderBy:{createdAt:'desc'},take:100,select:{action:true,createdAt:true,details:true,sessionId:true,objectId:true,problemId:true,appVersion:true}});
 if(!events.length)result.push(event('NO_RECENT_EVENTS','account',now));
 result.push(event('REMOTE_GET_SUCCESSES','draft',now,events.filter(e=>/^GET /.test(e.action)&&e.action.includes('inspection-drafts')&&Number(e.details?.statusCode)<400).length));
 const failed=events.filter(e=>Number(e.details?.statusCode)>=400);
 if(!failed.length)result.push(event('NO_FAILED_EVENTS','account',now));
 for(const e of failed.slice(0,30)){
  const component=/\/files\/|\/photos(?:\/|$)/.test(e.action)?'photo':'draft_fields';const status='HTTP_'+Number(e.details?.statusCode);
  result.push(event(CODES.has(status)?status:'HTTP_OTHER_FAILURE',component,e.createdAt));
  if(/^PUT /.test(e.action))result.push(event('REQUEST_PUT_FIELDS',component,e.createdAt));
  if(component==='photo'&&/^POST /.test(e.action))result.push(event('REQUEST_POST_PHOTO',component,e.createdAt));
  const mismatch=String(e.appVersion||'').split(';draft=')[1];
  if(mismatch&&mismatch.startsWith('fields.')){const tokens=mismatch.slice(7).split('.').filter(t=>t.length>=4);for(const token of tokens){const matches=Object.entries(FIELD_GROUPS).filter(([k])=>k===token||k.startsWith(token)).map(([,v])=>v);const unique=[...new Set(matches)];if(unique.length===1)result.push(event(unique[0],component,e.createdAt));}}
  if(mismatch){const code=mismatch.includes('row_author')?'CLIENT_MISMATCH_ROW_AUTHOR':/draftInspection|draftVehicle|localDraft/.test(mismatch)?'CLIENT_MISMATCH_LINK':/Position/.test(mismatch)?'CLIENT_MISMATCH_POSITION':mismatch.startsWith('fields.')?'CLIENT_MISMATCH_FIELDS':'CLIENT_MISMATCH_OTHER';result.push(event(code,component,e.createdAt));}
  for(const code of classify(String(e.details?.message||'')+' '+String(e.details?.reasonCode||'')))result.push(event(code,component,e.createdAt));
  if(e.problemId){const p=await tx.technicalProblem.findUnique({where:{id:e.problemId},select:{code:true,details:true}});for(const code of classify(String(p?.details?.code||'')+' '+String(p?.details?.message||'')+' '+String(p?.code||'')))result.push(event(code,component,e.createdAt));}
 }
 const sourceCase=grant?await tx.technicalEvent.findFirst({where:{actorId:user.id,sessionId:grant.entityId,createdAt:{gte:new Date('2026-12-18T10:10:00Z'),lte:new Date('2026-12-18T10:45:00Z')},action:{contains:'inspection-drafts'},details:{path:['statusCode'],equals:409}},orderBy:{createdAt:'desc'},select:{objectId:true}}):null;
 if(sourceCase?.objectId){
  result.push(event('SOURCE_CASE_IDENTIFIED','draft',now));
  const business=await tx.inspection.findUnique({where:{id:sourceCase.objectId},select:{status:true,photos:{where:{type:'cylinder_label'},orderBy:{createdAt:'desc'},take:1,select:{objectKey:true,checksum:true,createdAt:true}}}});
  if(business){const code={draft:'INSPECTION_DRAFT',submitted:'INSPECTION_SUBMITTED',quality_approved:'INSPECTION_QUALITY_APPROVED',approved:'INSPECTION_APPROVED'}[business.status]||'INSPECTION_OTHER';result.push(event(code,'draft',now));
   const photo=business.photos[0];let exists=false,matched=false;
   if(photo?.objectKey){const root=path.resolve(env.LOCAL_STORAGE_PATH||'/opt/reestr/storage',env.S3_BUCKET||'ersi-gbo'),file=path.resolve(root,photo.objectKey);if(file.startsWith(root+path.sep)){try{const info=fs.statSync(file);exists=info.isFile()&&info.size>0;if(exists&&info.size<=12*1024*1024)matched=require('node:crypto').createHash('sha256').update(fs.readFileSync(file)).digest('hex')===photo.checksum;}catch{}}}
   result.push(event('INSPECTION_LABEL_FILE_EXISTS','photo',now,exists?1:0));result.push(event('INSPECTION_LABEL_CHECKSUM_MATCH','photo',now,matched?1:0));
  }
 }
 const last=failed[0];if(last?.sessionId){const s=await tx.session.findFirst({where:{id:last.sessionId,userId:user.id},select:{revokedAt:true,expiresAt:true,identityVerifiedAt:true}});result.push(event('ERROR_SESSION_ALLOWED','account',last.createdAt,s&&!s.revokedAt&&s.expiresAt>now&&s.identityVerifiedAt?1:0));result.push(event('ERROR_MATCHES_ONE_TIME_GRANT','account',last.createdAt,grant?.entityId===last.sessionId?1:0));}
 const draft=await tx.inspectionDraft.findFirst({where:{OR:[{userId:user.id},{editLease:{userId:user.id}}],...(sourceCase?.objectId?{id:sourceCase.objectId}:last?.objectId?{id:last.objectId}:{updatedAt:{gte:new Date(now.getTime()-6*3600000)}})},orderBy:{updatedAt:'desc'},select:{id:true,userId:true,files:true,fields:true,updatedAt:true,version:true,editLease:{select:{userId:true,sessionId:true,expiresAt:true,session:{select:{identityVerifiedAt:true,revokedAt:true,expiresAt:true}}}}}});
 if(!draft){result.push(event('DRAFT_NOT_FOUND','draft',now));return result;}
 result.push(event('REMOTE_OWNER_NAME_PRESENT','draft',draft.updatedAt,typeof draft.fields.ownerName==='string'&&draft.fields.ownerName.trim()?1:0));
 result.push(event('REMOTE_OWNER_FIELDS_FILLED','draft',draft.updatedAt,['ownerName','ownerPhone','ownerAddress'].filter(k=>typeof draft.fields[k]==='string'&&draft.fields[k].trim()).length));
 result.push(event('REMOTE_VEHICLE_FIELDS_FILLED','draft',draft.updatedAt,['vehiclePlate','vehicleVin','vehicleMakeModel'].filter(k=>typeof draft.fields[k]==='string'&&draft.fields[k].trim()).length));
 result.push(event('DRAFT_AUTHORED_BY_INSPECTOR','draft',draft.updatedAt,draft.userId===user.id?1:0));
 result.push(event('DRAFT_FOUND','draft',draft.updatedAt));result.push(event('DRAFT_VERSION','draft',draft.updatedAt,draft.version));
 const photo=draft.files?.primary_cylinder;result.push(event('PRIMARY_LABEL_METADATA','photo',draft.updatedAt,photo?1:0));
 let exists=false,checksumMatches=false;if(photo?.objectKey&&typeof photo.objectKey==='string'){
  const root=path.resolve(env.LOCAL_STORAGE_PATH||'/opt/reestr/storage',env.S3_BUCKET||'ersi-gbo');const file=path.resolve(root,photo.objectKey);
  if(file.startsWith(root+path.sep)){try{const info=fs.statSync(file);exists=info.isFile()&&info.size>0;if(exists&&info.size<=12*1024*1024)checksumMatches=require('node:crypto').createHash('sha256').update(fs.readFileSync(file)).digest('hex')===photo.checksum;}catch{}}
 }
 result.push(event('PRIMARY_LABEL_FILE_EXISTS','photo',draft.updatedAt,exists?1:0));result.push(event('PRIMARY_LABEL_CHECKSUM_MATCH','photo',draft.updatedAt,checksumMatches?1:0));
 const lease=draft.editLease;if(!lease||lease.expiresAt<=now)result.push(event('LEASE_MISSING_OR_EXPIRED','draft',now));else result.push(event(lease.userId===user.id?'LEASE_ACTIVE_SELF':'LEASE_ACTIVE_OTHER','draft',now));
 if(lease){result.push(event('LEASE_SESSION_ALLOWED','account',now,lease.session.identityVerifiedAt&&!lease.session.revokedAt&&lease.session.expiresAt>now?1:0));result.push(event('LEASE_MATCHES_ONE_TIME_GRANT','account',now,lease.sessionId===grant?.entityId?1:0));}
 return result;
},{timeout:25000});output.push(...rows,event('QUERY_COMPLETE','account',now));for(const r of validate(output))console.log(JSON.stringify(r));
}catch{console.log(JSON.stringify(event('QUERY_FAILED','account',now)));process.exitCode=1;}finally{if(db)await db.$disconnect().catch(()=>{});}}
if(require.main===module||process.argv[1]==='-'){
 if(process.argv[2]==='--validate'){let input='';process.stdin.setEncoding('utf8');process.stdin.on('data',s=>{input+=s;if(input.length>100000)process.exit(1);});process.stdin.on('end',()=>{try{for(const r of validate(input.trim().split('\n').map(l=>JSON.parse(l))))console.log(JSON.stringify(r));}catch{console.error('Report validation failed');process.exitCode=1;}});}else run();
}module.exports={classify,event,validate};
