import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {mkdtemp,readdir,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {BadRequestException} from '@nestjs/common';
import {ConfigService} from '@nestjs/config';
import {PrismaClient} from '@prisma/client';
import {PrismaService} from '../src/prisma/prisma.service';
import {StorageService} from '../src/storage/storage.service';
import {InspectionDraftsService} from '../src/inspections/inspection-drafts.service';
import {InspectionDraftsController} from '../src/inspections/inspection-drafts.controller';
if(process.env.DRAFT_MIGRATION_TEST!=='isolated-only'||!/^postgresql:\/\/[^/]+@127\.0\.0\.1:\d+\/migration_test(\?|$)/.test(process.env.DATABASE_URL||''))throw Error('Ephemeral local test database required');
const db=new PrismaClient(), prisma=db as unknown as PrismaService;
const checksum=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
const makeFile=(text:string)=>({buffer:Buffer.concat([Buffer.from([255,216,255]),Buffer.from(text),Buffer.from([255,217])]),originalname:'synthetic.jpg',mimetype:'image/jpeg'});
async function walk(root:string):Promise<number>{
 let total=0;for(const ent of await readdir(root,{withFileTypes:true})){
  if(ent.isDirectory())total+=await walk(join(root,ent.name));else if(ent.isFile())total+=1;
 }return total;
}
async function main(){
 const root=await mkdtemp(join(tmpdir(),'ersi-isolated-reject-'));
 try{
  const bucket='fixture-only';
  const config=new ConfigService({S3_BUCKET:bucket,STORAGE_DRIVER:'local',LOCAL_STORAGE_PATH:root});
  const store=new StorageService(config,prisma);
  const mod={check:async(b:Buffer)=>{if(b.includes(Buffer.from('reject')))throw new BadRequestException('synthetic rejected replacement');return {moderationStatus:'approved',moderationReason:null,moderationModel:'fixture-only'};}} as any;
  const drafts=new InspectionDraftsService(prisma,store,mod);
  const c=new InspectionDraftsController(drafts,{} as never);
  const org=await db.organization.create({data:{type:'inspection_org',name:'Synthetic test organization',bin:'fixture-'+randomUUID().toUpperCase()}});
  const user=await db.user.create({data:{phone:'fixture-'+randomUUID().toUpperCase(),fullName:'Test inspector',mustChangePassword:false}});
  await db.organizationMember.create({data:{organizationId:org.id,userId:user.id,role:'inspector'}});
  const sid=await db.session.create({data:{userId:user.id,refreshHash:randomUUID(),expiresAt:new Date(Date.now()+3600000)}});
  const actor={sid:sid.id,sub:user.id,phone:user.phone,roles:['inspection_org']};
  const draftId=randomUUID();
  const fields={screen:19,organizationId:org.id,ownerName:'Synthetic owner',inspectionCertificateNumber:'TEST-'+randomUUID().toUpperCase(),inspectionPosition:{latitude:51.1,longitude:71.4},inspectionAddress:'Synthetic test address'};
  const first=await c.save(actor,draftId,{organizationId:org.id,version:0,fields});
  const original=makeFile('valid original'), replacement=makeFile('new valid original');
  const orig=await c.upload(actor,draftId,'primary_cylinder',String(first.version),original);
  const before=await c.detail(actor,draftId);
  const oldKey=(orig.files as any).primary_cylinder.objectKey;
  assert.equal(await walk(join(root,bucket)),1);
  async function intact(){
    const after=await c.detail(actor,draftId);
    assert.equal(after.version,before.version);
    assert.deepEqual(after.fields,before.fields);
    assert.deepEqual(after.files,before.files);
    const ok=await drafts.file(actor,draftId,'primary_cylinder');
    assert.equal(ok.file.objectKey,oldKey);assert.equal(ok.file.checksum,checksum(original.buffer));
    assert(ok.buffer.equals(original.buffer));
    assert.equal(await walk(join(root,bucket)),1);
    assert.equal(await db.storageObject.count({where:{objectKey:oldKey}}),1);
  }
  const check400=(e:any)=>e instanceof BadRequestException&&e.getStatus()===400;
  await assert.rejects(c.upload(actor,draftId,'primary_cylinder',String(orig.version),{...original,buffer:Buffer.alloc(0)}),check400);
  await intact();console.log('PASS empty upload returns 400, preserves original bytes, draft version and fields, no extra file');
  await assert.rejects(c.upload(actor,draftId,'primary_cylinder','invalid',replacement),check400);
  await intact();console.log('PASS malformed version returns 400, preserves original bytes and state');
  await assert.rejects(c.upload(actor,draftId,'primary_cylinder',String(orig.version),makeFile('reject replacement')),check400);
  await intact();console.log('PASS moderation-stub rejection returns 400, preserves exact original and does not create storage row/file');
  const retry=await c.upload(actor,draftId,'primary_cylinder',String(orig.version),replacement);
  assert.equal(retry.version,orig.version+1);assert.equal(retry.fields.screen,19);
  assert((await drafts.file(actor,draftId,'primary_cylinder')).buffer.equals(replacement.buffer));
  assert.equal(await walk(join(root,bucket)),2);
  console.log('PASS valid retry after 400 succeeds at same draft version and step, one new file');
 }finally{await db.$disconnect();await rm(root,{recursive:true,force:true});}
}
main().catch(e=>{console.error(e instanceof Error?e.name:'fixture failed');process.exitCode=1});
