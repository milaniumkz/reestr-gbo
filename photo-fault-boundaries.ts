import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {mkdtemp,readdir,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {ConfigService} from '@nestjs/config';
import {PrismaClient} from '@prisma/client';
import {PrismaService} from '../src/prisma/prisma.service';
import {StorageService} from '../src/storage/storage.service';
import {InspectionDraftsService} from '../src/inspections/inspection-drafts.service';
import {InspectionDraftsService as BaselineDraftsService} from '../src/inspections/inspection-drafts.baseline-fixture';
import {InspectionDraftsController} from '../src/inspections/inspection-drafts.controller';
import {InspectionsService} from '../src/inspections/inspections.service';
import {saveInspectorDraft,InspectorDraftData} from '../src/inspections/save-inspector-draft';
if(process.env.DRAFT_MIGRATION_TEST!=='isolated-only'||!/^postgresql:\/\/[^/]+@127\.0\.0\.1:\d+\/migration_test(\?|$)/.test(process.env.DATABASE_URL||''))throw Error('Ephemeral local test database required');
const db=new PrismaClient(), prisma=db as unknown as PrismaService;
const checksum=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
const makeFile=(text:string)=>({buffer:Buffer.concat([Buffer.from([255,216,255]),Buffer.from(text),Buffer.from([255,217])]),originalname:'synthetic.jpg',mimetype:'image/jpeg'});
async function walk(root:string):Promise<number>{
 let total=0;
 for(const ent of await readdir(root,{withFileTypes:true})){
  if(ent.isDirectory())total+=await walk(join(root,ent.name));
  else if(ent.isFile())total+=1;
 }
 return total;
}
async function main(){
 const root=await mkdtemp(join(tmpdir(),'ersi-isolated-photo-'));
 try{
  const bucket='fixture-only';
  const config=new ConfigService({S3_BUCKET:bucket,STORAGE_DRIVER:'local',LOCAL_STORAGE_PATH:root});
  const store=new StorageService(config,prisma);
  const originalPut=store.putObject.bind(store);
  let rollbackAfterWrite=false;
  store.putObject=async(...args:Parameters<StorageService['putObject']>)=>{
   const result=await originalPut(...args);
   if(rollbackAfterWrite){rollbackAfterWrite=false;throw Error('synthetic-fault-after-physical-write-before-commit')}
   return result;
  };
  let moderationGate:Promise<void>|undefined, moderationStarted:(()=>void)|undefined;
  const mod={check:async(_b:Buffer,_name:string,_type:string)=>{if(moderationGate&&_b.includes(Buffer.from('late competing original'))){moderationStarted?.();await moderationGate;}return {moderationStatus:'approved',moderationReason:null,moderationModel:'fixture-only'};}} as any;
  // No service lifecycle/cron, external verification, payment or network invocation.
  const ins=new InspectionsService(prisma,store,{} as never,mod);
  const drafts=new InspectionDraftsService(prisma,store,mod);
  const c=new InspectionDraftsController(drafts,ins);
  const org=await db.organization.create({data:{type:'inspection_org',name:'Photo fixture',bin:'fixture-'+randomUUID().toUpperCase()}});
  const user=await db.user.create({data:{phone:'fixture-'+randomUUID().toUpperCase(),fullName:'Test inspector',mustChangePassword:false}});
  const other=await db.user.create({data:{phone:'fixture-'+randomUUID().toUpperCase(),fullName:'Colleague',mustChangePassword:false}});
  for(const userId of [user.id,other.id])await db.organizationMember.create({data:{organizationId:org.id,userId,role:'inspector'}});
  const sid=await db.session.create({data:{userId:user.id,refreshHash:randomUUID(),expiresAt:new Date(Date.now()+3600000)}});
  const otherSid=await db.session.create({data:{userId:other.id,refreshHash:randomUUID(),expiresAt:new Date(Date.now()+3600000)}});
  const actor={sid:sid.id,sub:user.id,phone:user.phone,roles:['inspection_org']};
  const reader={sid:otherSid.id,sub:other.id,phone:other.phone,roles:['inspection_org']};
  const draftId=randomUUID();
  const fields={screen:19,organizationId:org.id,ownerName:'Fixture owner',inspectionCertificateNumber:'TEST-'+randomUUID().toUpperCase(),inspectionPosition:{latitude:51.1,longitude:71.4},inspectionAddress:'Synthetic test address'};
  const first=await c.save(actor,draftId,{organizationId:org.id,version:0,fields});
  assert.equal(first.version,1);
  const old=makeFile('unchanged competing slot');
  let row=await c.upload(actor,draftId,'primary_vehicle','1',old);
  const oldKey=(row.files as any).primary_vehicle.objectKey;
  const staged=makeFile('exact original after byte rollback');

  // Fault 1: the real file and StorageObject upsert happen, then real PG
  // rolls back before InspectionDraft.files/version can be committed.
  rollbackAfterWrite=true;
  await assert.rejects(c.upload(actor,draftId,'primary_cylinder',String(row.version),staged),/synthetic-fault-after-physical-write-before-commit/);
  const afterRollback=await c.detail(actor,draftId);
  assert.equal(afterRollback.version,row.version);
  assert.equal(afterRollback.fields.screen,19);
  assert.equal((afterRollback.files as any).primary_cylinder,undefined);
  assert.equal(await db.storageObject.count({where:{checksum:checksum(staged.buffer)}}),0);
  assert.equal(await walk(join(root,bucket)),2); // 1 old, 1 uncommitted byte artifact.
  assert((await drafts.file(actor,draftId,'primary_vehicle')).buffer.equals(old.buffer));
  console.log('PASS real storage byte write and transaction rollback leave no committed slot or StorageObject row, preserve step and old photo');
  row=await c.upload(actor,draftId,'primary_cylinder',String(afterRollback.version),staged);
  assert((await drafts.file(reader,draftId,'primary_cylinder')).buffer.equals(staged.buffer));
  assert.equal(await db.storageObject.count({where:{checksum:checksum(staged.buffer)}}),1);
  assert.equal((row.files as any).primary_vehicle.objectKey,oldKey);
  const countAfterRetry=await walk(join(root,bucket));
  const candidate=process.env.PHOTO_KEY_CANDIDATE==='1';
  assert.equal(countAfterRetry,candidate?2:3);
  console.log(candidate?'PASS candidate reuses exact uncommitted physical bytes: two files total, two committed slots':'BASELINE retry creates another physical copy: 3 files for 2 slots; one orphan in synthetic sandbox');

  // Fault 2: actual commit completed, but client receives no reply.
  const post=makeFile('post commit exact original');
  const sentVersion=row.version;
  async function responseLost(){await c.upload(actor,draftId,'primary_tech',String(sentVersion),post);throw Error('synthetic-response-lost-after-commit')}
  await assert.rejects(responseLost(),/response-lost-after-commit/);
  const postRead=await c.detail(actor,draftId);
  assert.equal(postRead.version,sentVersion+1);
  assert.equal(postRead.fields.screen,19);
  assert.equal((postRead.files as any).primary_tech.checksum,checksum(post.buffer));
  assert((await drafts.file(reader,draftId,'primary_tech')).buffer.equals(post.buffer));
  const physical=await walk(join(root,bucket));
  await assert.rejects(c.upload(actor,draftId,'primary_tech',String(sentVersion),post),/Черновик изменён/);
  assert.equal(await walk(join(root,bucket)),physical);
  assert.equal(await db.storageObject.count({where:{checksum:checksum(post.buffer)}}),1);
  console.log('PASS actual post-commit response lost; readback exact original and same step, stale retry refused without duplicate physical bytes');

  // Competing upload with moderation delay: a new slot advances the
  // real row version before the original gets the lock.
  let begin!:()=>void,finish!:()=>void;
  const started=new Promise<void>(r=>begin=r);
  moderationStarted=begin;moderationGate=new Promise<void>(r=>finish=r);
  const late=makeFile('late competing original');
  const otherPhoto=makeFile('new competing slot');
  const waiting=c.upload(actor,draftId,'applicant_application',String(postRead.version),late);
  await started;
  const winner=await c.upload(actor,draftId,'gas_work_record',String(postRead.version),otherPhoto);
  finish();
  await assert.rejects(waiting,/Черновик изменён/);
  moderationGate=undefined;
  assert.equal(await db.storageObject.count({where:{checksum:checksum(late.buffer)}}),0);
  assert((await drafts.file(actor,draftId,'gas_work_record')).buffer.equals(otherPhoto.buffer));
  const retry=await c.upload(actor,draftId,'applicant_application',String(winner.version),late);
  assert.equal(retry.fields.screen,19);
  assert((await drafts.file(reader,draftId,'applicant_application')).buffer.equals(late.buffer));
  assert((await drafts.file(reader,draftId,'gas_work_record')).buffer.equals(otherPhoto.buffer));
  assert((await drafts.file(reader,draftId,'primary_vehicle')).buffer.equals(old.buffer));
  console.log('PASS losing stale version under real PG lock does not write bytes or clobber another slot; rebase retains both originals');

  // Complete the remaining documents then attach the actual staged originals
  // using production controller/service code, not a mock inspection table.
  let current=retry;
  for(const slot of ['cylinder_work_record','gas_inspection_report','cylinder_inspection_report']){
   current=await c.upload(actor,draftId,slot,String(current.version),makeFile('synthetic '+slot));
  }
  const input:InspectorDraftData={draftKey:draftId,draftVersion:current.version,organizationId:org.id,certificateNumber:fields.inspectionCertificateNumber,inspectionDate:'2026-12-24',lat:51.1,lng:71.4,address:'Synthetic test address',owner:{fullName:'Fixture owner',phone:'',address:'Synthetic test address'},vehicle:{vin:'VIN-'+randomUUID().toUpperCase(),plateNumber:'123TEST01',make:'Toyota',model:'Camry',year:2020},cylinder:{serialNumber:'CYL-'+randomUUID().toUpperCase(),manufacturer:'Test factory',shape:'Тороидальный',volumeLiters:54,fuelType:'СНГ',producedAt:'2021-01-01',reducerName:'Reducer',controlUnitName:'ECU'},usesTwoCylinders:false};
  const id=await saveInspectorDraft(prisma,actor,input);
  assert.equal(id,draftId);
  for(const slot of Object.keys(current.files as object)){
   await c.attach(actor,draftId,id,{type:slot,lat:51.1,lng:71.4});
  }
  await c.attach(actor,draftId,id,{type:'primary_cylinder',lat:51.1,lng:71.4});
  assert.equal(await db.inspectionPhoto.count({where:{inspectionId:id,type:'cylinder_label'}}),1);
  const photo=await db.inspectionPhoto.findFirstOrThrow({where:{inspectionId:id,type:'cylinder_label'}});
  assert.equal(photo.checksum,checksum(staged.buffer));assert((await store.readObject(photo.objectKey)).equals(staged.buffer));
  const readiness=await ins.readiness(id,actor);
  assert.equal(readiness.ready,true,JSON.stringify(readiness));
  const submitted=await ins.setStatus(actor,id,'submitted',undefined,draftId,undefined,{latitude:51.1,longitude:71.4});
  assert.equal(submitted.status,'submitted');
  // Simulate lost response after commit: retry is correctly rejected, caller
  // must read back the committed state rather than attempt a second submit.
  await assert.rejects(ins.setStatus(actor,id,'submitted',undefined,draftId,undefined,{latitude:51.1,longitude:71.4}),/можно отправить только черновик/);
  assert.equal((await ins.detail(id,actor)).status,'submitted');
  assert.equal(await db.inspection.count({where:{id}}),1);
  assert.equal(await db.auditLog.count({where:{entityId:id,action:'inspection.status.update'}}),1);
  await c.remove(actor,draftId);
  const final=await db.inspectionPhoto.findFirstOrThrow({where:{inspectionId:id,type:'cylinder_label'}});
  assert.equal(final.checksum,checksum(staged.buffer));assert((await store.readObject(final.objectKey)).equals(staged.buffer));
  console.log('PASS original propagated to final submitted inspection after draft removal, repeated attach/submit cannot duplicate record or audit');
  // Rollback example is intentionally scoped to the exact retry key.
  // A different original/editor/revision/slot must not overwrite an old file.
  const baseline=new BaselineDraftsService(prisma,store,mod);
  const testId=randomUUID();
  const oldData={...fields,inspectionCertificateNumber:'COLLISION-'+randomUUID()};
  let variantRow=await c.save(actor,testId,{organizationId:org.id,version:0,fields:oldData});
  const beforeFiles=await walk(join(root,bucket));
  const uploadedKeys:string[]=[];
  const savedPut=store.putObject.bind(store);
  store.putObject=async(...args:Parameters<StorageService['putObject']>)=>{uploadedKeys.push(args[0].key);return savedPut(...args)};
  const a=makeFile('failed first original, never retried');
  const a2=makeFile('different bytes same slot revision');
  rollbackAfterWrite=true;
  await assert.rejects(c.upload(actor,testId,'primary_cylinder',String(variantRow.version),a),/synthetic-fault/);
  variantRow=await c.upload(actor,testId,'primary_cylinder',String(variantRow.version),a2);
  assert.notEqual(uploadedKeys[0],uploadedKeys[1]);
  assert((await store.readObject(uploadedKeys[0])).equals(a.buffer));
  assert((await store.readObject(uploadedKeys[1])).equals(a2.buffer));
  assert.equal(await db.storageObject.count({where:{objectKey:uploadedKeys[0]}}),0);
  assert.equal(await db.storageObject.count({where:{objectKey:uploadedKeys[1]}}),1);
  // Existing committed photo retains its exact key if the bytes match.
  const already=(variantRow.files as any).primary_cylinder.objectKey;
  variantRow=await c.upload(actor,testId,'primary_cylinder',String(variantRow.version),a2);
  assert.equal((variantRow.files as any).primary_cylinder.objectKey,already);
  assert.equal(uploadedKeys.length,2);
  // Identical bytes but a different slot are distinct originals.
  variantRow=await c.upload(actor,testId,'primary_vehicle',String(variantRow.version),a2);
  assert.notEqual((variantRow.files as any).primary_vehicle.objectKey,already);
  assert((await store.readObject(already)).equals(a2.buffer));
  assert.equal(await walk(join(root,bucket)),beforeFiles+3);
  // Different verified editor can claim the same revision after release;
  // even with identical bytes, their retry evidence cannot replace the
  // prior editor's uncommitted physical file.
  const handover=makeFile('same original different editor');
  rollbackAfterWrite=true;
  await assert.rejects(c.upload(actor,testId,'primary_tech',String(variantRow.version),handover),/synthetic-fault/);
  const abandoned=uploadedKeys.at(-1)!;
  await c.release(actor,testId);
  await c.claim(reader,testId);
  const changed=await c.upload(reader,testId,'primary_tech',String(variantRow.version),handover);
  const accepted=(changed.files as any).primary_tech.objectKey;
  assert.notEqual(abandoned,accepted);assert((await store.readObject(abandoned)).equals(handover.buffer));
  assert((await store.readObject(accepted)).equals(handover.buffer));
  assert.equal(await db.storageObject.count({where:{objectKey:abandoned}}),0);
  assert.equal(await db.storageObject.count({where:{objectKey:accepted}}),1);
  console.log('PASS different bytes/slots/editor and later revisions cannot overwrite an earlier committed or abandoned original; abandoned unretired bytes remain unreferenced');
  // Actual unmodified exact source reads candidate-saved checksum/key and
  // matches duplicate uploads without allocating a replacement.
  assert((await baseline.file(reader,testId,'primary_tech')).buffer.equals(handover.buffer));
  const physicalBeforeRollback=await walk(join(root,bucket));
  const continued=await baseline.upload(reader,testId,'primary_tech',changed.version,handover);
  assert.equal((continued.files as any).primary_tech.objectKey,accepted);
  assert.equal(await walk(join(root,bucket)),physicalBeforeRollback);
  // A new upload to baseline uses legacy UUID layout; candidate preserves
  // its identity and data when it reopens the draft.
  const legacyFile=makeFile('legacy layout original');
  const legacy=await baseline.upload(reader,testId,'gas_work_record',continued.version,legacyFile);
  const legacyKey=(legacy.files as any).gas_work_record.objectKey;
  assert((await drafts.file(actor,testId,'gas_work_record')).buffer.equals(legacyFile.buffer));
  const candidateRead=await c.upload(reader,testId,'gas_work_record',String(legacy.version),legacyFile);
  assert.equal((candidateRead.files as any).gas_work_record.objectKey,legacyKey);
  console.log('PASS exact old source and candidate reopen each other’s originals; no schema change or forced migration');

 }finally{await rm(root,{recursive:true,force:true});}
}
main().catch(e=>{console.error(e?.message||'fixture failed');process.exitCode=1}).finally(()=>db.$disconnect());
