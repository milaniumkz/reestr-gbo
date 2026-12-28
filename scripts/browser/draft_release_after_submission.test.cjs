// Synthetic-only browser test: APIs are intercepted, with a deliberately lost
// first save response. No real inspection or user data is read or written.
const {chromium}=require('playwright'), assert=require('node:assert/strict'), {createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222', key='11111111-1111-4111-8111-111111111111', legacy='33333333-3333-4333-8333-333333333333';
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});
 try { for(const [linked,shared] of [[false,false],[true,false],[true,true]]){
  const context=await browser.newContext({viewport:{width:430,height:1800},geolocation:{latitude:51.1,longitude:71.4},permissions:['geolocation']}), rows=new Map(), blobs=new Map();let saves=0, business=null, businessCreates=0, submitted=0, legacyWrites=0, gps=0,firstPhotoBefore=false,firstPhotoAfter=false,photoWrites=new Map(),stalePhotoRequests=0,lateReleases=0;
  const types=['primary_cylinder','primary_vehicle','primary_tech','applicant_application','gas_work_record','cylinder_work_record','gas_inspection_report','cylinder_inspection_report'];
  await context.addInitScript(()=>{for(const[k,v]of Object.entries({accessToken:'test-access',refreshToken:'test-refresh',lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true,inspectionWorkspaceRole:'inspector:22222222-2222-4222-8222-222222222222:inspector'}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));});
  await context.route('**/api/v1/**',async route=>{
   const req=route.request(),path=new URL(req.url()).pathname.replace('/api/v1',''),method=req.method();let value={items:[]},status=200;
   if(path==='/auth/refresh')value={accessToken:'test-access',refreshToken:'test-refresh',user:{sub:'inspector',phone:'test',roles:['inspection_org']}};
   if(path==='/auth/identity/status')value={required:true,verified:true};
   if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:['inspector','quality_control','admin'].map(role=>({id:role,userId:'inspector',role}))}]};
   if(path==='/inspection-drafts')value={items:[...rows.values()]};
   if(path==='/inspections')value={items:business?[business]:[]};
   if(path==='/inspections/location/resolve'){gps++;value={address:'Астана, улица Тест 1'};}
   const leaseAction=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
 if(leaseAction){
  if(leaseAction[2]==='release'&&!rows.has(leaseAction[1])){if(leaseAction[1]===key&&submitted===1)lateReleases++;return route.fulfill({status:404,json:{message:'Черновик не найден'}});}
  value=leaseAction[2]==='release'?{ok:true}:rows.get(leaseAction[1]);
 }
 const m=path.match(/^\/inspection-drafts\/([^/]+)(?:\/files\/([^/]+)|\/attach\/([^/]+))?$/);
   if(m){const old=rows.get(m[1]);
    if(method==='PUT'){const b=req.postDataJSON();assert.equal(b.version,old?.version||0);value={id:m[1],userId:old?.userId||'inspector',organizationId:org,version:(old?.version||0)+1,fields:b.fields,files:old?.files||{},updatedAt:new Date().toISOString()};rows.set(m[1],value);}
    else if(method==='DELETE'){rows.delete(m[1]);value={ok:true};}
    else if(m[3]){assert.equal(m[3],business.id);value={id:'attached'};}
    else if(m[2]&&method==='GET')return route.fulfill({body:blobs.get(m[2]),contentType:'application/octet-stream'});
    else if(m[2]&&method==='POST'){
     if(!shared && m[2]==='primary_cylinder' && !firstPhotoBefore){firstPhotoBefore=true;return route.fulfill({status:408,contentType:'text/html',body:'<html><head><title>408 Request Timeout</title></head><body>408 Request Timeout</body></html>'});}
     const raw=req.postDataBuffer(),boundary=req.headers()['content-type'].match(/boundary=(.*)/)[1],start=raw.indexOf(Buffer.from('filename=')),begin=raw.indexOf(Buffer.from('\r\n\r\n'),start)+4,end=raw.lastIndexOf(Buffer.from('\r\n--'+boundary));const bytes=raw.subarray(begin,end);
     const version=Number(raw.toString('latin1').match(/name="version"\r\n\r\n(\d+)/)[1]);if(version!==old.version){stalePhotoRequests++;console.log('Synthetic stale photo revision rejected:',m[2],version,old.version);return route.fulfill({status:409,json:{code:'DRAFT_VERSION_CONFLICT',message:'Stale fixture revision'}});}blobs.set(m[2],bytes);value={...old,version:old.version+1,files:{...old.files,[m[2]]:{name:m[2]+'.jpg',checksum:createHash('sha256').update(bytes).digest('hex')}}};rows.set(m[1],value);photoWrites.set(m[2],(photoWrites.get(m[2])||0)+1);
     if(!shared && m[2]==='primary_cylinder' && !firstPhotoAfter){firstPhotoAfter=true;return route.fulfill({status:408,contentType:'text/html',body:'<html><head><title>408 Request Timeout</title></head><body>408 Request Timeout</body></html>'});}
    }else value=old;
   }
   if((path==='/vehicles'&&method==='POST')||(path==='/inspections'&&method==='POST')||path.endsWith('/data'))legacyWrites++;
   if(path==='/inspections/draft-save'){
    const b=req.postDataJSON();saves++;assert.equal(b.draftKey,key);assert.equal(b.draftVersion,rows.get(key).version);assert.equal(b.vehicle.vin,'VIN-CORRECTED');assert.equal(b.cylinder.serialNumber,'33324');
    if(linked)assert.equal(b.inspectionId,legacy);
    assert(rows.get(key).files.primary_cylinder,'business save must start with original photo already staged');
    if(!linked && saves===1)return route.fulfill({status:502,contentType:'text/html',body:'<html><head><title>502 Bad Gateway</title></head><body>502 Bad Gateway</body></html>'});
    if(!business){
     businessCreates++;
     business={id:linked?legacy:key,organizationId:org,createdById:shared?'original-inspector':'inspector',status:'draft',certificateNumber:'777',vehicleId:'stable-vehicle',lat:51.1,lng:71.4,address:'Астана, улица Тест 1',vehicle:{id:'stable-vehicle',...b.vehicle,owners:[b.owner],cylinders:[b.cylinder]},photos:[]};
    }
    if(linked && saves===1)return route.fulfill({status:502,contentType:'text/html',body:'<html><head><title>502 Bad Gateway</title></head><body>502 Bad Gateway</body></html>'});value=business;
   }
   if(path===`/inspections/${legacy}`||path===`/inspections/${key}`)value=business||{id:legacy,vehicleId:'stable-vehicle',certificateNumber:'777',status:'draft',lat:51.1,lng:71.4,address:'Астана, улица Тест 1'};
   if(path.endsWith('/readiness'))value={ready:true,missing:[]};
   if(path.endsWith('/status')&&method==='PATCH'){
    const next=req.postDataJSON().status;
    assert.equal(next,['submitted','quality_approved','approved'][submitted++]);
    business.status=next;
    if(next==='approved')business.certificate={number:'777',issuedAt:'2026-12-14T07:00:00.000Z'};
    // Each state transition is applied before losing its response. The client
    // must verify by reading the same record, not issue another status write.
    return route.fulfill({status:502,contentType:'text/html',body:'<html><head><title>502 Bad Gateway</title></head><body>502 Bad Gateway</body></html>'});
   }
   if(path.endsWith('/quality-review/claim')){business.qualityReviewerId='inspector';business.qualityDocumentUploadedAt=new Date().toISOString();business.photos=[{id:'certificate-scan',type:'certificate_document'}];value=business;}
   await route.fulfill({status,json:value});
  });
  const page=await context.newPage();await page.goto(origin+'/not-found.html');await require('./seed_active_recovery.cjs')(page);
  const original=Buffer.from(await page.evaluate(()=>{const c=document.createElement('canvas');c.width=1000;c.height=700;const x=c.getContext('2d');x.fillStyle='#fafada';x.fillRect(0,0,1000,700);for(let y=20;y<680;y+=30){x.fillStyle='#222';x.fillRect(20,y,960,5);}return c.toDataURL('image/jpeg').split(',')[1]}),'base64');
  const fields={localDraftId:key,screen:23,organizationId:org,ownerName:'SAVED OWNER',ownerAddress:'SAVED ADDRESS',inspectionCertificateNumber:'777',inspectionIssuedAt:'2026-12-04T00:00:00.000',vehiclePlate:'777AAA01',vehicleVin:'VIN-CORRECTED',vehicleMakeModel:'Toyota Camry',cylinderNumber:'33324',cylinderShape:'Тороидальный',cylinderVolume:'54',cylinderMaker:'FACTORY',cylinderFuel:'СНГ',cylinderProductionDate:'2021-01-01',reducerName:'REDUCER',controlUnitName:'ECU',cylinderPhotoName:'tag.jpg',vehiclePhotoName:'car.jpg',techPassportPhotoName:'passport.jpg',packageDocumentNames:Object.fromEntries(types.slice(3).map(t=>[t,t+'.jpg'])),inspectionPosition:{latitude:51.1,longitude:71.4,timestamp:Date.now(),accuracy:5,altitude:0,altitude_accuracy:0,heading:0,heading_accuracy:0,speed:0,speed_accuracy:0},inspectionAddress:'Астана, улица Тест 1',...(linked?{draftInspectionId:legacy,draftVehicleId:'stable-vehicle'}:{})};
  if(shared){
   for(const type of types)blobs.set(type,original);
   rows.set(key,{id:key,userId:'original-inspector',organizationId:org,version:1,fields,files:Object.fromEntries(types.map(type=>[type,{name:type+'.jpg',checksum:createHash('sha256').update(original).digest('hex')}])),updatedAt:new Date().toISOString()});
  }
  await page.evaluate(async arg=>window.ersiInspectionRecovery.save('inspector',JSON.stringify(arg.fields),arg.types.map(type=>({type,bytes:new Uint8Array(arg.bytes),version:1}))),{fields,types,bytes:[...original]});
  await page.goto(origin+'/');await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());
  async function finish(){await page.getByText('ЗАВЕРШИТЬ ЗАПОЛНЕНИЕ',{exact:true}).click();await page.getByText('Отправить в отдел качества',{exact:true}).click();}
  await finish();
  // The current editor resumes its own pending submission on reconnect.
  // A second click would be a different workflow and can race with success.
  await page.getByText(/^Инспекция отправлена в отдел качества$/i).first().waitFor({timeout:55000});
  await page.waitForTimeout(700);assert.equal(rows.has(key),false);assert.equal(lateReleases,0,'acknowledged deletion must not issue another release');
  console.log('PASS successful draft DELETE does not POST another release');
  assert.equal(saves,2);if(!shared){assert.equal(firstPhotoBefore,true);assert.equal(firstPhotoAfter,true);assert.equal(photoWrites.get('primary_cylinder'),1);assert.equal(photoWrites.size,types.length);for(const count of photoWrites.values())assert.equal(count,1);}assert.equal(businessCreates,1);assert.equal(submitted,1);assert.equal(legacyWrites,0);assert.equal(business.id,linked?legacy:key);assert(gps<=2);
  for(const type of types)assert.deepEqual(blobs.get(type),original);
  console.log(`PASS ${linked?'HTTP502 after business commit':'HTTP502 before business commit'}: exact existing photos, same identity, one quality submission, no vehicle creation calls; shared=${shared}`);if(!shared){assert.equal(stalePhotoRequests,process.env.PHOTO_408_CANDIDATE==='1'?0:1);console.log('PASS first photo HTTP408 before and after commit: one storage write per slot, exact original bytes, stale HTTP retry requests='+stalePhotoRequests);}
  if(shared){assert.equal(business.createdById,'original-inspector');console.log('PASS a colleague resumes the original author draft, preserves all eight original files and submits the same business record after a lost response');await context.close();continue;}
  async function choose(label){await page.getByRole('button',{name:/^Режим работы/}).click();await page.getByRole('menuitem',{name:label,exact:true}).click();}
  async function statusIs(wanted){for(let n=0;n<150&&business.status!==wanted;n++)await page.waitForTimeout(100);assert.equal(business.status,wanted);}
  await page.getByText('ГЛАВНАЯ',{exact:true}).last().click();await choose('ОТДЕЛ КАЧЕСТВА');await page.getByText('ДОСТУПНЫ ДЛЯ ПРОВЕРКИ',{exact:true}).waitFor();
  await page.getByRole('button',{name:/^СВИДЕТЕЛЬСТВО 777/}).first().click();
  await page.getByRole('checkbox',{name:/ПОДТВЕРЖДАЮ/}).click();await page.waitForFunction(()=>document.querySelector('[role=checkbox]')?.getAttribute('aria-checked')==='true');
  const quality=page.getByRole('button',{name:'ПЕРЕДАТЬ РУКОВОДИТЕЛЮ НА УТВЕРЖДЕНИЕ',exact:true});
  await quality.click();await statusIs('quality_approved');await quality.waitFor({state:'detached'});
  await page.getByText('ГЛАВНАЯ',{exact:true}).last().click();await choose('РУКОВОДИТЕЛЬ');
  await page.getByText('ОЖИДАЮТ УТВЕРЖДЕНИЯ РУКОВОДИТЕЛЯ',{exact:true}).waitFor();await page.getByRole('button',{name:/^СВИДЕТЕЛЬСТВО 777/}).first().click();
  const approve=page.getByRole('button',{name:'УТВЕРДИТЬ И ОТПРАВИТЬ В РЕЕСТР',exact:true});
  await approve.click();await statusIs('approved');await approve.waitFor({state:'detached'});
  await page.getByText('ГЛАВНАЯ',{exact:true}).last().click();await choose('ИНСПЕКТОР');await page.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).click();
  const blank=page.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true});await blank.waitFor();assert.equal(await blank.inputValue(),'');await page.waitForFunction(async()=>{const m=JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1'));return m&&!!await window.ersiInspectionRecovery.read('inspector',m.draftId)});const fresh=await page.evaluate(async()=>{const m=JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1'));return {id:m.draftId,...JSON.parse((await window.ersiInspectionRecovery.read('inspector',m.draftId)).fields)}});assert.notEqual(fresh.id,key);assert.equal(fresh.ownerName,'');assert.equal(fresh.draftInspectionId,null);assert.equal(submitted,3);
  console.log('PASS HTTP502 after each state commit: the same three-role account creates, confirms quality, approves into registry, then starts a fresh inspection');
  await context.close();
 }}finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
