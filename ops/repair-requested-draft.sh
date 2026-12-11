#!/usr/bin/env bash
set -euo pipefail
mode="${1:-inspect}"; expected="${2:-0}"
[[ "$mode" == inspect || "$mode" == release ]]
[[ "$expected" =~ ^[0-9]+$ ]]
ssh "${DEPLOY_USER:-root}@${DEPLOY_HOST:?}" bash -s -- "$mode" "$expected" <<'REMOTE'
set -euo pipefail
mode="$1"; expected="$2"
if [[ "$mode" == release ]]; then APP_DIR=/opt/reestr/app BACKUP_SCOPE=database bash /opt/reestr/app/ops/backup-reestr.sh; fi
set -a
source /opt/reestr/app/backend/.env
set +a
cd /opt/reestr/app/backend
node - "$mode" "$expected" <<'JS'
const {PrismaClient}=require('@prisma/client'),{createHash}=require('node:crypto');
const db=new PrismaClient(),mode=process.argv[2],expected=Number(process.argv[3]);
const organizationId='716c5c26-dfe4-4dce-b9f8-32ce3cf8d85f';
const digest=row=>createHash('sha256').update(JSON.stringify({fields:row.fields,files:row.files,version:row.version})).digest('hex');
const check=ok=>{if(!ok)throw Error('Requested draft scope or version changed')};
(async()=>{
 check(process.env.APP_ENVIRONMENT!=='sandbox');
 {const fs=require('node:fs');for(const name of ['common/sensitive-fields.interceptor.js','inspections/inspection-drafts.service.js']){const prod=fs.readFileSync('/opt/reestr/app/backend/dist/src/'+name),test=fs.readFileSync('/opt/reestr-test/app/backend/dist/src/'+name);console.log(JSON.stringify({component:name,productionEqualsSandbox:prod.equals(test),productionHash:createHash('sha256').update(prod).digest('hex'),sandboxHash:createHash('sha256').update(test).digest('hex')}));}}

 console.log(JSON.stringify({publicApiSessionInThisDatabase:!!await db.session.findUnique({where:{id:'e7b89333-575e-4197-b8dd-05300bf09c24'},select:{id:true}})}));
 const normalize=v=>String(v||'').replace(/[^0-9]/g,'').replace(/^0+/,'');
 if(mode==='inspect'){
 const rows=await db.inspectionDraft.findMany({where:{organizationId},include:{editLease:true}});
 const target=rows.filter(r=>normalize(r.fields.inspectionCertificateNumber)==='11250'||String(r.fields.vehiclePlate||'').toUpperCase()==='979AQ03');
 for(const r of target)console.log(JSON.stringify({targetFieldTypes:Object.fromEntries(Object.entries(r.fields).map(([k,v])=>[k,v===null?'null':Array.isArray(v)?'array':typeof v])),positionKeys:r.fields.inspectionPosition?Object.keys(r.fields.inspectionPosition):null}));
 console.log(JSON.stringify({targetDrafts:target.map(r=>({id:r.id,creatorId:r.userId,version:r.version,step:r.fields.screen,number:r.fields.inspectionCertificateNumber,plate:r.fields.vehiclePlate,fileTypes:Object.keys(r.files),updatedAt:r.updatedAt,lease:r.editLease?{userId:r.editLease.userId,expiresAt:r.editLease.expiresAt}:null}))}));
 const events=await db.technicalEvent.findMany({where:{actorId:{in:target.map(r=>r.userId)},createdAt:{gte:new Date('2026-12-11T11:40:00Z')},OR:[{objectId:{in:target.map(r=>r.id)}},{details:{path:['route'],string_contains:'inspection-drafts'}}]},orderBy:{createdAt:'desc'},take:150,select:{createdAt:true,action:true,actorId:true,objectId:true,appVersion:true,details:true}});
 console.log(JSON.stringify({recentDraftRequests:events.filter(e=>e.objectId||Number(e.details?.statusCode)>=400).map(e=>({at:e.createdAt,actorId:e.actorId,draftId:e.objectId,action:e.action,appVersion:e.appVersion,status:e.details?.statusCode,code:e.details?.code,message:typeof e.details?.message==='string'?e.details.message.slice(0,200):null}))}));
 }

 const candidates=await db.inspectionDraft.findMany({where:{},include:{editLease:{include:{session:{select:{revokedAt:true,expiresAt:true}},editor:{select:{isBlocked:true,mustChangePassword:true}}}}}});
 if(mode==='inspect')for(const r of candidates.filter(r=>r.id==='947e7dae-dd84-4896-a117-af9a031619e9'||r.userId==='95ea5af1-1c5a-4c7e-a39b-8ae2e52aa6f3')){const fs=require('node:fs'),p=require('node:path');const files=Object.entries(r.files).map(([type,f])=>{try{const n=fs.statSync(p.join(process.env.LOCAL_STORAGE_PATH||'/opt/reestr/storage',process.env.S3_BUCKET||'reestr',f.objectKey));return {type,bytes:n.size,readable:true}}catch{return {type,readable:false}}});console.log(JSON.stringify({reportedEditorDraftId:r.id,certificateNumber:r.fields.inspectionCertificateNumber||null,version:r.version,step:r.fields.screen,updatedAt:r.updatedAt,leasePresent:!!r.editLease,files}));}
 const plate=v=>String(v||'').replace(/[^0-9A-Za-zА-Яа-я]/g,'').toUpperCase().replace(/[АВЕКМНОРСТУХ]/g,c=>({'А':'A','В':'B','Е':'E','К':'K','М':'M','Н':'H','О':'O','Р':'P','С':'C','Т':'T','У':'Y','Х':'X'}[c]));
 if(mode==='inspect')console.log(JSON.stringify({organizationDraftIdentifiers:candidates.filter(r=>r.organizationId===organizationId).map(r=>({id:r.id,number:r.fields.inspectionCertificateNumber||null,plate:r.fields.vehiclePlate||null,version:r.version,leased:!!r.editLease}))}));
 const rows=candidates.filter(r=>normalize(r.fields.inspectionCertificateNumber)==='11250'||plate(r.fields.vehiclePlate)==='979AQ03');
 if(mode==='inspect'&&!rows.length){const holders=await db.user.findMany({where:{fullName:{contains:'Ильдар',mode:'insensitive'}},select:{id:true}});console.log(JSON.stringify({reportedEditorMatches:holders.length,totalPrivateDrafts:candidates.length}));const ids=new Set(holders.map(u=>u.id));for(const r of candidates.filter(r=>ids.has(r.editLease?.userId)))console.log(JSON.stringify({relatedLeaseDraftId:r.id,organizationId:r.organizationId,certificateNumber:r.fields.inspectionCertificateNumber||null,version:r.version,step:r.fields.screen,fileCount:Object.keys(r.files).length,editorId:r.editLease.userId,leaseExpiresAt:r.editLease.expiresAt,updatedAt:r.updatedAt}));}
 console.log(JSON.stringify({matchingDrafts:rows.length}));
 for(const row of rows){
  const lease=row.editLease,linked=await db.inspection.findUnique({where:{id:row.fields.draftInspectionId||row.id},select:{id:true,status:true}});
  console.log(JSON.stringify({draftId:row.id,organizationId:row.organizationId,certificateNumber:row.fields.inspectionCertificateNumber||null,plate:row.fields.vehiclePlate||null,version:row.version,updatedAt:row.updatedAt,step:row.fields.screen,fileCount:Object.keys(row.files).length,linked,lease:lease?{editorId:lease.userId,sessionId:lease.sessionId,expiresAt:lease.expiresAt,sessionRevoked:!!lease.session.revokedAt,sessionExpiresAt:lease.session.expiresAt,editorBlocked:lease.editor.isBlocked,editorMustChangePassword:lease.editor.mustChangePassword}:null}));
  if(lease){const events=await db.technicalEvent.findMany({where:{sessionId:lease.sessionId,createdAt:{gte:new Date(Date.now()-30*60*1000)}},orderBy:{createdAt:'desc'},take:100,select:{createdAt:true,action:true,result:true,appVersion:true,details:true}});const counts={};for(const e of events){const d=e.details||{},key=[d.route||e.action,d.statusCode||0,e.appVersion||'unknown'].join('/');counts[key]=(counts[key]||0)+1;}console.log(JSON.stringify({recentRequestCounts:counts,latestRequestAt:events[0]?.createdAt}));}
 }
 if(mode==='release'){
  check(rows.length===1&&Number.isSafeInteger(expected)&&expected>0);
  const id=rows[0].id;
  const result=await db.$transaction(async tx=>{
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
   const before=await tx.inspectionDraft.findUniqueOrThrow({where:{id},include:{editLease:true}});
   check(before.id==='4d4a09b8-e485-4b48-a9f5-51ff05a8f98a'&&before.userId==='25ed348b-b2f2-4ee8-ae27-57009080581c'&&before.organizationId===organizationId&&before.fields.inspectionCertificateNumber==='11250'&&before.version===expected);
   check(!before.editLease||before.editLease.expiresAt<=new Date());
   check(Object.keys(before.files).length===0);
   const keys=['ownerId','ownerName','ownerPhone','ownerAddress','vehiclePlate','vehicleVin','vehicleMakeModel','vehicleYear','vehicleColor','cylinderNumber','secondCylinderNumber','cylinderMaker','cylinderVolume','cylinderProductionDate','cylinderFuel','reducerName','controlUnitName','cylinderShape','draftInspectionId','draftVehicleId','cylinderPhotoName','vehiclePhotoName','techPassportPhotoName','documentFileName'];
   check(keys.every(k=>before.fields[k]==null||before.fields[k]===''));
   check(Object.keys(before.fields.packageDocumentNames||{}).length===0&&!before.fields.usesTwoCylinders);
   const linked=await tx.inspection.findUnique({where:{id},select:{status:true}});check(!linked);
   // Preserve the last user-edit timestamp so the richer phone checkpoint
   // continues to win list ordering. This is a rescue of an otherwise empty
   // remote shell, not deletion/recreation or a rollback of its version.
   const fields={...before.fields,inspectionCertificateNumber:''};
   const after=await tx.inspectionDraft.update({where:{id},data:{fields,version:{increment:1},updatedAt:before.updatedAt}});
   check(JSON.stringify({...after.fields,inspectionCertificateNumber:'11250'})===JSON.stringify(before.fields));
   await tx.auditLog.create({data:{action:'support.inspection_draft.recover_local_checkpoint',entity:'inspection_draft',entityId:id,metadata:{source:'owner-requested-11250-recovery',organizationId,before:{version:expected,message:'Certificate number 11250; empty remote shell; full database backup created'},after:{version:after.version,message:'Keep UUID, author, GPS, timestamps and files. Allow richer local checkpoint to restore number and fields.'}}}});
   return {draftCheckpointRepaired:true,id,version:after.version,originalNumber:'11250',otherFieldsPreserved:true,fileCount:Object.keys(after.files).length};
  });console.log(JSON.stringify(result));
 }
})().catch(()=>{console.error('Scoped draft operation failed; no draft contents changed');process.exitCode=1}).finally(()=>db.$disconnect());
JS
if [[ "$mode" == inspect && -f /opt/reestr-test/private/backend.env ]]; then
 env -i PATH="$PATH" bash -se <<'TESTENV'
set -a
source /opt/reestr-test/private/backend.env
set +a
cd /opt/reestr-test/app/backend
node <<'TESTJS'
require('./dist/src/common/sandbox-environment').assertSandboxConfiguration(process.env);
const {PrismaClient}=require('@prisma/client'),db=new PrismaClient();
(async()=>{const list=await db.inspectionDraft.findMany({include:{editLease:{select:{userId:true,sessionId:true,expiresAt:true}}}});const rows=list.filter(r=>String(r.fields.inspectionCertificateNumber||'').replace(/[^0-9]/g,'').replace(/^0+/,'')==='11240');console.log(JSON.stringify({environment:'sandbox',matchingDrafts:rows.length,drafts:rows.map(r=>({id:r.id,organizationId:r.organizationId,version:r.version,updatedAt:r.updatedAt,fileCount:Object.keys(r.files).length,lease:r.editLease}))}));})().catch(()=>{console.error('Test database inspection unavailable');process.exitCode=1}).finally(()=>db.$disconnect());
TESTJS

TESTENV
fi
REMOTE
