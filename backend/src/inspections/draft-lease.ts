import {ConflictException,ForbiddenException,UnauthorizedException} from '@nestjs/common';
import {RequestUser} from '../common/current-user';
import {createHash} from 'node:crypto';

export const DRAFT_LEASE_MS=5*60_000;
export const leaseInclude={editor:{select:{fullName:true,phone:true}},session:{select:{revokedAt:true,expiresAt:true,user:{select:{isBlocked:true,mustChangePassword:true,passwordVersion:true}}}}} as const;
export function draftTokenHash(actor:RequestUser,token?:string) {
 if(token&&!/^[a-f0-9-]{36}$/i.test(token))throw new UnauthorizedException('Недопустимая блокировка черновика');
 return createHash('sha256').update(token||'legacy:'+actor.sid).digest('hex');
}
export function activeDraftLease(lease:any,now=new Date()) {
 return !!lease&&lease.expiresAt>now&&!lease.session?.revokedAt&&lease.session?.expiresAt>now&&!lease.session?.user?.isBlocked&&!lease.session?.user?.mustChangePassword;
}
export function editorName(lease:any) {
 return [lease?.editor?.fullName,lease?.editor?.phone].filter(Boolean).join(' · ')||'Другой инспектор';
}
export function draftBusy(lease:any) {
 return new ConflictException({code:'DRAFT_IN_USE',message:`Черновик сейчас редактирует ${editorName(lease)}. Продолжить можно после выхода этого инспектора или окончания блокировки.`});
}
/** Called after locking the draft row, so handover and writes serialize. */
export async function requireDraftLease(tx:any,actor:RequestUser,id:string,token?:string) {
 if(!actor.sid)throw new UnauthorizedException('Войдите заново');
 const lease=await tx.inspectionDraftLease.findUnique({where:{draftId:id},include:leaseInclude});
 const same=lease?.userId===actor.sub&&lease?.sessionId===actor.sid&&lease?.tokenHash===draftTokenHash(actor,token);
 const sessionValid=lease?.session&&!lease.session.revokedAt&&lease.session.expiresAt>new Date()&&!lease.session.user?.isBlocked&&!lease.session.user?.mustChangePassword;
 if(!same||!sessionValid) {
  if(activeDraftLease(lease))throw draftBusy(lease);
  throw new ConflictException({code:'DRAFT_LEASE_REQUIRED',message:'Откройте общий черновик из списка, чтобы продолжить редактирование. Данные на телефоне сохранены.'});
 }
 if(lease.expiresAt<=new Date())await tx.inspectionDraftLease.update({where:{draftId:id},data:{expiresAt:new Date(Date.now()+DRAFT_LEASE_MS)}});
 return lease;
}

/** Lock order is private draft -> inspection, matching atomic draft saves. */
export async function requireLinkedDraftLease(tx:any,actor:RequestUser,inspection:any,draftId?:string,token?:string) {
 const source=await tx.inspectionDraft.findFirst({where:{organizationId:inspection.organizationId,...(draftId?{id:draftId}:{}),OR:[{id:inspection.id},{fields:{path:['draftInspectionId'],equals:inspection.id}}]}});
 if(draftId&&!source)throw new ForbiddenException('Черновик не связан с этой инспекцией');
 if(source){await tx.$queryRaw`SELECT id FROM "InspectionDraft" WHERE id=${source.id} FOR UPDATE`;await requireDraftLease(tx,actor,source.id,token);}
}
