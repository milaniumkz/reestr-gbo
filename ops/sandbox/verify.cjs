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
 const [a,b]=actors;
 const before=await api('/api/v1/auth/identity/status',{token:a.token});assert.equal(before.required,videoRequired);assert.equal(before.verified,!videoRequired);
 await api('/api/v1/inspection-drafts',{token:a.token,status:videoRequired?403:200});
 // This permission is attached only to two short-lived smoke-test sessions in
 // this physically separate DB. Real test employees remain unenrolled/unverified.
 if(videoRequired)await db.session.updateMany({where:{id:{in:actors.map(x=>x.sid)},userId:{in:uid}},data:{identityVerifiedAt:new Date()}});
 await db.auditLog.create({data:{action:'sandbox.smoke.test_session_authorized',entity:'session',metadata:{userIds:uid,productionTouched:false}}});
 let record=await api('/api/v1/inspection-drafts/'+draftId,{method:'PUT',token:a.token,editor:a.editor,body:{organizationId:org.id,version:0,fields:{localDraftId:draftId,organizationId:org.id,screen:15,inspectionCertificateNumber:'SMOKE-'+draftId,ownerName:'Проверка сохранения',ownerKind:'individual'}}});
 // Recover the same inspector after a lost browser key and a fresh login.
 const restarted=await api('/api/v1/auth/login',{method:'POST',body:{phone:a.user.phone,password,role:'inspection_org',bin:org.bin,deviceName:'isolated browser restart regression'}});
 const restartedSid=JSON.parse(Buffer.from(restarted.accessToken.split('.')[1],'base64url')).sid;sessions.push(restarted.accessToken);
 if(videoRequired)await db.session.updateMany({where:{id:restartedSid,userId:a.user.id},data:{identityVerifiedAt:new Date()}});
 const abandoned={...a};a.token=restarted.accessToken;a.sid=restartedSid;a.editor=crypto.randomUUID();
 const recovered=await api('/api/v1/inspection-drafts/'+draftId+'/claim',{method:'POST',token:a.token,editor:a.editor,body:{takeoverOwn:true}});
 assert.equal(recovered.version,record.version);assert.deepEqual(recovered.fields,record.fields);
 const staleHeartbeat=await api('/api/v1/inspection-drafts/'+draftId+'/heartbeat',{method:'POST',token:abandoned.token,editor:abandoned.editor,body:{},status:409});assert.equal(staleHeartbeat.code,'DRAFT_LEASE_REQUIRED');
 await api('/api/v1/inspection-drafts/'+draftId+'/release',{method:'POST',token:abandoned.token,editor:abandoned.editor,body:{}});
 record=recovered;
 const pixels=crypto.randomBytes(800*600*3),original=await sharp(pixels,{raw:{width:800,height:600,channels:3}}).jpeg({quality:92}).toBuffer();
 const form=new FormData();form.append('version',String(record.version));form.append('file',new Blob([original],{type:'image/jpeg'}),'sandbox-original.jpg');
 record=await api('/api/v1/inspection-drafts/'+draftId+'/files/primary_cylinder',{method:'POST',token:a.token,editor:a.editor,body:form});
 fileKey=record.files.primary_cylinder.objectKey;
 assert.equal(record.files.primary_cylinder.checksum,crypto.createHash('sha256').update(original).digest('hex'));
 assert.deepEqual(await api('/api/v1/inspection-drafts/'+draftId+'/files/primary_cylinder',{token:a.token}),original);
 assert.deepEqual(fs.readFileSync(path.join(process.env.LOCAL_STORAGE_PATH,process.env.S3_BUCKET,fileKey)),original);
 for(let cycle=0;cycle<100;cycle++){
  const oldEditor=a.editor;a.editor=crypto.randomUUID();
  const sameDraft=await api('/api/v1/inspection-drafts/'+draftId+'/claim',{method:'POST',token:a.token,editor:a.editor,body:{takeoverOwn:true}});
  assert.equal(sameDraft.id,draftId);assert.deepEqual(sameDraft.fields,record.fields);assert.deepEqual(sameDraft.files,record.files);assert.equal(sameDraft.version,record.version);
  await api('/api/v1/inspection-drafts/'+draftId+'/heartbeat',{method:'POST',token:a.token,editor:oldEditor,body:{},status:409});
  await api('/api/v1/inspection-drafts/'+draftId+'/release',{method:'POST',token:a.token,editor:oldEditor,body:{}});
  record=await api('/api/v1/inspection-drafts/'+draftId,{method:'PUT',token:a.token,editor:a.editor,body:{organizationId:org.id,version:record.version,fields:{...record.fields,ownerAddress:'Isolated resume cycle '+cycle}}});
  assert.equal(record.files.primary_cylinder.checksum,crypto.createHash('sha256').update(original).digest('hex'));
 }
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
 console.log(JSON.stringify({sandboxHealthy:true,database:name,webAndAdminBanner:true,drafts:'real API save, exact original bytes, conflict, release, colleague continuation and same UUID verified',productionDataCopied:false,ownEditorRecoveries:100,newLoginRecovery:true,staleEditorsFenced:true,inspectorVideoRequired:videoRequired,independentIdentityEngine:true}));
})().catch(error=>{console.error('Sandbox verification failed:',error.message);process.exitCode=1;}).finally(async()=>{
 for(const token of sessions){try{await api('/api/v1/auth/logout',{method:'POST',token,body:{},status:201});}catch{}}
 if(uid.length){await db.inspectionDraft.deleteMany({where:{id:draftId,userId:{in:uid}}});await db.storageObject.deleteMany({where:{createdById:{in:uid}}});await db.auditLog.updateMany({where:{actorId:{in:uid}},data:{actorId:null}});await db.user.deleteMany({where:{id:{in:uid},fullName:'Автотест изолированного контура'}});
  for(const id of uid){assert.match(id,/^[a-f0-9-]{36}$/);fs.rmSync(path.join(process.env.LOCAL_STORAGE_PATH,process.env.S3_BUCKET,'inspection-drafts',id),{recursive:true,force:true});}
 }
 await db.$disconnect();
});
