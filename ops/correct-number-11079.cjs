'use strict';
const assert=require('node:assert/strict');
const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
const db=new PrismaClient({log:[]});
const targetId='a769955f-b11c-4f8f-9a6d-836d9c7c6f7c';
const duplicateId='f495079c-ad8b-4b8a-950c-6125d74fc355';
const organizationId='716c5c26-dfe4-4dce-b9f8-32ce3cf8d85f';
const vehicleId='fa5c1019-724a-42e5-a8d6-936b4a10d54b';
const creatorId='1180dfc7-0257-4ebb-ae4b-5deebbfd34c4';
const actorId='5e0944a8-f163-48c2-a62f-efff903e420b';
const oldNumber='1.1079',newNumber='11079';
const requestKey='owner-2026-12-04-remove-internal-dot-11079';
const include={photos:{orderBy:{id:'asc'}},certificate:true};
function target(row){
 assert(row);assert.equal(row.organizationId,organizationId);
 assert.equal(row.vehicleId,vehicleId);assert.equal(row.createdById,creatorId);
 assert.equal(row.certificateNumber,oldNumber);
 assert(['quality_approved','approved'].includes(row.status));
 assert.equal(row.photos.length,9);assert(row.qualityConfirmedAt);
 if(row.certificate){assert.equal(row.certificate.number,oldNumber);assert.equal(row.certificate.inspectionId,targetId);}
}
function duplicate(row){
 assert(row);assert.equal(row.organizationId,organizationId);
 assert.equal(row.vehicleId,vehicleId);assert.equal(row.createdById,creatorId);
 assert.equal(row.certificateNumber,newNumber);assert.equal(row.status,'draft');
 assert.equal(row.photos.length,0);assert.equal(row.certificate,null);
 assert.equal(row.submittedAt,null);assert.equal(row.submittedById,null);
 assert.equal(row.qualityConfirmedAt,null);assert.equal(row.approvedAt,null);
}
const stable=(row,omit)=>Object.fromEntries(Object.entries(row).filter(([k])=>!omit.includes(k)));
(async()=>{
 const mode=process.argv[2];assert(['inspect','apply'].includes(mode));
 const actor=await db.user.findUnique({where:{id:actorId},include:{roles:true}});
 assert(actor&&!actor.isBlocked&&actor.roles.some(r=>r.role==='super_admin'));
 const result=await db.$transaction(async tx=>{
  if(mode==='apply'){
   for(const id of [targetId,duplicateId].sort())await tx.$queryRaw`SELECT id FROM "Inspection" WHERE id=${id} FOR UPDATE`;
  }
  const current=await tx.inspection.findUnique({where:{id:targetId},include});
  const old=await tx.inspection.findUnique({where:{id:duplicateId},include});
  const prior=await tx.auditLog.findFirst({where:{action:'inspection.number.corrected',entityId:targetId,metadata:{path:['requestKey'],equals:requestKey}}});
  if(prior){assert.equal(current.certificateNumber,newNumber);return{alreadyApplied:true,number:newNumber,status:current.status,attachments:current.photos.length};}
  target(current);duplicate(old);
  const occupied=await tx.inspection.findMany({where:{organizationId,certificateNumber:newNumber},select:{id:true}});
  assert.deepEqual(occupied.map(r=>r.id),[duplicateId]);
  const cert=await tx.certificate.findUnique({where:{organizationId_number:{organizationId,number:newNumber}}});
  assert(!cert||cert.inspectionId===targetId,'Another certificate already uses the destination');
  if(mode==='inspect')return{mode,oldNumber,newNumber,status:current.status,attachments:current.photos.length,duplicateHasAttachments:false,sameVehicleAndInspector:true};
  const preimage=JSON.parse(JSON.stringify({inspection:current,duplicate:old}));
  const archived=await tx.inspection.update({where:{id:duplicateId},data:{certificateNumber:null,status:'blocked',notes:[old.notes,'Старый дубликат сохранён в истории. Заполненная инспекция исправлена с №1.1079 на №11079 по запросу владельца.'].filter(Boolean).join('\n')}});
  assert.deepEqual(stable(archived,['certificateNumber','status','notes','updatedAt']),stable(old,['certificateNumber','status','notes','updatedAt','photos','certificate']));
  const updated=await tx.inspection.update({where:{id:targetId},data:{certificateNumber:newNumber},include});
  if(current.certificate)await tx.certificate.update({where:{id:current.certificate.id},data:{number:newNumber}});
  const after=await tx.inspection.findUnique({where:{id:targetId},include});
  assert.equal(after.certificateNumber,newNumber);
  assert.deepEqual(stable(after,['certificateNumber','updatedAt','certificate']),stable(current,['certificateNumber','updatedAt','certificate']));
  assert.deepEqual(after.photos,current.photos);
  if(current.certificate)assert.deepEqual(stable(after.certificate,['number']),stable(current.certificate,['number']));
  await tx.auditLog.create({data:{actorId,action:'inspection.number.corrected',entity:'inspection',entityId:targetId,metadata:{requestKey,oldNumber,newNumber,duplicateId,source:'owner-authorized-support',preimage,statusPreserved:true,photosPreserved:true,runId:process.env.GITHUB_RUN_ID}}});
  return{mode,number:after.certificateNumber,status:after.status,attachments:after.photos.length,duplicateArchived:true,statusPreserved:true,photosPreserved:true};
 },{isolationLevel:'Serializable',timeout:30000});
 console.log(JSON.stringify(result));
})().catch(e=>{console.error(e.message);process.exitCode=1;}).finally(()=>db.$disconnect());
