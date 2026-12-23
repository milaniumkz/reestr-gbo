import {describe,it,expect,jest} from '@jest/globals';
import {InspectionDraftsService} from './inspection-drafts.service';
import {InspectionDraftsController} from './inspection-drafts.controller';
const id='11111111-1111-4111-8111-111111111111',org='22222222-2222-4222-8222-222222222222';
const actor={sub:'inspector-a',phone:'+77000000000',roles:['inspection_org'],sid:'session-a'};
function fixture(){
 let lease:any=null;let row:any=null,role='inspector',member=true;
 const db:any={user:{findUnique:jest.fn(async()=>({isBlocked:false,roles:[{role:'inspection_org'}],memberships:[{role}]}))},organizationMember:{findFirst:jest.fn(async()=>member?{}:null)},inspectionDraft:{
  findFirst:jest.fn(async({where}:any)=>row?.id===where.id&&member?{...structuredClone(row),user:{fullName:"Original inspector"},editLease:lease}:null),
  create:jest.fn(async({data}:any)=>{if(row)throw Object.assign(new Error('exists'),{code:'P2002'});row={...data,version:1,files:{},updatedAt:new Date()};return structuredClone(row)}),
  updateMany:jest.fn(async({where,data}:any)=>{if(!row||row.id!==where.id||row.userId!==where.userId||row.version!==where.version)return{count:0};row={...row,...data,version:row.version+1};return{count:1}}),
  findMany:jest.fn(async()=>row?[row]:[]),deleteMany:jest.fn(async({where}:any)=>{if(row?.id===where.id&&row.userId===where.userId)row=null;return{count:1}})},inspection:{create:jest.fn(),update:jest.fn()}};
 db.$executeRaw=jest.fn(async()=>0);
 db.$queryRaw=jest.fn(async()=>[]);
 db.$transaction=jest.fn(async(fn:any)=>fn(db));
 db.session={findUnique:jest.fn(async({where}:any)=>({id:where.id,userId:where.id==='session-a'?actor.sub:'inspector-b',expiresAt:new Date(Date.now()+3600000),user:{isBlocked:false,mustChangePassword:false}}))};
 db.auditLog={create:jest.fn(async()=>({}))};
 db.inspectionDraftLease={findUnique:jest.fn(async()=>lease),upsert:jest.fn(async({create,update}:any)=>{lease={...(lease?update:create),editor:{fullName:"Inspector"},session:{expiresAt:new Date(Date.now()+3600000),user:{}}};return lease;}),update:jest.fn(async({data}:any)=>Object.assign(lease,data)),deleteMany:jest.fn(async({where}:any)=>{if(lease&&lease.userId===where.userId&&lease.sessionId===where.sessionId&&lease.tokenHash===where.tokenHash&&(!where.expiresAt||+lease.expiresAt===+where.expiresAt))lease=null;return {count:1};})};
 db.inspectionDraft.update=jest.fn(async({data}:any)=>{row={...row,...data,version:row.version+1};return structuredClone(row)});
 db.inspectionDraft.delete=jest.fn(async()=>{row=null;return {}});
 db.inspection.findUnique=jest.fn(async()=>null);
 db.inspection.findMany=jest.fn(async()=>[]);
 const blobs=new Map<string,Buffer>();const storage:any={putObject:jest.fn(async(v:any)=>{blobs.set(v.key,Buffer.from(v.body));return{id:'file'}}),readObject:jest.fn(async(key:string)=>blobs.get(key))};
 const moderation:any={check:jest.fn(async()=>({moderationStatus:'manual_review'}))};
 const service=new InspectionDraftsService(db,storage,moderation);
 const fields={screen:18,organizationId:org,ownerName:'Partial owner',localDraftId:id};
 return {service,db,storage,moderation,fields,blobs,setRole:(v:string)=>{role=v},setMember:(v:boolean)=>{member=v},create:()=>service.save(actor,id,{organizationId:org,version:0,fields})};
}
describe('Private server inspection drafts',()=>{
 it('supports an assigned inspector with additional quality and manager roles',async()=>{const f=fixture();f.db.user.findUnique.mockResolvedValue({isBlocked:false,roles:[{role:'inspection_org'}],memberships:[{role:'inspector'},{role:'quality_control'},{role:'admin'}]});await expect(f.create()).resolves.toMatchObject({userId:actor.sub,organizationId:org});});
 it('preserves the inspection location and address across draft saves',async()=>{const f=fixture();await f.create();const fields={...f.fields,inspectionPosition:{latitude:43.2,longitude:76.9},inspectionAddress:'Астана, улица Тест 1'};const row=await f.service.save(actor,id,{organizationId:org,version:1,fields});expect(row.fields).toMatchObject(fields);});
 it('retains the correction destination and unrelated fields across saved edits',async()=>{const f=fixture();await f.create();const fields={...f.fields,screen:16,correctionReturnStep:23,ownerName:'unchanged owner',vehicleVin:'CORRECTED'};const saved=await f.service.save(actor,id,{organizationId:org,version:1,fields});expect(saved.fields).toMatchObject(fields);});
 it('hides a confirmed delivery from the draft list without deleting private data',async()=>{
  const f=fixture();const linked='33333333-3333-4333-8333-333333333333';
  await f.service.save(actor,id,{organizationId:org,version:0,fields:{...f.fields,draftInspectionId:linked}});
  f.db.inspection.findMany.mockResolvedValue([{id:linked,organizationId:org}]);
  expect((await f.service.list(actor)).items).toEqual([]);
  expect(f.db.inspection.findMany).toHaveBeenCalledWith({where:{id:{in:[linked]},status:{in:['submitted','quality_approved','approved']}},select:{id:true,organizationId:true}});
  expect(f.db.inspectionDraft.deleteMany).not.toHaveBeenCalled();
  expect((await f.service.detail(actor,id)).fields).toHaveProperty('draftInspectionId',linked);
 });
 it('keeps unsent or unrelated linked drafts visible',async()=>{
  const f=fixture();const linked='33333333-3333-4333-8333-333333333333';
  await f.service.save(actor,id,{organizationId:org,version:0,fields:{...f.fields,draftInspectionId:linked}});
  expect((await f.service.list(actor)).items).toHaveLength(1);
  f.db.inspection.findMany.mockResolvedValue([{id:linked,organizationId:'other-org'}]);
  expect((await f.service.list(actor)).items).toHaveLength(1);
 });
 it('saves incomplete fields without creating/sending an inspection',async()=>{const f=fixture();expect(await f.create()).toMatchObject({userId:actor.sub,version:1,fields:{screen:18}});expect(f.db.inspection.create).not.toHaveBeenCalled();expect(f.db.inspection.update).not.toHaveBeenCalled();});
 it('shares reads/files inside the organization, but only one inspector edits at a time',async()=>{
 const f=fixture();await f.create();const other={...actor,sub:'inspector-b',sid:'session-b'};
 expect((await f.service.detail(other,id)).userId).toBe(actor.sub);
 await expect(f.service.claim(other,id)).rejects.toThrow('сейчас редактирует');
 await f.service.release(actor,id);await f.service.claim(other,id);
 const saved=await f.service.save(other,id,{organizationId:org,version:1,fields:{...f.fields,ownerName:'Updated by colleague'}});
 expect(saved).toMatchObject({id,userId:actor.sub,version:2,fields:{ownerName:'Updated by colleague'}});
 await expect(f.service.save(actor,id,{organizationId:org,version:2,fields:f.fields})).rejects.toThrow('сейчас редактирует');
 const file={buffer:Buffer.from('colleague-original'),originalname:'tag.jpg',mimetype:'image/jpeg'};
 await f.service.upload(other,id,'primary_cylinder',2,file);
 expect((await f.service.file(actor,id,'primary_cylinder')).buffer).toEqual(file.buffer);
 expect([...f.blobs.keys()][0]).toContain('/'+actor.sub+'/'+id+'/');
 await expect(f.service.remove(other,id)).rejects.toThrow('только его автор');
 });
 it('denies other organizations reads, files, claims and writes',async()=>{
 const f=fixture();await f.create();f.setMember(false);const other={...actor,sub:'outsider'};
 for(const action of [()=>f.service.detail(other,id),()=>f.service.file(other,id,'primary_tech'),()=>f.service.claim(other,id),()=>f.service.remove(other,id)]) await expect(action()).rejects.toThrow('не найден');
 await expect(f.service.save(other,id,{organizationId:org,version:1,fields:f.fields})).rejects.toThrow('Нет доступа');
 });
 it('allows handover after lease expiry or a revoked login session without changing form version',async()=>{
  for(const revoked of [false,true]){
   const f=fixture();await f.create();const lease=await f.db.inspectionDraftLease.findUnique({where:{draftId:id}});
   if(revoked)lease.session.revokedAt=new Date();else lease.expiresAt=new Date(Date.now()-1000);
   const peer={...actor,sub:'inspector-b',sid:'session-b'};
   expect(await f.service.claim(peer,id)).toMatchObject({id,userId:actor.sub,version:1});
  }
 });
 it('a released heartbeat cannot silently reclaim a colleague draft',async()=>{const f=fixture();await f.create();await f.service.release(actor,id);await expect(f.service.claim(actor,id,undefined,true)).rejects.toThrow('Откройте общий черновик');});
 it('never lets a late autosave by the original author reclaim a released draft',async()=>{
  const f=fixture();await f.create();await f.service.release(actor,id);
  await expect(f.service.save(actor,id,{organizationId:org,version:1,fields:{...f.fields,ownerName:'late'}})).rejects.toThrow('Откройте общий черновик');
  expect((await f.service.detail(actor,id)).fields).not.toMatchObject({ownerName:'late'});
  await f.service.claim(actor,id);expect(await f.service.save(actor,id,{organizationId:org,version:1,fields:f.fields})).toMatchObject({version:2});
 });
 it('a delayed browser-exit release cannot delete a newer claim even with the same tab token',async()=>{
  const f=fixture();await f.create();const lease=await f.db.inspectionDraftLease.findUnique({where:{draftId:id}});
  const expiredPage=new Date(+lease.expiresAt-1000).toISOString();
  await f.service.release(actor,id,undefined,expiredPage);
  expect((await f.service.detail(actor,id)).leaseExpiresAt).toEqual(lease.expiresAt);
  await f.service.release(actor,id,undefined,lease.expiresAt.toISOString());
  expect((await f.service.detail(actor,id)).leaseExpiresAt).toBeNull();
 });
 it('rejects malformed exit timestamps without clearing the editor',async()=>{
  const f=fixture();await f.create();await expect(f.service.release(actor,id,undefined,'bad-date')).rejects.toThrow('Недопустимая');
  expect((await f.service.detail(actor,id)).leaseExpiresAt).not.toBeNull();
 });
 it('scopes separate tabs by their editor token, not only their account',async()=>{const f=fixture();await f.create();await f.service.release(actor,id);const one='11111111-1111-4111-8111-111111111111',two='22222222-2222-4222-8222-222222222222';await f.service.claim(actor,id,one);await expect(f.service.claim(actor,id,two)).rejects.toThrow('сейчас редактирует');await f.service.release(actor,id,two);await expect(f.service.claim(actor,id,two)).rejects.toThrow('сейчас редактирует');});
 it('explicit self recovery fences the abandoned browser without changing draft contents',async()=>{
  const f=fixture();await f.create();await f.service.release(actor,id);
  const oldToken='11111111-1111-4111-8111-111111111111',newToken='22222222-2222-4222-8222-222222222222';
  const before=await f.service.claim(actor,id,oldToken);
  const recovered=await f.service.claim(actor,id,newToken,false,true);
  expect(recovered).toMatchObject({id,version:before.version,fields:before.fields,files:before.files});
  await expect(f.service.claim(actor,id,oldToken,true,true)).rejects.toThrow('Откройте общий черновик');
  await expect(f.service.claim(actor,id,oldToken)).rejects.toThrow('сейчас редактирует');
  await expect(f.service.save(actor,id,{organizationId:org,version:1,fields:{...f.fields,ownerName:'STALE'}},oldToken)).rejects.toThrow('сейчас редактирует');
  await f.service.release(actor,id,oldToken);
  expect(await f.service.save(actor,id,{organizationId:org,version:1,fields:{...f.fields,ownerName:'RECOVERED'}},newToken)).toMatchObject({version:2,fields:{ownerName:'RECOVERED'}});
 });
 it('a new valid session may explicitly resume its own abandoned editor',async()=>{
  const f=fixture();await f.create();const restarted={...actor,sid:'new-session'};
  f.db.session.findUnique.mockImplementation(async({where}:any)=>({id:where.id,userId:actor.sub,expiresAt:new Date(Date.now()+3600000),user:{isBlocked:false,mustChangePassword:false}}));
  await expect(f.service.claim(restarted,id,undefined,false,true)).resolves.toMatchObject({id,version:1});
  await expect(f.service.claim(actor,id,undefined,true)).rejects.toThrow('Откройте общий черновик');
 });
 it('self recovery never steals another inspector editor',async()=>{
  const f=fixture();await f.create();const other={...actor,sub:'inspector-b',sid:'session-b'};
  await expect(f.service.claim(other,id,undefined,false,true)).rejects.toThrow('сейчас редактирует');
  expect(await f.service.detail(actor,id)).toMatchObject({version:1,fields:f.fields});
 });
 it('a revoked self-recovery session cannot replace the live lease',async()=>{
  const f=fixture();await f.create();f.db.session.findUnique.mockResolvedValue({userId:actor.sub,revokedAt:new Date(),expiresAt:new Date(Date.now()+3600000),user:{}});
  await expect(f.service.claim({...actor,sid:'revoked'},id,undefined,false,true)).rejects.toThrow('Войдите заново');
  expect(f.db.inspectionDraftLease.upsert).toHaveBeenCalledTimes(1);
 });
 it.each(['quality_control','admin'])('refuses %s accounts even inside the same organization',async role=>{const f=fixture();f.setRole(role);await expect(f.create()).rejects.toThrow('только инспектору');expect(f.db.inspectionDraft.create).not.toHaveBeenCalled();});
 it('refuses inactive or unrelated organization membership',async()=>{const f=fixture();f.setMember(false);await expect(f.create()).rejects.toThrow('Нет доступа');});
 it('rejects stale writes from another device without overwriting the newer form',async()=>{const f=fixture();await f.create();await f.service.save(actor,id,{organizationId:org,version:1,fields:{...f.fields,ownerName:'new'}});await expect(f.service.save(actor,id,{organizationId:org,version:1,fields:{...f.fields,ownerName:'stale'}})).rejects.toThrow('другом устройстве');expect((await f.service.detail(actor,id)).fields).toMatchObject({ownerName:'new'});});
 it('rejects duplicate UUID creation instead of replacing another draft',async()=>{const f=fixture();await f.create();await expect(f.create()).rejects.toThrow('другом устройстве');});
 it('never accepts authentication data, an unknown step, or user-controlled file paths',async()=>{const f=fixture();for(const fields of [{...f.fields,password:'private'},{...f.fields,files:{path:'/etc/passwd'}},{...f.fields,screen:99}])await expect(f.service.save(actor,id,{organizationId:org,version:0,fields})).rejects.toThrow();expect(f.db.inspectionDraft.create).not.toHaveBeenCalled();});
 it('stores and returns the original photo, verifies its checksum and avoids duplicate storage',async()=>{const f=fixture();await f.create();const file={buffer:Buffer.from('original-photo-data'),originalname:'original.jpg',mimetype:'image/jpeg'};
  const row=await f.service.upload(actor,id,'primary_tech',1,file);expect(row.version).toBe(2);expect((row.files as any).primary_tech.verification).toMatchObject({moderationStatus:'manual_review'});expect((await f.service.file(actor,id,'primary_tech')).buffer.equals(file.buffer)).toBe(true);
  await f.service.upload(actor,id,'primary_tech',2,file);expect(f.storage.putObject).toHaveBeenCalledTimes(1);expect(f.moderation.check).toHaveBeenCalledWith(file.buffer,'original.jpg','tech_passport');
  f.blobs.set((row.files as any).primary_tech.objectKey,Buffer.from('tampered'));await expect(f.service.file(actor,id,'primary_tech')).rejects.toThrow('повреждён');
 });
 it('rechecks an identical original against current screening and never reuses an old approval after rejection',async()=>{
  const f=fixture();await f.create();const file={buffer:Buffer.from('original'),originalname:'x.jpg',mimetype:'image/jpeg'};
  await f.service.upload(actor,id,'primary_cylinder',1,file);
  f.moderation.check.mockRejectedValue(new Error('new policy refuses screen'));
  await expect(f.service.upload(actor,id,'primary_cylinder',2,file)).rejects.toThrow('new policy refuses screen');
  expect((await f.service.detail(actor,id)).version).toBe(2);expect(f.storage.putObject).toHaveBeenCalledTimes(1);
 });
 it('does not store a rejected photo or update its draft',async()=>{const f=fixture();await f.create();f.moderation.check.mockRejectedValue(new Error('screen detected'));await expect(f.service.upload(actor,id,'primary_cylinder',1,{buffer:Buffer.from('screen'),originalname:'x.jpg',mimetype:'image/jpeg'})).rejects.toThrow('screen detected');expect(f.storage.putObject).not.toHaveBeenCalled();expect(f.db.inspectionDraft.updateMany).not.toHaveBeenCalled();});
 it('lists drafts only in the authenticated owner namespace and removes only that owner record',async()=>{const f=fixture();await f.create();await f.service.list(actor);expect(f.db.inspectionDraft.findMany).toHaveBeenCalledWith(expect.objectContaining({where:{organization:expect.objectContaining({members:{some:{userId:actor.sub,role:{in:['inspector','inspection_org']}}}})}}));await f.service.remove(actor,id);await expect(f.service.detail(actor,id)).rejects.toThrow('не найден');});
 it('attaches staged originals through normal inspection authorization and screening',async()=>{const draft:any={assertEditable:jest.fn(async()=>{}),file:jest.fn(async()=>({file:{name:'tag.jpg',mime:'image/jpeg'},buffer:Buffer.from('original')}))};const inspections:any={uploadPhoto:jest.fn(async()=>({ok:true}))};const controller=new InspectionDraftsController(draft,inspections);await controller.attach(actor,id,'inspection-id',{type:'primary_cylinder',lat:43,lng:76});expect(inspections.uploadPhoto).toHaveBeenCalledWith('inspection-id','cylinder_label',expect.objectContaining({buffer:Buffer.from('original')}),actor,{lat:43,lng:76,draftId:id,draftToken:undefined});});
});
describe('Recovering the first photo checkpoint',()=>{
 const token='99999999-9999-4999-8999-999999999999';
 const original={screen:15,ownerName:'',inspectionCertificateNumber:'123',inspectionPosition:{latitude:51,longitude:71}};
 const filled={...original,screen:18,ownerName:'Test',inspectionPosition:{latitude:51.001,longitude:71}};
 it('recovers the same editor after a lost response, without creating a duplicate',async()=>{
  const f=fixture();
  const save=(fields:any,version:number)=>f.service.save(actor,id,{organizationId:org,version,fields},token);
  await save(original,0);
  const updated=await save(filled,0);
  expect(updated.version).toBe(2);
  expect(updated.fields).toMatchObject({...filled,inspectionPosition:original.inspectionPosition});
  expect(f.db.auditLog.create).toHaveBeenCalled();
  expect((await save({...filled,inspectionPosition:original.inspectionPosition},1)).version).toBe(3);
  await expect(save({...filled,ownerName:'Other'},1)).rejects.toThrow();
  await expect(save({...filled,inspectionPosition:null},1)).rejects.toThrow();
  await expect(save({...filled,screen:15},1)).rejects.toThrow();
  await expect(f.service.save(actor,id,{organizationId:org,version:1,fields:filled},id)).rejects.toThrow();
 });
});
it('keeps the same GPS literals on field and first photo acknowledgements',async()=>{
 const f=fixture(),position={latitude:51.12345678901234,longitude:71.34567890123456};
 const fields={...f.fields,inspectionPosition:position};
 let payload='';
 f.db.$executeRaw.mockImplementation(async(_:any,value:string)=>{payload=value;return 1});
 f.db.$queryRaw.mockImplementation(async(sql:TemplateStringsArray)=>sql[0].includes('fields::text')&&payload?[{payload}]:[]);
 const read=f.db.inspectionDraft.findFirst.getMockImplementation();
 f.db.inspectionDraft.findFirst.mockImplementation(async(q:any)=>{
  const row=await read(q);
  if(row?.fields?.inspectionPosition)row.fields.inspectionPosition.latitude+=1e-14;
  return row;
 });
 const saved=await f.service.save(actor,id,{organizationId:org,version:0,fields});
 expect(saved.fields.inspectionPosition).toEqual(position);
 const uploaded=await f.service.upload(actor,id,'primary_cylinder',saved.version,{buffer:Buffer.from('test'),originalname:'test.jpg',mimetype:'image/jpeg'});
 expect(uploaded.fields.inspectionPosition).toEqual(position);
 expect(uploaded.files.primary_cylinder.checksum).toBeTruthy();
});
