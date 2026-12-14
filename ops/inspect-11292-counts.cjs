'use strict';
const {PrismaClient}=require('/opt/reestr/app/backend/node_modules/@prisma/client');
const db=new PrismaClient({log:[]});
(async()=>{
 const organization=await db.organization.findUniqueOrThrow({where:{bin:'220340010835'},select:{id:true}});
 const scope={organizationId:organization.id};
 const inspections=await db.inspection.findMany({where:{...scope,certificateNumber:'11292'},select:{id:true,status:true,vehicleId:true,createdById:true,certificate:{select:{id:true}},_count:{select:{photos:true}}}});
 const drafts=await db.inspectionDraft.findMany({where:{...scope,fields:{path:['inspectionCertificateNumber'],equals:'11292'}},select:{id:true,userId:true,fields:true,files:true}});
 const targetInspectionCount=await db.inspection.count({where:{...scope,certificateNumber:'11291'}});
 const targetCertificateCount=await db.certificate.count({where:{...scope,number:'11291'}});
 const targetDraftCount=await db.inspectionDraft.count({where:{...scope,fields:{path:['inspectionCertificateNumber'],equals:'11291'}}});
 const certificates=await db.certificate.count({where:{...scope,number:'11292'}});
 console.log(JSON.stringify({number:'11292',targetInspectionCount,targetCertificateCount,targetDraftCount,inspectionCount:inspections.length,certificateCount:certificates,draftCount:drafts.length,inspections:inspections.map(i=>({status:i.status,photoCount:i._count.photos,hasCertificate:!!i.certificate})),drafts:drafts.map(d=>({fileCount:Object.keys(d.files||{}).length,screen:d.fields.screen,hasLinkedInspection:!!d.fields.draftInspectionId,matchingInspection:inspections.map(i=>({sameCreator:i.createdById===d.userId,sameVehicle:i.vehicleId===d.fields.draftVehicleId,linksToThisInspection:i.id===d.fields.draftInspectionId}))}))}));
})().catch(()=>{console.error('Read-only aggregate lookup failed');process.exitCode=1}).finally(()=>db.$disconnect());
