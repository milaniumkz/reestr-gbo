import { validPoint } from "./submission-radius";
import {isDeepStrictEqual} from 'node:util';
import {activeDraftLease,draftBusy,editorName,leaseInclude,requireDraftLease,DRAFT_LEASE_MS,draftTokenHash} from './draft-lease';
import {BadRequestException,ConflictException,ForbiddenException,Injectable,NotFoundException} from '@nestjs/common';
import {createHash} from 'node:crypto';
import {PrismaService} from '../prisma/prisma.service';
import {StorageService} from '../storage/storage.service';
import {RequestUser} from '../common/current-user';
import {hasInspectorMembership} from '../identity/identity-policy';
import {UploadedInspectionFile} from './inspections.service';
import {PhotoModerationService} from '../photo-moderation/photo-moderation.service';
const uuid=/^[a-f\d]{8}-[a-f\d]{4}-[a-f\d]{4}-[a-f\d]{4}-[a-f\d]{12}$/i;
const allowed=new Set(('screen correctionReturnStep inspectionPosition inspectionAddress organizationId inspectionCertificateNumber ownerId ownerName ownerPhone ownerAddress ownerKind inspectionIssuedAt vehiclePlate vehicleVin vehicleMakeModel vehicleYear vehicleColor cylinderNumber secondCylinderNumber cylinderMaker cylinderVolume cylinderProductionDate cylinderFuel reducerName controlUnitName cylinderShape draftVehicleId draftInspectionId cylinderPhotoName vehiclePhotoName techPassportPhotoName documentFileName usesTwoCylinders cylinderPhotoUploaded vehiclePhotoUploaded techPassportPhotoUploaded protectedInspectionPhotosLocked secondCylinderValues packageDocumentNames packageDocumentUploaded photoReviewNotices cylinderPhotoPosition vehiclePhotoPosition techPassportPhotoPosition packageDocumentPositions localDraftId').split(' '));
const types=new Set(('primary_cylinder primary_vehicle primary_tech cylinder_label_2 tech_passport_back applicant_application applicant_questionnaire gas_work_record cylinder_work_record gas_inspection_report cylinder_inspection_report cylinder_work_record_2 cylinder_inspection_report_2 certificate_document certificate_document_2').split(' '));
export const draftPhotoType=(type:string)=>({primary_cylinder:'cylinder_label',primary_vehicle:'vehicle_photo',primary_tech:'tech_passport'}[type]??type);
type DraftFile={objectKey:string;name:string;checksum:string;mime:string};
const changed=()=>new ConflictException('Черновик изменён на другом устройстве. Откройте его заново из списка черновиков.');
const includeDraft={user:{select:{fullName:true,phone:true}},editLease:{include:leaseInclude}} as const;
@Injectable()
export class InspectionDraftsService {
 constructor(private readonly db:PrismaService,private readonly storage:StorageService,private readonly moderation:PhotoModerationService){}
 private async inspector(actor:RequestUser){
  const user=await this.db.user.findUnique({where:{id:actor.sub},include:{roles:true,memberships:{select:{role:true}}}});
  if(!user||user.isBlocked||!hasInspectorMembership(user))throw new ForbiddenException('Черновики доступны только инспектору');
 }
 private async organization(actor:RequestUser,id:string,db:any=this.db){
  if(typeof id!=='string'||!uuid.test(id))throw new BadRequestException('Недопустимый инспекционный орган');
  const m=await db.organizationMember.findFirst({where:{userId:actor.sub,organizationId:id,role:{in:['inspector','inspection_org']},organization:{status:'active',type:'inspection_org'}}});
  if(!m)throw new ForbiddenException('Нет доступа к инспекционному органу');
 }
 private scope(actor:RequestUser){return {type:'inspection_org',status:'active',members:{some:{userId:actor.sub,role:{in:['inspector','inspection_org']}}}};}
 private fields(value:unknown,organizationId:string,id:string){
  if(!value||typeof value!=='object'||Array.isArray(value)||Buffer.byteLength(JSON.stringify(value))>150000)throw new BadRequestException('Недопустимые данные черновика');
  const f=value as Record<string,any>;
  if(!Number.isInteger(f.screen)||f.screen<15||f.screen>23)throw new BadRequestException('Недопустимый шаг черновика');
  if(f.correctionReturnStep!=null&&(!Number.isInteger(f.correctionReturnStep)||f.correctionReturnStep<16||f.correctionReturnStep>23))throw new BadRequestException('Недопустимый шаг черновика');
  if(Object.keys(f).some(k=>!allowed.has(k)))throw new BadRequestException('Неизвестное поле черновика');
  return {...f,organizationId,localDraftId:id};
 }
 private dto(row:any,actor:RequestUser){
  const {user,editLease,...data}=row,active=activeDraftLease(editLease);
  return {...data,authorName:[user?.fullName,user?.phone].filter(Boolean).join(' · '),locked:active&&editLease.userId!==actor.sub,editorName:active?editorName(editLease):null,leaseExpiresAt:active?editLease.expiresAt:null};
 }
 private async shared(actor:RequestUser,id:string,db:any=this.db){
  if(!uuid.test(id))throw new BadRequestException('Недопустимый номер черновика');
  const row=await db.inspectionDraft.findFirst({where:{id,organization:this.scope(actor)},include:includeDraft});
  if(!row)throw new NotFoundException('Черновик не найден');
  // Parse the original numeric literals in JS, avoiding a second floating-point
  // conversion in the ORM. Never mix two revisions on a concurrent GET.
  if(row.fields.inspectionPosition || Object.keys(row.fields).some(k=>k.endsWith('Position')&&row.fields[k])){
   const [exact]=await db.$queryRaw`SELECT fields::text AS payload FROM "InspectionDraft" WHERE id=${id} AND version=${row.version}`;
   if(exact)row.fields=JSON.parse(exact.payload);
  }
  return row;
 }
 private async open(row:any,db:any=this.db){
  const linked=(row.fields as any)?.draftInspectionId,id=typeof linked==='string'&&uuid.test(linked)?linked:row.id;
  const inspection=await db.inspection.findUnique({where:{id},select:{organizationId:true,status:true}});
  if(inspection&&inspection.organizationId!==row.organizationId)throw new ForbiddenException('Нет доступа к инспекции');
  if(inspection&&!['draft','rejected'].includes(inspection.status))throw new ConflictException({code:'DRAFT_DELIVERED',message:'Инспекция уже отправлена в отдел качества. Обновите список инспекций.'});
 }
 private async renew(tx:any,actor:RequestUser,row:any,explicit=false,token?:string,heartbeat=false,takeoverOwn=false){
  if(!actor.sid)throw new ForbiddenException('Войдите заново');
  const old=await tx.inspectionDraftLease.findUnique({where:{draftId:row.id},include:leaseInclude});
  const same=old?.userId===actor.sub&&old?.sessionId===actor.sid&&old?.tokenHash===draftTokenHash(actor,token);
  if(heartbeat&&!same)throw new ConflictException({code:'DRAFT_LEASE_REQUIRED',message:'Откройте общий черновик из списка, чтобы продолжить редактирование. Данные на телефоне сохранены.'});
  // Explicit recovery may fence a dead browser of the same verified inspector.
  // Heartbeats and ordinary writes never take ownership from another editor.
  const ownRecovery=explicit&&!heartbeat&&takeoverOwn&&old?.userId===actor.sub;
  if(activeDraftLease(old)&&!same&&!ownRecovery)throw draftBusy(old);
  if(!explicit&&!same)throw new ConflictException({code:'DRAFT_LEASE_REQUIRED',message:'Откройте общий черновик из списка, чтобы продолжить редактирование. Данные на телефоне сохранены.'});
  const session=await tx.session.findUnique({where:{id:actor.sid},include:{user:true}});
  if(!session||session.userId!==actor.sub||session.revokedAt||session.expiresAt<=new Date()||session.user.isBlocked||session.user.mustChangePassword||(actor.pv!=null&&session.user.passwordVersion!==actor.pv))throw new ForbiddenException('Войдите заново');
  const data={userId:actor.sub,sessionId:actor.sid,tokenHash:draftTokenHash(actor,token),expiresAt:new Date(Date.now()+DRAFT_LEASE_MS)};
  await tx.inspectionDraftLease.upsert({where:{draftId:row.id},update:data,create:{draftId:row.id,...data}});
  if(explicit&&!same)await tx.auditLog.create({data:{actorId:actor.sub,action:'inspection.draft.claim',entity:'inspection_draft',entityId:row.id,metadata:{organizationId:row.organizationId,creatorId:row.userId,previousEditorId:old?.userId??null,version:row.version}}});
 }
 async list(actor:RequestUser){
  await this.inspector(actor);
  const items=await this.db.inspectionDraft.findMany({where:{organization:this.scope(actor)},include:includeDraft,orderBy:{updatedAt:'desc'},take:100});
  const ids=[...new Set(items.map(row=>(row.fields as any)?.draftInspectionId||row.id).filter((id):id is string=>typeof id==='string'&&uuid.test(id)))];
  const delivered=ids.length?await this.db.inspection.findMany({where:{id:{in:ids},status:{in:['submitted','quality_approved','approved']}},select:{id:true,organizationId:true}}):[];
  const sent=new Map(delivered.map(row=>[row.id,row.organizationId]));
  return {items:items.filter(row=>sent.get((row.fields as any)?.draftInspectionId||row.id)!==row.organizationId).map(row=>this.dto(row,actor))};
 }
 async detail(actor:RequestUser,id:string){await this.inspector(actor);return this.dto(await this.shared(actor,id),actor);}
 async claim(actor:RequestUser,id:string,token?:string,heartbeat=false,takeoverOwn=false){
  await this.inspector(actor);return this.db.$transaction(async tx=>{
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
   const row=await this.shared(actor,id,tx);await this.open(row,tx);await this.renew(tx,actor,row,true,token,heartbeat,takeoverOwn);
   return this.dto(await this.shared(actor,id,tx),actor);
  });
 }
 async release(actor:RequestUser,id:string,token?:string,leaseExpiresAt?:string){
  if(leaseExpiresAt!=null&&(typeof leaseExpiresAt!=='string'||!Number.isFinite(Date.parse(leaseExpiresAt))))throw new BadRequestException('Недопустимая блокировка черновика');
  await this.inspector(actor);
  return this.db.$transaction(async tx=>{
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
   await this.shared(actor,id,tx);
   await tx.inspectionDraftLease.deleteMany({where:{draftId:id,userId:actor.sub,sessionId:actor.sid??'',tokenHash:draftTokenHash(actor,token),...(leaseExpiresAt?{expiresAt:new Date(leaseExpiresAt)}:{})}});
   return {ok:true};
  });
 }
 async assertEditable(actor:RequestUser,id:string,token?:string){
  await this.inspector(actor);await this.db.$transaction(async tx=>{
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
   const row=await this.shared(actor,id,tx);await this.open(row,tx);await requireDraftLease(tx,actor,id,token);
  });
 }
 // An unacknowledged first checkpoint may race GPS and the first photo.
 // Never rebase edits to an existing business value or any uploaded file.
 private canAdvance(row:any,next:Record<string,any>,actor:RequestUser,token?:string){
  const old=row.fields, lease=row.editLease;
  if(!token||row.userId!==actor.sub||lease?.userId!==actor.sub||lease.sessionId!==actor.sid||
     lease.tokenHash!==draftTokenHash(actor,token)||Object.keys(row.files??{}).length||
     old.draftInspectionId||next.draftInspectionId||old.screen>next.screen||next.screen>19)return false;
  if(typeof next.ownerName!=="string"||!next.ownerName.trim()||!next.inspectionCertificateNumber)return false;
  for(const [key,value] of Object.entries(old)){
   if(key==='screen'||value==null||value===''||isDeepStrictEqual(value,next[key]))continue;
   if(key==='inspectionPosition'){
    const point=next[key];
    if(!point||!Number.isFinite(point.latitude)||!Number.isFinite(point.longitude)||
       Math.abs(point.latitude)>90||Math.abs(point.longitude)>180)return false;
    continue;
   }
   return false;
  }
  return true;
 }
 async save(actor:RequestUser,id:string,input:{organizationId:string;version:number;fields:unknown},token?:string){
  if(!uuid.test(id)||!Number.isInteger(input.version)||input.version<0)throw new BadRequestException('Недопустимый черновик');
  await this.inspector(actor);await this.organization(actor,input.organizationId);
  const fields=this.fields(input.fields,input.organizationId,id);
  try{return await this.db.$transaction(async tx=>{
   if(input.version===0&&!(await tx.inspectionDraft.findFirst({where:{id},select:{id:true}}))){
    const row=await tx.inspectionDraft.create({data:{id,userId:actor.sub,organizationId:input.organizationId,fields}});
    await this.open(row,tx);await this.renew(tx,actor,row,true,token);
   }else{
    await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
    const row=await this.shared(actor,id,tx);
    if(row.organizationId!==input.organizationId)throw new ForbiddenException('Инспекционный орган черновика менять нельзя');
    if(row.version!==input.version){
     if(input.version>row.version||!this.canAdvance(row,fields,actor,token))throw changed();
     if(!isDeepStrictEqual(row.fields.inspectionPosition,(fields as any).inspectionPosition)){
      await tx.auditLog.create({data:{actorId:actor.sub,action:'inspection.draft.location_reconciled',entity:'inspection_draft',entityId:id,metadata:{previousPosition:row.fields.inspectionPosition??null,version:row.version}}});
     }
    }
    if(validPoint(row.fields.inspectionPosition)){
     (fields as any).inspectionPosition=row.fields.inspectionPosition;
    }
    await this.open({...row,fields},tx);await this.renew(tx,actor,row,false,token);
    if(isDeepStrictEqual(row.fields,fields)&&input.version!==row.version)return this.dto(await this.shared(actor,id,tx),actor);
    await tx.inspectionDraft.update({where:{id},data:{fields,version:{increment:1}}});
   }
   // Keep exact JSON for subsequent file acknowledgements as well as the PUT.
   if(Object.entries(fields).some(([key,value])=>key.endsWith('Position')&&value)){
    const payload=JSON.stringify(fields);
    await tx.$executeRaw`UPDATE "InspectionDraft" SET fields=${payload}::jsonb WHERE id=${id} AND fields IS DISTINCT FROM ${payload}::jsonb`;
   }
   return this.dto(await this.shared(actor,id,tx),actor);
  });}catch(e:any){if(e.code==='P2002')throw changed();throw e;}
 }
 async upload(actor:RequestUser,id:string,type:string,version:number,file:UploadedInspectionFile,token?:string){
  await this.inspector(actor);
  if(!types.has(type)||!file?.buffer?.length||file.buffer.length>12*1024*1024||!Number.isInteger(version))throw new BadRequestException('Недопустимый файл черновика');
  const row=await this.shared(actor,id);await this.assertEditable(actor,id,token);if(row.version!==version)throw changed();
  const checksum=createHash('sha256').update(file.buffer).digest('hex');
  // Recheck current policy even for an identical original. Reuse only the
  // stored bytes, never a potentially stale moderation decision.
  const verification=await this.moderation.check(file.buffer,file.originalname,draftPhotoType(type));
  return this.db.$transaction(async tx=>{
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
   const current=await this.shared(actor,id,tx);await this.open(current,tx);await requireDraftLease(tx,actor,id,token);
   if(current.version!==version)throw changed();
   const files=current.files as Record<string,DraftFile>;
   const matching=files[type]?.checksum===checksum?files[type]:null;
   // A rollback can leave physical bytes. Reuse only the same editor, revision, slot and checksum.
   const attemptKey=createHash('sha256').update(JSON.stringify([actor.sub,version,type,checksum])).digest('hex');
   const objectKey=matching?.objectKey??`inspection-drafts/${current.userId}/${id}/${attemptKey}`;
   // Only the request that owns this revision can write physical storage.
   if(!matching)await this.storage.putObject({key:objectKey,body:file.buffer,createdById:actor.sub},tx);
   const next={...files,[type]:{objectKey,name:file.originalname.slice(0,200),checksum,mime:file.buffer.subarray(0,5).toString()==='%PDF-'?'application/pdf':'application/octet-stream',verification:{moderationStatus:verification.moderationStatus,moderationReason:verification.moderationReason??null,moderationModel:verification.moderationModel??null}}};
   await tx.inspectionDraft.update({where:{id},data:{files:next,version:{increment:1}}});return this.dto(await this.shared(actor,id,tx),actor);
  });
 }
 async file(actor:RequestUser,id:string,type:string){
  await this.inspector(actor);const row=await this.shared(actor,id);if(!types.has(type))throw new BadRequestException('Недопустимый тип файла');
  const file=(row.files as Record<string,DraftFile>)[type];
  if(!file||!file.objectKey.startsWith(`inspection-drafts/${row.userId}/${id}/`))throw new NotFoundException('Файл черновика не найден');
  const buffer=await this.storage.readObject(file.objectKey);
  if(createHash('sha256').update(buffer).digest('hex')!==file.checksum)throw new BadRequestException('Файл черновика повреждён');return {file,buffer};
 }
 async remove(actor:RequestUser,id:string,token?:string){
  await this.inspector(actor);await this.db.$transaction(async tx=>{
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${id} FOR UPDATE`;
   const row=await this.shared(actor,id,tx);
   if(row.userId!==actor.sub){
    const linked=(row.fields as any)?.draftInspectionId||id;
    const sent=await tx.inspection.findUnique({where:{id:linked},select:{organizationId:true,status:true,submittedById:true}});
    if(!sent||sent.organizationId!==row.organizationId||sent.submittedById!==actor.sub||!['submitted','quality_approved','approved'].includes(sent.status))throw new ForbiddenException('Удалить незавершённый черновик может только его автор');
   }
   const lease=await tx.inspectionDraftLease.findUnique({where:{draftId:id},include:leaseInclude});
   if(lease&&activeDraftLease(lease)&&(lease.userId!==actor.sub||lease.sessionId!==actor.sid||lease.tokenHash!==draftTokenHash(actor,token)))throw draftBusy(lease);
   await tx.inspectionDraft.delete({where:{id}});
  });return {ok:true};
 }
}
