import { validPoint } from "./submission-radius";
import {pendingAddress} from './inspection-address';
import {BadRequestException,ConflictException,ForbiddenException,ServiceUnavailableException} from '@nestjs/common';
import {Prisma} from '@prisma/client';
import {PrismaService} from '../prisma/prisma.service';
import {RequestUser} from '../common/current-user';
import {ownerIdentity} from '../common/owner-identity';
import {ownerPhone} from '../common/owner-phone';
import {inspectionPeriod} from '../common/inspection-period';
import {cylinderProducedAt} from '../common/cylinder-date';
import {normalizeCertificateNumber} from '../common/certificate-number';
import {certificateNumberConflict} from '../common/certificate-number-conflict';
import {cylinderPair,requiredCylinderShape} from './cylinder-pair';
import {assertCylinderAvailable} from './cylinder-uniqueness';
import {assertSecondCylinderUnique} from './second-cylinder-uniqueness';
import {QualityReviewData} from './quality-review-data';
import {requireDraftLease} from './draft-lease';

export type InspectorDraftData = QualityReviewData & {
 draftKey:string; draftVersion:number; draftToken?:string; organizationId:string; inspectionId?:string;
 lat:number;lng:number;address:string;
};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const text=(value:unknown,label:string)=>{if(typeof value!=='string'||!value.trim())throw new BadRequestException('Заполните: '+label);return value.trim();};
// Prisma omits undefined write fields. Compare only the exact normalized
// fields this operation would write, including Date values and explicit nulls.
function sameDraftValues(actual:object,expected:Record<string,unknown>) {
 const row=actual as Record<string,unknown>;
 return Object.entries(expected).every(([key,value])=>{
  if(value===undefined)return true;
  if(value instanceof Date)return row[key] instanceof Date && (row[key] as Date).getTime()===value.getTime();
  return row[key]===value;
 });
}



// PostgreSQL Serializable may abort even disjoint row updates when a flood of
// concurrent inspection mutations touches the same index pages. Limit only
// short atomic inspection transactions in this worker; never queue whole
// upload/status operations or loosen the database isolation.
const atomicDraftSaveLimit=2, atomicDraftQueueLimit=100, atomicDraftQueueWaitMs=12000;
let activeAtomicDraftSaves=0;
type AtomicDraftWaiter={activate:()=>void};
const atomicDraftWaiters:AtomicDraftWaiter[]=[];
function draftSaveBusy() {
 return new ServiceUnavailableException({
  code:'INSPECTION_SAVE_BUSY',
  message:'Сервер занят сохранением инспекций. Повторите сохранение немного позже.',
 });
}
async function enterAtomicDraftSave():Promise<()=>void> {
 if(activeAtomicDraftSaves<atomicDraftSaveLimit){
  activeAtomicDraftSaves++;
  return leaveAtomicDraftSave;
 }
 if(atomicDraftWaiters.length>=atomicDraftQueueLimit)throw draftSaveBusy();
 return new Promise((resolve,reject)=>{
  const waiter={activate:()=>{clearTimeout(timer);resolve(leaveAtomicDraftSave);}};
  const timer=setTimeout(()=>{
   const index=atomicDraftWaiters.indexOf(waiter);
   if(index<0)return;
   atomicDraftWaiters.splice(index,1);reject(draftSaveBusy());
  },atomicDraftQueueWaitMs);
  atomicDraftWaiters.push(waiter);
 });
}
function leaveAtomicDraftSave() {
 const next=atomicDraftWaiters.shift();
 if(next)next.activate();
 else activeAtomicDraftSaves--;
}
async function withAtomicDraftSave<T>(operation:()=>Promise<T>):Promise<T>{
 const done=await enterAtomicDraftSave();
 try{return await operation();}
 finally{done();}
}

/** One transaction for the inspection and all of its business data. The private
 * draft UUID also identifies a new business record, so a lost response is safe. */
