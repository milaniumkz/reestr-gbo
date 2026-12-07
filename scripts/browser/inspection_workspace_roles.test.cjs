// Synthetic API state shared across isolated browser contexts (devices).
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map();let submissions=0,noticeRequests=0;const checks=[];
async function device(owner){const c=await browser.newContext();await c.addInitScript(owner=>{for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route('**/api/v1/**',async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status'){checks.push(r.headers()['x-inspection-workspace']||null);value={required:r.headers()['x-inspection-workspace']==='inspector',verified:true};}
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:['inspector','quality_control','admin'].map(role=>({id:role,userId:owner,role,user:{id:owner}}))}]};
 if(path==='/inspections'){
  const requested=new URL(r.url()).searchParams.get('status');
  const items=requested==='submitted'?[...Array(6)].map((_,n)=>({id:'old-quality-'+n,status:'submitted',certificateNumber:String(11109+n),organizationId:org,vehicle:{plateNumber:n===5?'OLDQUEUE09':'OLD'+n,vin:'OLDVIN'+n}})):
   requested==='quality_approved'?[{id:'old-manager',status:'quality_approved',certificateNumber:'11777',organizationId:org,vehicle:{plateNumber:'OLDMANAGER',vin:'OLDMANAGERVIN'}}]:
   ['submitted','quality_approved'].map((status,n)=>({id:'queue-'+n,status,certificateNumber:String(900+n),organizationId:org,vehicle:{plateNumber:'QUEUE'+n,vin:'VIN'+n}}));
  value={items,total:items.length};
 }
 if(path==='/notifications'){noticeRequests++;value={items:[{id:'inspection:old-quality-5',title:'Инспекция направлена в отдел качества',body:'11114 · OLDQUEUE09',entity:'inspection',entityId:'old-quality-5',createdAt:new Date().toISOString()}]};}
 if(path==='/inspection-drafts')value={items:[...rows.values()].filter(x=>x.userId===owner).map(x=>({...x}))};
 const leaseAction=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
 if(leaseAction)value=leaseAction[2]==='release'?{ok:true}:rows.get(leaseAction[1]);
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
 const c=await device('inspector-a'),p=await c.newPage();await p.goto(origin+'/not-found.html');await p.addScriptTag({path:'web/inspection-recovery.js'});
 await p.evaluate(async f=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify(f),[]),{localDraftId:first,screen:15,organizationId:org,ownerName:'PRESERVED MIXED ROLE OWNER',inspectionCertificateNumber:'777'});
 await p.goto(origin+'/');await ready(p);
 async function choose(label){await p.getByRole('button',{name:/^Режим работы/}).click();await p.getByRole('menuitem',{name:label,exact:true}).click();await p.waitForTimeout(250);}
 await p.getByText('ДОСТУПНЫ ДЛЯ ПРОВЕРКИ',{exact:true}).waitFor();await p.mouse.move(600,500);await p.mouse.wheel(0,1200);await p.getByText('СВИДЕТЕЛЬСТВО 11114',{exact:false}).waitFor();await p.mouse.wheel(0,-2500);await p.waitForTimeout(200);assert.equal(await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).count(),0);
 await choose('РУКОВОДИТЕЛЬ');await p.getByText('ОЖИДАЮТ УТВЕРЖДЕНИЯ РУКОВОДИТЕЛЯ',{exact:true}).waitFor();await p.getByText('СВИДЕТЕЛЬСТВО 11777',{exact:false}).waitFor();
 await choose('ИНСПЕКТОР');await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();assert.ok(checks.includes('inspector'));
 await p.getByText('PRESERVED MIXED ROLE OWNER',{exact:false}).first().click();const owner=p.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true});await owner.waitFor();await owner.click();await until(async()=>await owner.inputValue()==='PRESERVED MIXED ROLE OWNER');
 await p.getByText('ГЛАВНАЯ',{exact:true}).last().click();await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();
 await choose('ОТДЕЛ КАЧЕСТВА');await p.getByText('ДОСТУПНЫ ДЛЯ ПРОВЕРКИ',{exact:true}).waitFor();
 await choose('ИНСПЕКТОР');await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();
 await p.reload();await ready(p);await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).waitFor();
 assert.ok(checks.filter(x=>x==='inspector').length>=3);
 const saved=await p.evaluate(id=>window.ersiInspectionRecovery.read('inspector-a',id),first);assert.equal(JSON.parse(saved.fields).ownerName,'PRESERVED MIXED ROLE OWNER');assert.equal(submissions,0);
 await choose('ОТДЕЛ КАЧЕСТВА');const noticesBefore=noticeRequests;await p.getByText('УВЕД.',{exact:true}).last().click();await until(()=>noticeRequests>noticesBefore);await p.getByText('ИНСПЕКЦИЯ НАПРАВЛЕНА В ОТДЕЛ КАЧЕСТВА',{exact:false}).waitFor();
 console.log('PASS old quality/manager queues are independent of recent history, every pending item is visible, and opening notifications refreshes their real status');
 console.log('PASS one account switches inspector / quality / manager; video status is checked in inspector mode; queues, draft isolation and selected mode survive switching and reload');
}catch(e){console.error('BODY',await browser.contexts()[0].pages()[0].locator('body').innerText());throw e;}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
