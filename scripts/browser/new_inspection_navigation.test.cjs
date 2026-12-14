// Synthetic API state shared across isolated browser contexts (devices).
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map();let submissions=0,holdPreviousRelease=false,releaseSeen=false,finishRelease;
const releaseBarrier=new Promise(resolve=>{finishRelease=resolve;});
async function device(owner){const c=await browser.newContext();await c.addInitScript(owner=>{for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route('**/api/v1/**',async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status')value={required:true,verified:true};
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:owner,role:'inspector',user:{id:owner}}]}]};
 if(path==='/inspection-drafts')value={items:[...rows.values()].filter(x=>x.userId===owner).map(x=>({...x}))};
 const leaseAction=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
 if(leaseAction){
  if(leaseAction[1]===first&&leaseAction[2]==='release'&&holdPreviousRelease){
   releaseSeen=true;await releaseBarrier;
  }
  value=leaseAction[2]==='release'?{ok:true}:rows.get(leaseAction[1]);
 }
 const m=path.match(/^\/inspection-drafts\/([^/]+)(?:\/files\/([^/]+))?$/);
 if(m){const id=m[1],type=m[2],old=rows.get(id);
  if(method==='PUT'){const body=r.postDataJSON();if((old&&old.userId!==owner)||(old?.version||0)!==body.version){status=409;value={message:'Changed on another device'};}else{value={id,userId:owner,organizationId:org,version:(old?.version||0)+1,fields:body.fields,files:old?.files||{},updatedAt:new Date().toISOString()};rows.set(id,value);}}
  else if(!old||old.userId!==owner){status=404;value={message:'Not found'};}
  else if(type&&method==='GET'){return route.fulfill({status:200,contentType:'application/octet-stream',body:blobs.get(id+'/'+type)});}
  else if(type&&method==='POST'){
   const raw=r.postDataBuffer(),boundary=r.headers()['content-type'].match(/boundary=(.*)/)[1];
   const start=raw.indexOf(Buffer.from('filename=')),bodyStart=raw.indexOf(Buffer.from('\r\n\r\n'),start)+4,end=raw.lastIndexOf(Buffer.from('\r\n--'+boundary));const bytes=raw.subarray(bodyStart,end);
   const version=Number(raw.toString('latin1').match(/name="version"\r\n\r\n(\d+)/)[1]);if(version!==old.version){status=409;value={message:'Changed'};}else{blobs.set(id+'/'+type,Buffer.from(bytes));value={...old,version:old.version+1,files:{...old.files,[type]:{name:'original.jpg',checksum:createHash('sha256').update(bytes).digest('hex')}},updatedAt:new Date().toISOString()};rows.set(id,value);}
  }else value=old;
 }
 if(method==='POST'&&path.startsWith('/inspections')&&!path.includes('photo-moderation'))submissions++;
 return route.fulfill({status,contentType:'application/json',body:JSON.stringify(value)});
 });return c;}
