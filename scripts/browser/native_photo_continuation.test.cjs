// Synthetic intercepted APIs only. Exercises the actual production camera flow
// with 12 MP originals; no real accounts, inspections or uploads are touched.
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222',id='11111111-1111-4111-8111-111111111111',owner='camera-inspector';
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});
 const context=await browser.newContext({viewport:{width:393,height:760}});
 const rows=new Map(),blobs=new Map(),uploads=new Map();let legacyChecks=0,submissions=0,navigations=0,releases=0,photoOutageAttempts=0,rejectFirstPhoto=true,vehicleAttempts=0,vehicleReadFailures=0,loseVehicleAcknowledgement=true;
 await context.addInitScript(({owner,org})=>{
  for(const[k,v]of Object.entries({accessToken:'synthetic',refreshToken:'synthetic-refresh',lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));
  localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));
  window.__previewSurfaces=[];
  const encode=HTMLCanvasElement.prototype.toBlob;
  HTMLCanvasElement.prototype.toBlob=function(cb,type,quality){if(type==='image/png')window.__previewSurfaces.push([this.width,this.height]);return encode.call(this,cb,type,quality)};
 },{owner,org});
 await context.route('**/api/v1/**',async route=>{
  const req=route.request(),path=new URL(req.url()).pathname.replace('/api/v1',''),method=req.method();let value={items:[]},status=200;
  if(path==='/auth/refresh')value={accessToken:'synthetic',refreshToken:'synthetic-refresh',user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
  if(path==='/auth/identity/status')value={required:true,verified:true};
  if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',status:'active',name:'Camera fixture',members:[{id:'m',userId:owner,role:'inspector'}]}]};
  if(path==='/inspection-drafts')value={items:[...rows.values()]};
  if(path==='/inspections/location/resolve')value={address:'Тестовый адрес 1'};
  const lease=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
  if(lease){if(lease[2]==='release')releases++;value=lease[2]==='release'?{ok:true}:rows.get(lease[1]);}
  const m=path.match(/^\/inspection-drafts\/([^/]+)(?:\/files\/([^/]+))?$/);
  if(m){const key=m[1],type=m[2],old=rows.get(key);
   if(method==='PUT'){const b=req.postDataJSON();assert.equal(b.version,old?.version||0);value={id:key,userId:owner,organizationId:org,version:(old?.version||0)+1,fields:b.fields,files:old?.files||{},updatedAt:new Date().toISOString()};rows.set(key,value);}
   else if(type&&method==='GET')return route.fulfill({body:blobs.get(type),contentType:'application/octet-stream'});
   else if(type&&method==='POST'){
    if(type==='primary_vehicle'&&++vehicleAttempts>1)console.log('DUPLICATE_POST_AFTER_LOST_READBACK');
    if(type==='primary_cylinder'&&rejectFirstPhoto){rejectFirstPhoto=false;return route.fulfill({status:400,contentType:'application/json',body:JSON.stringify({message:'Synthetic review rejection for pending photo recovery'})})}
    if(type==='primary_tech'&&photoOutageAttempts++<7){
      if(photoOutageAttempts===1)return route.abort('failed');
      return route.fulfill({status:photoOutageAttempts%2?503:504,contentType:'text/html',body:'<h1>Synthetic gateway outage</h1>'});
    }
    const raw=req.postDataBuffer(),boundary=req.headers()['content-type'].match(/boundary=(.*)/)[1],start=raw.indexOf(Buffer.from('filename=')),begin=raw.indexOf(Buffer.from('\r\n\r\n'),start)+4,end=raw.lastIndexOf(Buffer.from('\r\n--'+boundary)),bytes=Buffer.from(raw.subarray(begin,end));
    const version=Number(raw.toString('latin1').match(/name="version"\r\n\r\n(\d+)/)[1]);if(version!==old.version)return route.fulfill({status:409,json:{message:'Synthetic revision conflict'}});
    uploads.set(type,(uploads.get(type)||0)+1);blobs.set(type,bytes);
    const name=raw.toString('latin1').match(/filename="([^"]+)"/)[1];
    value={...old,version:old.version+1,files:{...old.files,[type]:{name,checksum:createHash('sha256').update(bytes).digest('hex'),verification:{moderationStatus:'local_checked'}}},updatedAt:new Date().toISOString()};rows.set(key,value);
    // Delayed acknowledgement models a real upload, not instant client success.
    await new Promise(r=>setTimeout(r,300));
    if(type==='primary_vehicle'&&loseVehicleAcknowledgement){
      loseVehicleAcknowledgement=false;
      vehicleReadFailures=1;
      // A same-draft navigation checkpoint advanced while the photo response
      // was lost. Preserve all business values and exact stored photo bytes.
      rows.set(key,{...value,version:value.version+1,fields:{...value.fields,screen:20}});
      return route.fulfill({status:503,json:{message:'Synthetic committed upload response lost'}});
    }
   }else {
    if(method==='GET'&&!type&&vehicleReadFailures>0){vehicleReadFailures--;return route.fulfill({status:503,json:{message:'Synthetic readback outage'}});}
    value=old;
   }
  }
  if(path==='/inspections/photo-moderation/check'){legacyChecks++;value={moderationStatus:'local_checked'};}
  if(method==='POST'&&path.startsWith('/inspections')&&path!=='/inspections/photo-moderation/check'&&path!=='/inspections/location/resolve')submissions++;
  await route.fulfill({status,json:value});
 });
 const page=await context.newPage();page.setDefaultTimeout(10000);page.on('pageerror',e=>{console.error('PAGEERROR',e.message)});
 try{
  await page.goto(origin+'/not-found.html');await require('./seed_active_recovery.cjs')(page);
  const fields={localDraftId:id,organizationId:org,screen:18,inspectionCertificateNumber:'PHOTO-12000',ownerName:'ORIGINAL OWNER',ownerAddress:'ORIGINAL ADDRESS',vehiclePlate:'777AAA01',vehicleVin:'ORIGINALVIN',inspectionPosition:{latitude:51.1,longitude:71.4,timestamp:Date.now(),accuracy:5,altitude:0,altitude_accuracy:0,heading:0,heading_accuracy:0,speed:0,speed_accuracy:0},inspectionAddress:'Тестовый адрес 1'};
  rows.set(id,{id,userId:owner,organizationId:org,version:1,fields,files:{},updatedAt:new Date().toISOString()});
  await page.evaluate(async({owner,id,fields})=>{await window.ersiInspectionRecovery.save(owner,JSON.stringify({...fields,remoteVersion:1}),[]);sessionStorage.setItem('ersi.active-inspection.v1',JSON.stringify({owner,draftId:id}));},{owner,id,fields});
  const originals=[];
  for(let n=0;n<3;n++) originals.push(Buffer.from(await page.evaluate(n=>{const c=document.createElement('canvas');c.width=4000;c.height=3000;const x=c.getContext('2d');x.fillStyle=['#cdcdbb','#baccba','#bccbdd'][n];x.fillRect(0,0,4000,3000);x.fillStyle='#222';for(let y=40;y<2950;y+=40)x.fillRect(40,y,3900,5);x.font='100px sans-serif';x.fillText('ORIGINAL CAMERA '+n,100,150);return c.toDataURL('image/jpeg',.98).split(',')[1]},n),'base64'));
  // A portrait phone shot stores orientation in EXIF rather than rewriting pixels.
  const exif=Buffer.from('45786966000049492a0008000000010012010300010000000600000000000000','hex');
  const app1=Buffer.alloc(4);app1[0]=255;app1[1]=225;app1.writeUInt16BE(exif.length+2,2);
  originals[2]=Buffer.concat([originals[2].subarray(0,2),app1,exif,originals[2].subarray(2)]);
  page.on('framenavigated' ,f=>{if(f===page.mainFrame())navigations++});
  await page.goto(origin+'/');await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());
  await page.evaluate(()=>Object.defineProperty(navigator,'userAgent',{value:'Mozilla/5.0 (Linux; Android 10; SM-G960F) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36',configurable:true}));
  let initialNavigations=navigations;
  const slots=['primary_cylinder','primary_vehicle','primary_tech'];
  async function until(fn){for(let n=0;n<200;n++){if(await fn())return;await page.waitForTimeout(100)}throw Error('Timed out waiting for photo checkpoint');}
  for(let n=0;n<3;n++){
   await page.mouse.move(200,400);await page.mouse.wheel(0,-2000);await page.waitForTimeout(100);
   if(n<2){await page.mouse.wheel(0,1000);await page.waitForTimeout(150);}
   console.log('capture step',n);
   const camera=page.waitForEvent('filechooser');camera.catch(()=>{});
   const label=n===2?'СФОТОГРАФИРОВАТЬ БУМАЖНЫЙ ТЕХПАСПОРТ':'СДЕЛАТЬ ФОТО';
   await page.getByRole('button',{name:label,exact:true}).click();
   const chooser=await camera;
   // Mobile Safari may pagehide the web page while its native camera is open.
   // This is a suspension, not a handover of the draft to another inspector.
   const releasesBeforeCamera=releases;
   await page.evaluate(()=>window.dispatchEvent(new PageTransitionEvent('pagehide',{persisted:true})));
   await chooser.setFiles({name:'camera-'+n+'.jpg',mimeType:'image/jpeg',buffer:originals[n]});
   await page.evaluate(()=>window.dispatchEvent(new PageTransitionEvent('pageshow',{persisted:true})));
   await page.getByText('ПРЕДПРОСМОТР ФОТО',{exact:true}).waitFor();
   const pendingOriginal=await page.evaluate(async({owner,id})=>{
    const record=await window.ersiInspectionRecovery.read(owner,id);
    return Array.from(record.pendingPhotos.at(-1).bytes);
   },{owner,id});
   assert.deepEqual(Buffer.from(pendingOriginal),originals[n],'original checkpointed before confirmation');
   await page.getByRole('button',{name:'ИСПОЛЬЗОВАТЬ ФОТО',exact:true}).click();
   if(n===0){
    await page.getByText(/Synthetic review rejection/i).first().waitFor();
    const pending=await page.evaluate(async({owner,id})=>Array.from((await window.ersiInspectionRecovery.read(owner,id)).pendingPhotos[0].bytes),{owner,id});
    assert.deepEqual(Buffer.from(pending),originals[0]);
    await page.reload();await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());
    await page.evaluate(()=>Object.defineProperty(navigator,'userAgent',{value:'Mozilla/5.0 (Linux; Android 10; SM-G960F) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36',configurable:true}));
    initialNavigations=navigations;
    await page.getByRole('button',{name:'СДЕЛАТЬ ФОТО',exact:true}).waitFor();
    let reopened=false;const onChooser=()=>{reopened=true};page.on('filechooser',onChooser);
    await page.getByRole('button',{name:'СДЕЛАТЬ ФОТО',exact:true}).click();
    await page.getByText('ПРЕДПРОСМОТР ФОТО',{exact:true}).waitFor();page.off('filechooser',onChooser);assert.equal(reopened,false);
    await page.getByRole('button',{name:'ИСПОЛЬЗОВАТЬ ФОТО',exact:true}).click();
    console.log('PASS unconfirmed original survives reload and resumes preview without reopening the camera');
   }
   await until(()=>blobs.has(slots[n]));
   await page.getByText('ПРЕДПРОСМОТР ФОТО',{exact:true}).waitFor({state:'detached'});
   await until(async()=>{const r=await page.evaluate(({owner,id})=>window.ersiInspectionRecovery.read(owner,id),{owner,id});return r&&r.files.some(f=>f.type===slots[n])});
   assert.equal(navigations,initialNavigations,'accepting camera photo must not navigate/reload');
   assert.equal(releases,releasesBeforeCamera,'native camera suspension must retain the draft lease');
   assert.equal(rows.get(id).fields.ownerName,'ORIGINAL OWNER');
   assert.deepEqual(blobs.get(slots[n]),originals[n]);
   assert.equal(uploads.get(slots[n]),1,'original upload should not repeat for moderation/checkpoint');
   if(n===1){
    assert.equal(vehicleAttempts,1,'lost upload acknowledgement plus readback outage must not send a second POST');
    assert.equal(vehicleReadFailures,0);
    console.log('PASS overlapping navigation checkpoint and lost photo acknowledgement plus lost readback: one POST, original checksum and no navigation');
   }
   await page.getByRole('button',{name:'ДАЛЕЕ',exact:true}).click();
   if(n===2) await page.getByRole('button',{name:'СФОТОГРАФИРОВАТЬ БУМАЖНЫЙ ТЕХПАСПОРТ',exact:true}).waitFor({state:'detached'});
  }
  assert.equal(legacyChecks,0,'the same original must not be sent twice');assert.equal(submissions,0);
  const surfaces=await page.evaluate(()=>window.__previewSurfaces);assert.equal(surfaces.length,3);for(const[w,h]of surfaces)assert(w<=1800&&h<=1800,'full-size original must stay out of CanvasKit');assert.deepEqual(surfaces[2],[1350,1800],'EXIF orientation must be respected in display');
  assert(photoOutageAttempts>=8,'photo upload must recover after exhausting foreground retries');
  assert.equal(await page.getByText('НЕ УДАЛОСЬ ВЫПОЛНИТЬ ДЕЙСТВИЕ',{exact:true}).count(),0);
  assert.equal(rows.size,1);assert.equal(rows.get(id).fields.localDraftId,id);
  console.log('PASS 3 x 12MP native camera originals: current step retained, no reload/home navigation, exact original bytes, one upload per photo, bounded display surfaces, same draft');
  await until(()=>rows.get(id).fields.screen===21);
  // Recovery after an explicit browser reload keeps all three accepted originals.
  await page.evaluate(({owner,id})=>{sessionStorage.removeItem('ersi.active-inspection.v1');sessionStorage.removeItem('ersi.draft-editor.v1:'+owner+':'+id)},{owner,id});
  await page.reload();await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());
  await until(async()=>{const r=await page.evaluate(({owner,id})=>window.ersiInspectionRecovery.read(owner,id),{owner,id});return r&&r.files.length===3});
  await page.waitForFunction(()=>window.ersiWebPushAvailable===true);await page.waitForTimeout(300);
  await page.getByText('СРОК ДЕЙСТВИЯ СВИДЕТЕЛЬСТВА',{exact:true}).first().waitFor();
  assert.equal(uploads.size,3);for(const n of uploads.values())assert.equal(n,1);
  console.log('PASS browser restoration without the tab pointer recovers the same draft and accepted originals without duplicate uploads');
 }catch(e){console.error('BODY',await page.locator('body').innerText());await page.screenshot({path:'/tmp/camera-native-failure.png'});throw e;}finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
