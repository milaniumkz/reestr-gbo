const {chromium}=require('playwright'),assert=require('node:assert/strict');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222',id='11111111-1111-4111-8111-111111111111';
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});
 try {for(const refusedStatus of [403,409]){
  const ctx=await browser.newContext({viewport:{width:430,height:1500}});
  await ctx.addInitScript(()=>{for(const[k,v]of Object.entries({accessToken:'a',refreshToken:'r',lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));});
  let writes=0,uploads=0,submissions=0,remote=null,firstBody=null;
  await ctx.route('**/api/v1/**',async route=>{
   const req=route.request(),path=new URL(req.url()).pathname.replace('/api/v1',''),method=req.method();let value={items:[]},status=200;
   if(path==='/auth/refresh')value={accessToken:'a',refreshToken:'r',user:{sub:'inspector',phone:'test',roles:['inspection_org']}};
   if(path==='/auth/identity/status')value={required:true,verified:true};
   if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:'inspector',role:'inspector',user:{id:'inspector'}}]}]};
   if(path===`/inspection-drafts/${id}`&&method==='PUT'){
    writes++;
    firstBody??=req.postDataJSON();
    if(refusedStatus===409&&!remote)remote={id,userId:'inspector',organizationId:org,version:5,fields:{...req.postDataJSON().fields,ownerName:'DIFFERENT SERVER VERSION'},files:{}};
    status=refusedStatus;value={message:refusedStatus===403?'Нет доступа к инспекционному органу':'Черновик изменён на другом устройстве'};
   }
   if(path===`/inspection-drafts/${id}`&&method==='GET'){status=remote?200:404;value=remote??{message:'Missing'};}
   if(path.includes('/files/')&&method==='POST')uploads++;
   if(method==='POST'&&path.startsWith('/inspections')&&!path.includes('photo-moderation'))submissions++;
   await route.fulfill({status,json:value});
  });
  const page=await ctx.newPage();await page.goto(origin+'/not-found.html');await require('./seed_active_recovery.cjs')(page);
  const original=await page.evaluate(()=>{const c=document.createElement('canvas');c.width=120;c.height=100;const x=c.getContext('2d');x.fillStyle='#d6d6ab';x.fillRect(0,0,120,100);return Array.from(atob(c.toDataURL('image/jpeg').split(',')[1]),ch=>ch.charCodeAt(0));});
  const fields={localDraftId:id,screen:15,organizationId:org,ownerName:'LOCAL INITIAL',inspectionCertificateNumber:'777',techPassportPhotoName:'original.jpg'};
  await page.evaluate(async({fields,original})=>window.ersiInspectionRecovery.save('inspector',JSON.stringify(fields),[{type:'primary_tech',bytes:new Uint8Array(original),version:1}]),{fields,original});
  await page.goto(origin+'/');await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(x=>x.click());
  const owner=page.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true});await owner.waitFor();
  await page.waitForFunction(()=>!!window.ersiInspectionRecovery); 
  for(let n=0;n<100&&writes===0;n++)await page.waitForTimeout(100);
  assert.equal(writes,1);
  await page.waitForTimeout(1500);
  const initial=await page.evaluate(async id=>{const x=await window.ersiInspectionRecovery.read('inspector',id);return {fields:JSON.parse(x.fields),photo:[...x.files.find(f=>f.type==='primary_tech').bytes]}},id);
  assert.equal(initial.fields.ownerName,'LOCAL INITIAL');assert.equal(firstBody.fields.ownerName,'LOCAL INITIAL');assert.deepEqual(initial.photo,original);
  await owner.click();await page.keyboard.press('Control+A');await page.keyboard.insertText('LOCAL EDIT AFTER REFUSAL');await page.keyboard.press('Tab');
  await page.waitForFunction(async id=>{const x=await window.ersiInspectionRecovery.read('inspector',id);return x&&JSON.parse(x.fields).ownerName==='LOCAL EDIT AFTER REFUSAL'},id,{timeout:10000});
  await page.waitForTimeout(1800);
  const local=await page.evaluate(async id=>{const x=await window.ersiInspectionRecovery.read('inspector',id);return {fields:JSON.parse(x.fields),photo:[...x.files.find(f=>f.type==='primary_tech').bytes]}},id);
  assert.equal(local.fields.screen,15);assert.equal(local.fields.ownerName,'LOCAL EDIT AFTER REFUSAL');assert.deepEqual(local.photo,original);
  assert.equal(await owner.count(),1,'the actual owner form still exists');
  assert.equal(writes,1,'ordinary edits must not repeat a denied/conflicting write');assert.equal(uploads,0);assert.equal(submissions,0);
  if(remote)assert.equal(remote.fields.ownerName,'DIFFERENT SERVER VERSION');
  console.log(`PASS ${refusedStatus}: real editor remains on step 15; latest form and original bytes preserved locally; one rejected write, no blind overwrite, uploads, or submissions`);
  await ctx.close();
 }}finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
