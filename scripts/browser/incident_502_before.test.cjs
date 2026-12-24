// Synthetic API state shared across isolated browser contexts (devices).
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map();let submissions=0, attempts=0;
async function device(owner){const c=await browser.newContext();await c.addInitScript(owner=>{for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route('**/api/v1/**',async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status')value={required:true,verified:true};
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:owner,role:'inspector',user:{id:owner}}]}]};
 if(path==='/inspection-drafts')value={items:[...rows.values()].filter(x=>x.userId===owner).map(x=>({...x}))};
 const leaseAction=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
 if(leaseAction)value=leaseAction[2]==='release'?{ok:true}:rows.get(leaseAction[1]);
 const m=path.match(/^\/inspection-drafts\/([^/]+)(?:\/files\/([^/]+))?$/);
 if(m){const id=m[1],type=m[2],old=rows.get(id);
  if(method==='PUT'&&++attempts<=3)return route.fulfill({status:502,contentType:'text/html',body:'<html><head><title>502 Bad Gateway</title></head><body>502 Bad Gateway</body></html>'});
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
 const a=await device('inspector-a'),p=await a.newPage();await p.goto(origin+'/not-found.html');
 await require('./seed_active_recovery.cjs')(p);
 await p.evaluate(async arg=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify({localDraftId:arg.id,screen:15,organizationId:arg.org,ownerName:'PRESERVED OWNER',inspectionCertificateNumber:'777'}),[]),{id:first,org});
 await p.goto(origin+'/');await ready(p);
 let navigations=0;p.on('framenavigated',f=>{if(f===p.mainFrame())navigations++});
 const message='Черновик сохранён на телефоне. Пока не удалось сохранить его на сервере.';
 await until(()=>rows.get(first)?.fields.ownerName==='PRESERVED OWNER');
 assert(attempts>=4);assert.equal(submissions,0);
 assert.equal(await p.getByText(message,{exact:false}).count(),0);
 assert.equal(await p.getByText('НЕ УДАЛОСЬ ВЫПОЛНИТЬ ДЕЙСТВИЕ',{exact:true}).count(),0);
 const input=p.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true});await input.click();await input.fill('PRESERVED OWNER UPDATED');await p.keyboard.press('Tab');
 await until(()=>rows.get(first)?.fields.ownerName==='PRESERVED OWNER UPDATED');
 await until(async()=>await p.getByText(message,{exact:false}).count()===0);
 assert.equal(navigations,0);
 assert.equal(rows.size,1);assert.equal(submissions,0);
 console.log('PASS Nginx HTML 502 before commit retries in the background without input, alerts, reload or home redirect; one draft retains the fields');
}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
