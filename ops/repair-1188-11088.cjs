'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs/promises'),path=require('node:path');
const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
const db=new PrismaClient({log:[]});
const removeId='ec2a3df0-d1bc-4542-abc4-0a6c8841123a',targetId='0f295619-31c4-4788-86ae-c060c2eada0e',emptyId='0929a008-b4f9-4c21-bc7d-c863972464f2';
const ownerId='26cb4109-ca37-4d61-ac46-c47ab1f71b42',orgId='716c5c26-dfe4-4dce-b9f8-32ce3cf8d85f',actorId='5e0944a8-f163-48c2-a62f-efff903e420b';
const requestKey='owner-2026-12-04-delete-1188-correct-011088';
const include={photos:{orderBy:{id:'asc'}},certificate:true,vehicle:{include:{owners:true,cylinders:true}}};
const stable=x=>Object.fromEntries(Object.entries(x).filter(([k])=>!['certificateNumber','updatedAt','certificate'].includes(k)));
async function references(key){
 const [photos,certificates,drafts]=await Promise.all([db.inspectionPhoto.count({where:{objectKey:key}}),db.certificate.count({where:{pdfObjectKey:key}}),db.$queryRaw`SELECT count(*)::int AS n FROM "InspectionDraft" d CROSS JOIN LATERAL jsonb_each(d.files) f WHERE f.value->>'objectKey'=${key}`]);
 return photos+certificates+drafts[0].n;
}
async function cleanup(metadata){
 assert.equal(process.env.STORAGE_DRIVER,'local');
 const root=await fs.realpath(path.join(process.env.LOCAL_STORAGE_PATH||'/opt/reestr/storage',process.env.S3_BUCKET||'ersi-gbo'));
 let deleted=0,shared=0;
 for(const key of metadata.keys){
  if(await references(key)){shared++;continue;}
  const file=path.resolve(root,key);assert(file.startsWith(root+path.sep));
  try{const real=await fs.realpath(file);assert(real.startsWith(root+path.sep));await fs.unlink(real);deleted++;}catch(e){if(e.code!=='ENOENT')throw e;}
  await db.storageObject.deleteMany({where:{objectKey:key}});
 }
 return{deletedFiles:deleted,sharedFilesPreserved:shared};
}
(async()=>{
 const mode=process.argv[2];assert(['inspect','apply'].includes(mode));
 const actor=await db.user.findUnique({where:{id:actorId},include:{roles:true}});assert(actor&&!actor.isBlocked&&actor.roles.some(r=>r.role==='super_admin'));
 const prior=await db.auditLog.findFirst({where:{action:'inspection.owner.repair',entityId:targetId,metadata:{path:['requestKey'],equals:requestKey}}});
 if(prior){assert.equal(mode,'apply');console.log(JSON.stringify({alreadyApplied:true,...await cleanup(prior.metadata)}));return;}
 const removed=await db.inspection.findUnique({where:{id:removeId},include});
 const target=await db.inspection.findUnique({where:{id:targetId},include});
 const empty=await db.inspection.findUnique({where:{id:emptyId},include});
 for(const row of [removed,target,empty]){assert(row);assert.equal(row.organizationId,orgId);assert.equal(row.createdById,ownerId);}
 assert.equal(removed.certificateNumber,'1188');assert.equal(removed.status,'rejected');assert.equal(removed.certificate,null);
 assert.equal(target.certificateNumber,'011088');assert(['submitted','quality_approved','approved'].includes(target.status));assert(target.photos.length>=8);
 assert.equal(empty.certificateNumber,'11088');assert.equal(empty.status,'draft');assert.equal(empty.photos.length,0);assert.equal(empty.certificate,null);assert.equal(empty.submittedAt,null);assert.equal(empty.vehicleId,target.vehicleId);
 const drafts=(await db.inspectionDraft.findMany({where:{userId:ownerId,organizationId:orgId}})).filter(d=>d.fields.draftInspectionId===removeId||String(d.fields.inspectionCertificateNumber)==='1188');
 const keys=new Set(removed.photos.map(p=>p.objectKey));
 for(const d of drafts)for(const file of Object.values(d.files))if(file?.objectKey)keys.add(file.objectKey);
 const stored=await db.storageObject.findMany({where:{OR:[{objectKey:{startsWith:`inspections/${removeId}/`}},...drafts.map(d=>({objectKey:{startsWith:`inspection-drafts/${ownerId}/${d.id}/`}}))]}});
 for(const file of stored)keys.add(file.objectKey);
 for(const key of keys)assert(key.startsWith(`inspections/${removeId}/`)||drafts.some(d=>key.startsWith(`inspection-drafts/${ownerId}/${d.id}/`)));
 console.log(JSON.stringify({mode,deleteNumber:'1188',deleteAttachments:removed.photos.length,privateDrafts:drafts.length,filesToCheck:keys.size,correctFrom:'011088',correctTo:'11088',targetStatus:target.status,targetAttachments:target.photos.length,emptyDuplicateWillBeArchived:true}));
 if(mode==='inspect')return;
 assert.equal(process.env.STORAGE_DRIVER,'local');
 const root=await fs.realpath(path.join(process.env.LOCAL_STORAGE_PATH||'/opt/reestr/storage',process.env.S3_BUCKET||'ersi-gbo'));
 const backup=await fs.mkdtemp('/opt/reestr/backups/owner-inspection-repair-');await fs.chmod(backup,0o700);
 for(const key of keys){
  const source=path.resolve(root,key),dest=path.resolve(backup,'files',key);assert(source.startsWith(root+path.sep));assert(dest.startsWith(backup+path.sep));
  try{const real=await fs.realpath(source);assert(real.startsWith(root+path.sep));await fs.mkdir(path.dirname(dest),{recursive:true,mode:0o700});await fs.copyFile(real,dest);}catch(e){if(e.code!=='ENOENT'||removed.photos.some(p=>p.objectKey===key)||drafts.some(d=>Object.values(d.files).some(f=>f?.objectKey===key)))throw e;}
 }
 const metadata={requestKey,keys:[...keys],backup,oldNumber:'011088',newNumber:'11088',deletedId:removeId,archivedDuplicateId:emptyId};
 await fs.writeFile(path.join(backup,'preimage.json'),JSON.stringify({removed,target,empty,drafts,metadata}),{mode:0o600});
 await db.$transaction(async tx=>{
  for(const id of [removeId,targetId,emptyId].sort())await tx.$queryRaw`SELECT id FROM "Inspection" WHERE id=${id} FOR UPDATE`;
  const currentTarget=await tx.inspection.findUnique({where:{id:targetId},include});assert.deepEqual(currentTarget,target);
  assert.deepEqual(await tx.inspection.findUnique({where:{id:removeId},include}),removed);
  assert.deepEqual(await tx.inspection.findUnique({where:{id:emptyId},include}),empty);
  const occupied=await tx.inspection.findUnique({where:{organizationId_certificateNumber:{organizationId:orgId,certificateNumber:'11088'}}});assert.equal(occupied.id,emptyId);
  const cert=await tx.certificate.findUnique({where:{organizationId_number:{organizationId:orgId,number:'11088'}}});assert(!cert||cert.inspectionId===targetId);
  await tx.inspection.update({where:{id:emptyId},data:{certificateNumber:null,status:'blocked',notes:[empty.notes,'Пустой старый дубликат архивирован при исправлении 011088 → 11088 по запросу владельца.'].filter(Boolean).join('\n')}});
  await tx.inspection.update({where:{id:targetId},data:{certificateNumber:'11088'}});
  if(target.certificate)await tx.certificate.update({where:{id:target.certificate.id},data:{number:'11088'}});
  for(const draft of drafts){
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${draft.id} FOR UPDATE`;
   assert.deepEqual(await tx.inspectionDraft.findUnique({where:{id:draft.id}}),draft);
   await tx.inspectionDraft.delete({where:{id:draft.id}});
  }
  await tx.notification.deleteMany({where:{entity:'inspection',entityId:removeId}});
  await tx.inspectionDeviation.deleteMany({where:{inspectionId:removeId}});
  await tx.inspection.delete({where:{id:removeId}});
  const refs=await tx.inspection.count({where:{vehicleId:removed.vehicleId}}),issued=await tx.certificate.count({where:{vehicleId:removed.vehicleId}});
  if(!refs&&!issued&&removed.vehicleId!==target.vehicleId)await tx.vehicle.delete({where:{id:removed.vehicleId}});
  const after=await tx.inspection.findUnique({where:{id:targetId},include});assert.equal(after.certificateNumber,'11088');assert.deepEqual(stable(after),stable(target));
  if(target.certificate)assert.deepEqual({...after.certificate,number:target.certificate.number},target.certificate);
  await tx.auditLog.create({data:{actorId,action:'inspection.owner.repair',entity:'inspection',entityId:targetId,metadata:{...metadata,targetStatus:target.status,attachmentsPreserved:target.photos.length,deletedPrivateDrafts:drafts.map(d=>d.id)}}});
 },{isolationLevel:'Serializable',timeout:30000});
 console.log(JSON.stringify({applied:true,deletedNumber:'1188',correctedNumber:'11088',targetStatus:target.status,targetAttachments:target.photos.length,...await cleanup(metadata)}));
})().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>db.$disconnect());