export async function saveInspectorDraft(db:PrismaService,actor:RequestUser,input:InspectorDraftData) {
 if(!actor?.sub)throw new ForbiddenException();
 if(!input||!uuid.test(input.draftKey)||!Number.isInteger(input.draftVersion)||input.draftVersion<1)throw new BadRequestException('Сначала сохраните черновик на сервере');
 if(!input.owner||!input.vehicle||!input.cylinder)throw new BadRequestException('Заполните владельца, автомобиль и баллон');
 const number=normalizeCertificateNumber(text(input.certificateNumber,'номер свидетельства'));
 const vin=text(input.vehicle.vin,'VIN').toUpperCase(),plateNumber=text(input.vehicle.plateNumber,'госномер').toUpperCase();
 const shape=requiredCylinderShape(input.cylinder.shape),serialNumber=text(input.cylinder.serialNumber,'номер баллона'),manufacturer=text(input.cylinder.manufacturer,'производитель баллона');
 const identity=ownerIdentity(input.owner),phone=ownerPhone(input.owner.phone??'');
 const fullName=text(input.owner.fullName,'владелец'),ownerAddress=text(input.owner.address,'адрес владельца');
 const reducerName=text(input.cylinder.reducerName,'редуктор'),controlUnitName=text(input.cylinder.controlUnitName,'ЭБУ');
 if(!Number.isInteger(input.cylinder.volumeLiters)||input.cylinder.volumeLiters<=0||input.cylinder.volumeLiters>10000)throw new BadRequestException('Укажите положительный объем баллона');
 if(!/^\d{4}-\d{2}-\d{2}$/.test(input.inspectionDate??''))throw new BadRequestException('Укажите дату инспекции');
 const period=inspectionPeriod(input.cylinder.fuelType,input.inspectionDate);
 if(period.inspectedAt.toISOString().slice(0,10)!==input.inspectionDate)throw new BadRequestException('Некорректная дата инспекции');
 const producedAt=cylinderProducedAt(input.cylinder.producedAt),year=input.vehicle.year;
 if(year!=null&&(!Number.isInteger(year)||year<1900||year>2100))throw new BadRequestException('Некорректный год автомобиля');
 if(!Number.isFinite(input.lat)||Math.abs(input.lat)>90||!Number.isFinite(input.lng)||Math.abs(input.lng)>180)throw new BadRequestException('Некорректные координаты инспекции');

 // SSI can abort independent inspections that touch nearby index pages.
 // Restart only a transaction PostgreSQL rolled back; each attempt rechecks
 // the editor lease, version, VIN, cylinder and certificate constraints.
 for(let attempt=0;;attempt++){
 try {
  return await withAtomicDraftSave(()=>db.$transaction(async tx=>{
   const member=await tx.organizationMember.findFirst({where:{userId:actor.sub,organizationId:input.organizationId,role:{in:['inspector','inspection_org']},organization:{status:'active',type:'inspection_org'}}});
   if(!member)throw new ForbiddenException('Создание инспекции доступно только инспектору своего ИО');
   // Lock the saved form too: a newer edit on another device must not be lost.
   await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${input.draftKey} FOR UPDATE`;
   const source=await tx.inspectionDraft.findUnique({where:{id:input.draftKey}});
   if(!source||source.organizationId!==input.organizationId)throw new ForbiddenException('Нет доступа к черновику инспекционного органа');
   await requireDraftLease(tx,actor,source.id,input.draftToken);
   if(source.version!==input.draftVersion)throw new ConflictException('Черновик изменился. Откройте его актуальную версию');
   const fields=source.fields as Record<string,unknown>;
   const linked=typeof fields.draftInspectionId==='string'?fields.draftInspectionId:undefined;
   if(linked&&input.inspectionId&&linked!==input.inspectionId)throw new ConflictException('Изменилась связь черновика с инспекцией');
   const requested=input.inspectionId||linked||input.draftKey;
   await tx.$queryRaw`SELECT id FROM "Inspection" WHERE id=${requested} FOR UPDATE`;
   let current=await tx.inspection.findUnique({where:{id:requested}});
   const occupied=await tx.inspection.findUnique({where:{organizationId_certificateNumber:{organizationId:input.organizationId,certificateNumber:number}}});
   if(!current&&occupied){
    // Recover a legacy lost creation response only for this inspector's draft.
    if(occupied.createdById!==source.userId||!['draft','rejected'].includes(occupied.status))throw new ConflictException('Свидетельство с таким номером уже есть в этом инспекционном органе');
    if(input.inspectionId||linked)throw new BadRequestException('Связанная инспекция не найдена');
    const occupiedVehicle=await tx.vehicle.findUniqueOrThrow({where:{id:occupied.vehicleId}});
    if(occupiedVehicle.vin.trim().toUpperCase()!==vin || occupiedVehicle.normalizedPlate!==plateNumber.replace(/[^0-9a-zA-Zа-яА-Я]/g,'').toUpperCase())throw new ConflictException('Номер уже занят вашим черновиком. Откройте существующий черновик из списка инспекций');
    await tx.$queryRaw`SELECT id FROM "Inspection" WHERE id=${occupied.id} FOR UPDATE`;
    current=await tx.inspection.findUnique({where:{id:occupied.id}});
   }
   if((input.inspectionId||linked)&&!current)throw new BadRequestException('Связанная инспекция не найдена');
   if(current&&current.organizationId!==input.organizationId)throw new ForbiddenException('Нет доступа к черновику инспекционного органа');
   if(current&&!['draft','rejected'].includes(current.status))throw new ConflictException('Инспекция уже отправлена. Обновите список инспекций');
   if(occupied&&occupied.id!==current?.id)throw new ConflictException('Свидетельство с таким номером уже есть в этом инспекционном органе');
   if(await tx.certificate.findUnique({where:{organizationId_number:{organizationId:input.organizationId,number}}}))throw new ConflictException('Свидетельство с таким номером уже есть в этом инспекционном органе');
   const pair=cylinderPair(input,serialNumber,current??undefined,input.inspectionDate,true,input.cylinder.fuelType);
   const previous=current?await tx.vehicle.findUniqueOrThrow({where:{id:current.vehicleId},include:{owners:true,cylinders:true}}):null;
   const vehicleData={vin,plateNumber,normalizedPlate:plateNumber.replace(/[^0-9a-zA-Zа-яА-Я]/g,'').toUpperCase(),vinLast3:vin.slice(-3),make:input.vehicle.make?.trim()||'Не указано',model:input.vehicle.model?.trim()||'Не указано',year:year??null};
   const ownerData={userId:null,phone,fullName,address:ownerAddress,...identity};
   const cylinderData={serialNumber,manufacturer,shape,volumeLiters:input.cylinder.volumeLiters,reducerName,controlUnitName,producedAt,...period};
   const stored={latitude:current?.lat,longitude:current?.lng};
   const start=validPoint(stored)?stored:fields.inspectionPosition;
   const lat=validPoint(start)?start.latitude:input.lat;
   const lng=validPoint(start)?start.longitude:input.lng;
   const address=current && current.lat===lat && current.lng===lng &&
     current.address?.trim() && !/^GPS\b/i.test(current.address.trim()) ? current.address : pendingAddress;
   const data={certificateNumber:number,...pair,lat,lng,address};
   // A lost success response often causes the exact original draft save to
   // be repeated. After permission/version/lease/status guards and both row
   // locks above, an identical same-UUID save is already proved by the rows.
   // Do not write index pages, move updatedAt or append a second audit event.
   if(current && current.id===source.id && previous &&
      previous.owners.length===1 && previous.cylinders.length===1 &&
      sameDraftValues(current,data) && sameDraftValues(previous,vehicleData) &&
      sameDraftValues(previous.owners[0],ownerData) && sameDraftValues(previous.cylinders[0],cylinderData)){
    return current.id;
   }
   const byVin=await tx.vehicle.findUnique({where:{vin},include:{owners:true,cylinders:true}});
   if(previous&&byVin&&byVin.id!==previous.id)throw new ConflictException('Этот VIN уже принадлежит другой записи автомобиля. Обратитесь к администратору');
   const existing=previous||byVin;
   if(existing&&(existing.vin!==vin || (existing.cylinders[0] && (existing.cylinders[0].serialNumber!==serialNumber || existing.cylinders[0].manufacturer!==manufacturer || existing.cylinders[0].shape!==shape)))){
    const shared=await tx.inspection.count({where:{vehicleId:existing.id,...(current ? {id:{not:current.id}} : {})}});
    const issued=await tx.certificate.count({where:{vehicleId:existing.id}});
    if(shared||issued)throw new ConflictException('Нельзя менять VIN или идентичность баллона автомобиля с другими инспекциями. Обратитесь к администратору');
   }
   const vehicle=existing?await tx.vehicle.update({where:{id:existing.id},data:vehicleData}):await tx.vehicle.create({data:vehicleData});
   await assertCylinderAvailable(tx,{serialNumber,manufacturer,shape},vehicle.id);
   await assertSecondCylinderUnique(tx,pair,vehicle.id);
   const owner=existing?.owners[0];
   if(owner)await tx.vehicleOwner.update({where:{id:owner.id},data:ownerData});
   else await tx.vehicleOwner.create({data:{vehicleId:vehicle.id,...ownerData}});
   // An existing draft edits its original cylinder, rather than accumulating old
   // cylinder identities which can falsely block later inspections.
   const cylinder=existing?.cylinders[0];
   if(cylinder)await tx.gasCylinder.update({where:{id:cylinder.id},data:cylinderData});
   else await tx.gasCylinder.create({data:{vehicleId:vehicle.id,...cylinderData}});
   const saved=current?await tx.inspection.update({where:{id:current.id},data}):await tx.inspection.create({data:{id:input.draftKey,organizationId:input.organizationId,vehicleId:vehicle.id,createdById:source.userId,status:'draft',requireApplicantPhotos:true,...data}});
   await tx.auditLog.create({data:{actorId:actor.sub,action:'inspection.draft.save',entity:'inspection',entityId:saved.id,metadata:{privateDraftId:input.draftKey,vehicleId:vehicle.id,previousVin:previous?.vin,vin,certificateNumber:number,continued:!!current,lat,lng,address,addressSource:address===pendingAddress?"pending":"stored"}}});
   return saved.id;
  },{isolationLevel:Prisma.TransactionIsolationLevel.Serializable,timeout:15000}));
 }catch(e){
  const dbError=e as {code?:string;meta?:{code?:string}};
  if(dbError?.code==='P2034'||(dbError?.code==='P2010'&&dbError.meta?.code==='40001')){
   if(attempt<7){
    const backoff=Math.min(240,20*(2**attempt));
    await new Promise<void>(resolve=>setTimeout(resolve,backoff+Math.floor(Math.random()*backoff)));
    continue;
   }
   throw new ConflictException('Черновик сохраняется параллельно. Повторите сохранение');
  }
  if((e as {code?:string;meta?:{target?:string[]}})?.code==='P2002'&&(e as any).meta?.target?.includes('vin'))throw new ConflictException('Этот VIN уже используется. Обновите черновик');
  if((e as {code?:string;meta?:{target?:string[]}})?.code==='P2002'&&(e as any).meta?.target?.includes('id'))throw new ConflictException('Черновик сохраняется параллельно. Повторите сохранение');
  return certificateNumberConflict(e);
 }
 }
}
