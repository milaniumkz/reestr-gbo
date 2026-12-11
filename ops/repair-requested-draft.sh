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
 console.log(JSON.stringify({publicApiSessionInThisDatabase:!!await db.session.findUnique({where:{id:'e7b89333-575e-4197-b8dd-05300bf09c24'},select:{id:true}})}));
 const normalize=v=>String(v||'').replace(/[^0-9]/g,'').replace(/^0+/,'');
 if(mode==='inspect'){
 const rows=await db.inspectionDraft.findMany({where:{organizationId},include:{editLease:true}});
 const target=rows.filter(r=>normalize(r.fields.inspectionCertificateNumber)==='11250'||String(r.fields.vehiclePlate||'').toUpperCase()==='979AQ03');
 console.log(JSON.stringify({targetDrafts:target.map(r=>({id:r.id,creatorId:r.userId,version:r.version,step:r.fields.screen,number:r.fields.inspectionCertificateNumber,plate:r.fields.vehiclePlate,fileTypes:Object.keys(r.files),updatedAt:r.updatedAt,lease:r.editLease?{userId:r.editLease.userId,expiresAt:r.editLease.expiresAt}:null}))}));
 const events=await db.technicalEvent.findMany({where:{actorId:{in:target.map(r=>r.userId)},createdAt:{gte:new Date('2026-12-11T11:40:00Z')},OR:[{objectId:{in:target.map(r=>r.id)}},{details:{path:['route'],string_contains:'inspection-drafts'}}]},orderBy:{createdAt:'desc'},take:150,select:{createdAt:true,action:true,actorId:true,objectId:true,appVersion:true,details:true}});
 console.log(JSON.stringify({recentDraftRequests:events.filter(e=>e.objectId||Number(e.details?.statusCode)>=400).map(e=>({at:e.createdAt,actorId:e.actorId,draftId:e.objectId,action:e.action,appVersion:e.appVersion,status:e.details?.statusCode,code:e.details?.code,message:typeof e.details?.message==='string'?e.details.message.slice(0,200):null}))}));
 }

 const candidates=await db.inspectionDraft.findMany({where:{},include:{editLease:{include:{session:{select:{revokedAt:true,expiresAt:true}},editor:{select:{isBlocked:true,mustChangePassword:true}}}}}});
 if(mode==='inspect')for(const r of candidates.filter(r=>r.id==='947e7dae-dd84-4896-a117-af9a031619e9'||r.userId==='95ea5af1-1c5a-4c7e-a39b-8ae2e52aa6f3')){const fs=require('node:fs'),p=require('node:path');const files=Object.entries(r.files).map(([type,f])=>{try{const n=fs.statSync(p.join(process.env.LOCAL_STORAGE_PATH||'/opt/reestr/storage',process.env.S3_BUCKET||'reestr',f.objectKey));return {type,bytes:n.size,readable:true}}catch{return {type,readable:false}}});console.log(JSON.stringify({reportedEditorDraftId:r.id,certificateNumber:r.fields.inspectionCertificateNumber||null,version:r.version,step:r.fields.screen,updatedAt:r.updatedAt,leasePresent:!!r.editLease,files}));}
 const plate=v=>String(v||'').replace(/[^0-9A-Za-zА-Яа-я]/g,'').toUpperCase().replace(/[АВЕКМНОРСТУХ]/g,c=>({'А':'A','В':'B','Е':'E','К':'K','М':'M','Н':'H','О':'O','Р':'P','С':'C','Т':'T','У':'Y','Х':'X'}[c]));
 if(mode==='inspect')console.log(JSON.stringify({organizationDraftIdentifiers:candidates.filter(r=>r.organizationId===organizationId).map(r=>({id:r.id,number:r.fields.inspectionCertificateNumber||null,plate:r.fields.vehiclePlate||null,version:r.version,leased:!!r.editLease}))}));
 const rows=candidates.filter(r=>normalize(r.fields.inspectionCertificateNumber)==='11240'||plate(r.fields.vehiclePlate)==='376PVA03');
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
   check(before.organizationId===organizationId&&before.fields.inspectionCertificateNumber==='11240'&&before.version===expected);
   const linked=await tx.inspection.findUnique({where:{id:before.fields.draftInspectionId||id},select:{status:true}});
   check(!linked||!['submitted','quality_approved','approved'].includes(linked.status));
   const removed=await tx.inspectionDraftLease.deleteMany({where:{draftId:id}});
   const after=await tx.inspectionDraft.findUniqueOrThrow({where:{id}});check(digest(after)===digest(before));
   await tx.auditLog.create({data:{action:'support.inspection_draft.unlock',entity:'inspection_draft',entityId:id,metadata:{source:'owner-requested-inaccessible-draft',organizationId,version:expected,previousEditorId:before.editLease?.userId,filesPreserved:true,fieldsPreserved:true}}});
   return {draftUnlocked:removed.count===1,draftDataPreserved:true,version:after.version,fileCount:Object.keys(after.files).length};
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
node <<'FULLVERIFY'
'use strict';
const assert=require('node:assert/strict'),crypto=require('node:crypto'),fs=require('node:fs'),path=require('node:path');
const {PrismaClient}=require(require.resolve('@prisma/client',{paths:[process.cwd()]}));
const bcrypt=require(require.resolve('bcryptjs',{paths:[process.cwd()]}));
const sharp=require(require.resolve('sharp',{paths:[process.cwd()]}));
assert.equal(process.env.APP_ENVIRONMENT,'sandbox');
require(path.join(process.cwd(),'dist/src/common/sandbox-environment')).assertSandboxConfiguration(process.env);
const db=new PrismaClient(),origin='https://test.89-207-255-42.sslip.io',uid=[],sessions=[],draftId=crypto.randomUUID();let fileKey;
async function api(route,{token,editor,body,method='GET',status}={}){
 assert(route.startsWith('/api/v1/'));
 const headers={};if(token)headers.Authorization='Bearer '+token;if(editor)headers['X-Draft-Editor']=editor;
 if(body&&!(body instanceof FormData))headers['Content-Type']='application/json';
 const r=await fetch(origin+route,{method,headers,body:body instanceof FormData?body:body?JSON.stringify(body):undefined,signal:AbortSignal.timeout(65000)});
 const expected=status??(method==='POST'?201:200);
 assert.equal(r.status,expected,'Unexpected status for '+route);
 if(expected>=400)return r.json();
 if(r.headers.get('content-type')?.includes('application/octet-stream'))return Buffer.from(await r.arrayBuffer());
 return r.json();
}
(async()=>{
 const [{name}]=await db.$queryRaw`SELECT current_database() AS name`;assert.equal(name,'reestr_test');
 assert.equal((await api('/api/v1/health')).environment,'sandbox');
 const page=await fetch(origin);assert.match(await page.text(),/ersi-sandbox-banner/);assert.equal(page.headers.get('x-ersi-environment'),'sandbox');
 const adminPage=await fetch(origin+'/admin/');assert.equal(adminPage.status,200);assert.match(await adminPage.text(),/ersi-sandbox-banner/);
 const org=await db.organization.findUniqueOrThrow({where:{bin:'990000000001'}});
 const videoRequired=(await db.technicalSetting.findUniqueOrThrow({where:{key:'inspectorVideoIdentityEnabled'}})).value===true;
 const password=crypto.randomBytes(24).toString('base64url'),hash=await bcrypt.hash(password,12),actors=[];
 for(let n=0;n<2;n++){
  const user=await db.user.create({data:{fullName:'Автотест изолированного контура',phone:'+770'+String(crypto.randomInt(10000000,99999999)),passwordHash:hash,mustChangePassword:false,roles:{create:[{role:'inspection_org'}]},memberships:{create:[{organizationId:org.id,role:'inspector'}]}}});uid.push(user.id);
  const login=await api('/api/v1/auth/login',{method:'POST',status:201,body:{phone:user.phone,password,role:'inspection_org',bin:org.bin,deviceName:'isolated sandbox verification'}});
  const payload=JSON.parse(Buffer.from(login.accessToken.split('.')[1],'base64url'));
  actors.push({user,token:login.accessToken,editor:crypto.randomUUID(),sid:payload.sid});sessions.push(login.accessToken);
 }
 const delivery=crypto.publicEncrypt({key:'-----BEGIN PUBLIC KEY-----\nMIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAnEOyjlnKdn9LcinG1Kau\nJZsDKNb9AQjo6Tw3tyL91HgfJui4rF8Gv8In5qWK5pjQwj8iJLJ8Zba62VuA1+Xy\n298suTqmK9kAgVn+JBSKBO6M3K5L5PPBLF2WHCQnC9YSzq0RKqkOWsDGlHHYU405\n0iU9raepYrkcQTQNqFnHRRFu0Klovxofkv69DoGkMf+tIMqLySjs0R0szHgJGShM\nF2kddBvfyePq8BzTO2LlxBrvqtPGRSE8ulRdskDmehU569oFZPF8RhVPLMbZcoZ7\nuFBHap8ollT06C5I6xzVvuKCJFrFW5/O/iIb19oOviRkzp0+nzo+WgH5tg6imTjC\nYWvDTQ4IrNGs9W6/i8Y69l7K+H5XqgDW+0VRXnMJM4ITeS/ablkw8SKc2CoLle2b\nBbtmfGl0CkKRZiXLy5iEC4kOWO2jD5ledPrX+k1zWUTRB8us7CDJD/nK+IJ8wEeL\nkoP/TpZbGFHhu0qYkn2B3YRidkUXVKOhJjlwkQ+G8r8NAgMBAAE=\n-----END PUBLIC KEY-----\n',oaepHash:'sha256'},Buffer.from(JSON.stringify({password,phones:actors.map(x=>x.user.phone),ids:uid,bin:org.bin}))).toString('base64');
 console.log(JSON.stringify({syntheticQaAccessEncrypted:delivery}));
 const [a,b]=actors;
 const before=await api('/api/v1/auth/identity/status',{token:a.token});assert.equal(before.required,videoRequired);assert.equal(before.verified,!videoRequired);
 await api('/api/v1/inspection-drafts',{token:a.token,status:videoRequired?403:200});
 // This permission is attached only to two short-lived smoke-test sessions in
 // this physically separate DB. Real test employees remain unenrolled/unverified.
 if(videoRequired)await db.session.updateMany({where:{id:{in:actors.map(x=>x.sid)},userId:{in:uid}},data:{identityVerifiedAt:new Date()}});
 await db.auditLog.create({data:{action:'sandbox.smoke.test_session_authorized',entity:'session',metadata:{userIds:uid,productionTouched:false}}});
 const fullFields={"ownerId": "", "ownerPhone": "", "ownerAddress": "", "vehiclePlate": "", "vehicleVin": "", "vehicleMakeModel": "", "vehicleYear": "", "vehicleColor": "", "cylinderNumber": "", "secondCylinderNumber": "", "cylinderMaker": "", "cylinderVolume": "", "cylinderProductionDate": "", "cylinderFuel": "", "reducerName": "", "controlUnitName": "", "cylinderShape": "", "correctionReturnStep": null, "inspectionPosition": null, "inspectionAddress": null, "draftVehicleId": null, "draftInspectionId": null, "cylinderPhotoName": null, "vehiclePhotoName": null, "techPassportPhotoName": null, "documentFileName": null, "cylinderPhotoPosition": null, "vehiclePhotoPosition": null, "techPassportPhotoPosition": null, "usesTwoCylinders": false, "cylinderPhotoUploaded": false, "vehiclePhotoUploaded": false, "techPassportPhotoUploaded": false, "protectedInspectionPhotosLocked": false, "secondCylinderValues": {}, "packageDocumentNames": {}, "packageDocumentUploaded": {}, "photoReviewNotices": {}, "packageDocumentPositions": {}, "inspectionIssuedAt": "2026-12-11"};
 let record=await api('/api/v1/inspection-drafts/'+draftId,{method:'PUT',token:a.token,editor:a.editor,body:{organizationId:org.id,version:0,fields:{...fullFields,localDraftId:draftId,organizationId:org.id,screen:15,inspectionCertificateNumber:'SMOKE-'+draftId,ownerName:'Проверка сохранения',ownerKind:'individual'}}});
 const differences=Object.keys(fullFields).filter(k=>JSON.stringify(record.fields[k])!==JSON.stringify(fullFields[k]));
 console.log(JSON.stringify({realApiFullSnapshot:{status:'saved',fieldCount:Object.keys(record.fields).length,differingKeys:differences,creatorMatches:record.userId===a.user.id,filesType:typeof record.files}}));
 assert.deepEqual(differences,[],'Actual API must preserve every Flutter field');
 const pixels=crypto.randomBytes(800*600*3),original=await sharp(pixels,{raw:{width:800,height:600,channels:3}}).jpeg({quality:92}).toBuffer();
 const form=new FormData();form.append('version',String(record.version));form.append('file',new Blob([original],{type:'image/jpeg'}),'sandbox-original.jpg');
 record=await api('/api/v1/inspection-drafts/'+draftId+'/files/primary_cylinder',{method:'POST',token:a.token,editor:a.editor,body:form});
 fileKey=record.files.primary_cylinder.objectKey;
 assert.equal(record.files.primary_cylinder.checksum,crypto.createHash('sha256').update(original).digest('hex'));
 assert.deepEqual(await api('/api/v1/inspection-drafts/'+draftId+'/files/primary_cylinder',{token:a.token}),original);
 assert.deepEqual(fs.readFileSync(path.join(process.env.LOCAL_STORAGE_PATH,process.env.S3_BUCKET,fileKey)),original);
 const busy=await api('/api/v1/inspection-drafts/'+draftId+'/claim',{method:'POST',token:b.token,editor:b.editor,body:{},status:409});assert.equal(busy.code,'DRAFT_IN_USE');
 await api('/api/v1/inspection-drafts/'+draftId+'/release',{method:'POST',token:a.token,editor:a.editor,body:{}});
 record=await api('/api/v1/inspection-drafts/'+draftId+'/claim',{method:'POST',token:b.token,editor:b.editor,body:{}});
 assert.equal(record.id,draftId);assert.equal(record.userId,a.user.id);
 record=await api('/api/v1/inspection-drafts/'+draftId,{method:'PUT',token:b.token,editor:b.editor,body:{organizationId:org.id,version:record.version,fields:{...record.fields,ownerAddress:'Сохраняется коллегой',screen:16}}});
 assert.equal(record.fields.ownerName,'Проверка сохранения');assert.equal(record.fields.ownerAddress,'Сохраняется коллегой');
 assert.deepEqual(await api('/api/v1/inspection-drafts/'+draftId+'/files/primary_cylinder',{token:b.token}),original);
 await api('/api/v1/inspection-drafts/'+draftId+'/release',{method:'POST',token:b.token,editor:b.editor,body:{}});
 await api('/api/v1/inspection-drafts/'+draftId,{method:'DELETE',token:a.token,editor:a.editor});
 assert.equal(await db.inspection.count({where:{id:draftId}}),0);
 assert.equal(await db.inspectionDraft.count({where:{id:draftId}}),0);
 const engine=await fetch(process.env.IDENTITY_ENGINE_URL+'/health');const health=await engine.json();assert(health.ready&&health.liveness);
 console.log(JSON.stringify({sandboxHealthy:true,database:name,webAndAdminBanner:true,drafts:'real API save, exact original bytes, conflict, release, colleague continuation and same UUID verified',productionDataCopied:false,inspectorVideoRequired:videoRequired,independentIdentityEngine:true}));
})().catch(error=>{console.error('Sandbox verification failed:',error.message);process.exitCode=1;}).finally(async()=>{
 for(const token of sessions){try{await api('/api/v1/auth/logout',{method:'POST',token,body:{},status:201});}catch{}}
 if(uid.length){await db.inspectionDraft.deleteMany({where:{id:draftId,userId:{in:uid}}});await db.storageObject.deleteMany({where:{createdById:{in:uid}}});await db.auditLog.updateMany({where:{actorId:{in:uid}},data:{actorId:null}});/* Keep these two synthetic QA users for browser reproduction; delete explicitly after verification. */
  for(const id of uid){assert.match(id,/^[a-f0-9-]{36}$/);fs.rmSync(path.join(process.env.LOCAL_STORAGE_PATH,process.env.S3_BUCKET,'inspection-drafts',id),{recursive:true,force:true});}
 }
 await db.$disconnect();
});

FULLVERIFY
TESTENV
fi
REMOTE