async function ready(page){await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());await page.waitForTimeout(700);}
async function until(fn){for(let n=0;n<150;n++){if(await fn())return;await new Promise(r=>setTimeout(r,100));}throw Error('Timed out waiting for draft synchronization');}
try{
 const c=await device('inspector-a'),p=await c.newPage();await p.goto(origin+'/not-found.html');
 await p.addScriptTag({path:'web/inspection-recovery.js'});
 const fields={localDraftId:first,screen:15,organizationId:org,ownerName:'OLD SAVED OWNER',inspectionCertificateNumber:'777'};
 await p.evaluate(async f=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify(f),[]),fields);
 await p.goto(origin+'/');await ready(p);
 await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();
 assert.equal(await p.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true}).count(),0);
 console.log('PASS saved draft does not automatically open on ordinary site entry');
 await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).click();
 const input=p.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true});await input.waitFor();assert.equal(await input.inputValue(),'');
 const active=await p.evaluate(()=>JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1')));assert.notEqual(active.draftId,first);
 await until(async()=>!!await p.evaluate(id=>window.ersiInspectionRecovery.read('inspector-a',id),active.draftId));
 // A late save of the older draft must not change the selected form on reload.
 await p.evaluate(async f=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify(f),[]),fields);
 await p.reload();await ready(p);await input.waitFor();assert.equal(await input.inputValue(),'');
 assert.equal((await p.evaluate(()=>JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1')))).draftId,active.draftId);
 console.log('PASS new form stays blank and reload restores its own ID despite late old-draft save');
 await p.getByText('ГЛАВНАЯ',{exact:true}).last().click();
 await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();
 assert.equal(await p.evaluate(()=>sessionStorage.getItem('ersi.active-inspection.v1')),null);
 await p.reload();await ready(p);await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();
 await p.getByText('OLD SAVED OWNER',{exact:false}).first().click();await input.waitFor();await input.click();await until(async()=>await input.inputValue()==='OLD SAVED OWNER');
 await p.reload();await ready(p);await input.waitFor();await input.click();await until(async()=>await input.inputValue()==='OLD SAVED OWNER');assert.equal(submissions,0);
 console.log('PASS leaving form opens home; explicit old-draft selection and active reload preserve its data');
 // Hold only the previous editor's release so the new form must not wait for
 // the server even when its own checkpoint has to queue behind that release.
 holdPreviousRelease=true;
 await p.getByText('ГЛАВНАЯ',{exact:true}).last().click();
 await until(()=>releaseSeen);
 await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).click();
 await input.waitFor({timeout:5000});
 assert.equal(await input.inputValue(),'');
 // Match the mobile flow: tap the field to activate Flutter's text bridge,
 // then type via the browser keyboard rather than changing an inactive input.
 // Playwright is using Flutter's accessibility INPUT. A DOM focus event
 // precedes the asynchronous TextInput activation of that proxy. Wait for
 // the engine to apply its initial editing value to the focused proxy before
 // sending keys, equivalent to waiting for the keyboard to be ready.
 await p.evaluate(()=>{
  const proto=HTMLInputElement.prototype,original=Object.getOwnPropertyDescriptor(proto,'value');
  window.ersiEditingReady=null;
  window.ersiStopEditingProbe=()=>{
   Object.defineProperty(proto,'value',original);
   delete window.ersiEditingReady;delete window.ersiStopEditingProbe;
  };
  Object.defineProperty(proto,'value',{...original,set(v){
   original.set.call(this,v);
   if(this===document.activeElement&&this.getAttribute('data-semantics-role')==='text-field')window.ersiEditingReady=this;
  }});
 });
 try{
  await input.click();
  await p.waitForFunction(()=>window.ersiEditingReady&&window.ersiEditingReady===document.activeElement,{},{timeout:5000});
 }finally{await p.evaluate(()=>window.ersiStopEditingProbe());}
 // Flutter may append the hint to aria-label while an empty field is
 // focused. Keep the active DOM target instead of re-focusing a role locator.
 const focused=p.locator('input[data-semantics-role="text-field"]:focus');
 assert.match(await focused.getAttribute('aria-label'),/^ФИО \/ НАИМЕНОВАНИЕ/);
 await p.keyboard.type('NEW OFFLINE OWNER',{delay:35});
 assert.equal(await focused.inputValue(),'NEW OFFLINE OWNER','visible keyboard input must retain every character');
 const newId=(await p.evaluate(()=>JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1')))).draftId;
 assert.notEqual(newId,first);
 assert.notEqual(newId,active.draftId);
 async function savedText(expected){
  const local=()=>p.evaluate(async id=>{
   const saved=await window.ersiInspectionRecovery.read('inspector-a',id);
   return saved?{ownerName:JSON.parse(saved.fields).ownerName,step:JSON.parse(saved.fields).screen}:null;
  },newId);
  try{await until(async()=>{const snap=await local();return snap?.ownerName===expected&&snap.step===15;});}
  catch(error){
   console.error('NEW_FORM_DIAG',JSON.stringify({visible:await focused.inputValue(),active:await p.evaluate(()=>document.activeElement?.tagName),snapshot:await local(),expected,receivedRelease:releaseSeen}));
   throw error;
  }
 }
 await savedText('NEW OFFLINE OWNER');
 assert.equal(rows.has(newId),false,'previous release is still unanswered');
 // Cover a paste/replace event on the active field as well as typed input.
 await focused.fill('NEW PASTED OWNER');
 assert.equal(await focused.inputValue(),'NEW PASTED OWNER');
 await savedText('NEW PASTED OWNER');
 assert.equal(rows.has(newId),false,'both edits must persist while offline from the server');
 finishRelease();
 await until(()=>rows.get(newId)?.fields.ownerName==='NEW PASTED OWNER');
 assert.equal(rows.get(first).fields.ownerName,'OLD SAVED OWNER');
 assert.equal(submissions,0);
 assert.equal(await focused.inputValue(),'NEW PASTED OWNER');
 console.log('PASS a stalled old release does not block entry, typed input, paste, or local persistence in the new form');
}finally{finishRelease();await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
