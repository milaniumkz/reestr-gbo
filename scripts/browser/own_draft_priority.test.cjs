// Synthetic API state shared across isolated browser contexts (devices).
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const legacy='33333333-3333-4333-8333-333333333333';
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map();let submissions=0;
async function device(owner){const c=await browser.newContext();await c.addInitScript(owner=>{for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route('**/api/v1/**',async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status')value={required:true,verified:true};
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:owner,role:'inspector',user:{id:owner}}]}]};
 if(path.includes('/certificate-number/')&&path.endsWith('/availability'))value={available:false,resumable:true,inspectionId:legacy};
 if(path===`/inspections/${legacy}`)value={id:legacy,organizationId:org,createdById:owner,status:'draft',certificateNumber:'777',vehicleId:'stable-vehicle',lat:43.2,lng:76.9,address:'Астана, улица Тест 1',vehicle:{id:'stable-vehicle',vin:'SAVED-VIN',plateNumber:'777AAA01',make:'Toyota',model:'Camry',owners:[{fullName:'Old owner',address:'Old address'}],cylinders:[{serialNumber:'33324',manufacturer:'Factory',shape:'Тороидальный',volumeLiters:54,fuelType:'СНГ',producedAt:'2021-01-01',reducerName:'Reducer',controlUnitName:'ECU'}]},photos:[{id:'server-work',type:'gas_work_record',objectKey:'synthetic/server-work.jpg'}]};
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
 const a=await device('inspector-a'),p=await a.newPage();p.on('pageerror',e=>console.error('PAGEERROR',e.message));await p.goto(origin+'/not-found.html');
 const original=Buffer.from(await p.evaluate(()=>{const c=document.createElement('canvas');c.width=1200;c.height=800;const x=c.getContext('2d');x.fillStyle='#eeeece';x.fillRect(0,0,1200,800);x.fillStyle='#303030';for(let y=30;y<750;y+=35)x.fillRect(30,y,900,5);return c.toDataURL('image/jpeg',.95).split(',')[1]}),'base64');
 await require('./seed_active_recovery.cjs')(p);
 await p.evaluate(async arg=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify({localDraftId:arg.id,screen:15,organizationId:arg.org,ownerName:'FIRST DRAFT',ownerAddress:'NEWER PRIVATE ADDRESS',inspectionPosition:{latitude:43.2,longitude:76.9,timestamp:Date.now(),accuracy:5,altitude:0,altitude_accuracy:0,heading:0,heading_accuracy:0,speed:0,speed_accuracy:0},inspectionAddress:'Астана, улица Тест 1',inspectionCertificateNumber:'777',techPassportPhotoName:'original.jpg'}),[{type:'primary_tech',bytes:new Uint8Array(arg.bytes),version:1}]),{id:first,org,bytes:Array.from(original)});
 await p.goto(origin+'/');await ready(p);
 await until(()=>rows.get(first)?.files.primary_tech!=null);assert.deepEqual(blobs.get(first+'/primary_tech'),original);console.log('PASS partial form and original photo synchronize to the private server draft');
 await p.getByRole('button',{name:'ПРОДОЛЖИТЬ',exact:true}).click();
 await p.getByRole('textbox',{name:'VIN',exact:true}).waitFor();
 await until(()=>rows.get(first)?.fields.draftInspectionId===legacy);
 const saved=rows.get(first).fields;
 assert.equal(saved.localDraftId,first);assert.equal(saved.draftVehicleId,'stable-vehicle');assert.equal(saved.vehicleVin,'SAVED-VIN');
 assert.equal(saved.ownerName,'FIRST DRAFT');assert.equal(saved.ownerAddress,'NEWER PRIVATE ADDRESS');
 assert.equal(saved.packageDocumentUploaded.gas_work_record,true);
 assert.deepEqual(blobs.get(first+'/primary_tech'),original);assert.equal(submissions,0);
 console.log('PASS an owned draft number before VIN entry adopts the same record, fills missing vehicle data and preserves newer fields and original photos');
 const second=await device('inspector-a'),q=await second.newPage();await q.goto(origin+'/');await ready(q);await q.getByText('777AAA01',{exact:false}).first().click();
 await q.getByRole('textbox',{name:'VIN',exact:true}).waitFor();
 console.log('PASS another device resumes the linked draft with already stored inspection documents');
}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
