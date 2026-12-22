// Synthetic API state shared across isolated browser contexts (devices).
const ios=process.env.TEST_IOS_ADDRESS==='1';
const {chromium,webkit,devices}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const outage=process.env.TEST_ADDRESS_OUTAGE==='1';
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=ios?await webkit.launch():await chromium.launch({executablePath:'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map();let submissions=0,addressResolves=0;
async function device(owner,grant=false){const c=await browser.newContext(ios?{...devices['iPhone 13'],serviceWorkers:'block'}:grant?{permissions:['geolocation'],geolocation:{latitude:43.2,longitude:76.9}}:{});await c.addInitScript(owner=>{window.__gpsCalls=0;Object.defineProperty(navigator.geolocation,'getCurrentPosition',{value:(success)=>{window.__gpsCalls++;setTimeout(()=>success({coords:{latitude:43.2,longitude:76.9,accuracy:5,altitude:0,altitudeAccuracy:0,heading:0,speed:0},timestamp:Date.now()}),10)}});for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route('**/api/v1/**',async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status')value={required:true,verified:true};
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:owner,role:'inspector',user:{id:owner}}]}]};
 if(path.includes('/certificate-number/')&&path.endsWith('/availability'))value={available:true};
 if(path==='/inspections/location/resolve'){addressResolves++;if(outage)return route.fulfill({status:400,json:{message:'Адрес инспекции не определился'}});value={address:'Астана, улица Тест 1'};}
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
 if(method==='POST'&&path==='/inspections')submissions++;
 return route.fulfill({status,contentType:'application/json',body:JSON.stringify(value)});
 });return c;}
async function ready(page){await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());await page.waitForTimeout(700);}
async function until(fn){for(let n=0;n<150;n++){if(await fn())return;await new Promise(r=>setTimeout(r,100));}throw Error('Timed out waiting for draft synchronization');}
try{
 const a=await device('inspector-a'),p=await a.newPage();await p.goto(origin+'/');await ready(p);
 const start=p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true});
 if(ios)await start.evaluate(e=>e.click());else await start.click();
 await p.getByRole('textbox',{name:'НОМЕР СВИДЕТЕЛЬСТВА',exact:true}).fill('777');
 await p.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true}).fill('GPS OWNER');
 if(ios){
   const field=p.getByRole('textbox',{name:'АДРЕС ВЛАДЕЛЬЦА ТРАНСПОРТА',exact:true});
   await p.waitForTimeout(1000);
   const tap=async x=>{
     const box=await field.boundingBox();
     await p.touchscreen.tap(x,box.y+box.height/2);
   };
   await tap(195);
   await p.waitForTimeout(400);
   await p.keyboard.insertText('АБАЙ 12');
   await until(()=>[...rows.values()].some(r=>r.fields.ownerAddress==='АБАЙ 12'));
   let previous;
   p.once('dialog',async d=>{previous=d.defaultValue();await d.accept('Алматы 14')});
   await tap(347);
   await until(()=>[...rows.values()].some(r=>r.fields.ownerAddress==='АЛМАТЫ 14'));
   assert.equal(previous,'АБАЙ 12');
   assert.equal(rows.size,1);
   console.log('PASS WebKit address entry and editing');
   return;
 }
 await until(()=>[...rows.values()].some(r=>outage?r.fields.inspectionPosition?.latitude===43.2:r.fields.inspectionAddress==='Астана, улица Тест 1'));
 assert.equal(await p.evaluate(()=>window.__gpsCalls),1);assert.equal(addressResolves,1);
 assert.equal(await p.getByText('Адрес места инспекции',{exact:true}).count(),0);
 await p.getByRole('button',{name:'ПРОДОЛЖИТЬ',exact:true}).click();
 await p.getByRole('textbox',{name:'VIN',exact:true}).waitFor({timeout:10000}).catch(async e=>{console.error('SCREEN',await p.locator('flt-semantics').allTextContents());throw e});
 await until(()=>[...rows.values()].some(r=>r.fields.screen===16));
 assert.equal(await p.evaluate(()=>window.__gpsCalls),1);assert.equal(addressResolves,1);
 if(outage){
   assert.ok([...rows.values()].every(r=>!r.fields.inspectionAddress));
   console.log('PASS coordinates persisted and vehicle step reached on HTTP 400');
   return;
 }
 console.log('PASS a new inspection requests GPS once in the background, saves address and advances without a confirmation dialog');
 const second=await device('inspector-a'),q=await second.newPage();await q.goto(origin+'/');await ready(q);await q.getByText('GPS OWNER',{exact:false}).first().click();
 await q.getByRole('textbox',{name:'VIN',exact:true}).waitFor();
 assert.equal(await q.evaluate(()=>window.__gpsCalls),0);assert.equal(addressResolves,1);assert.equal(submissions,0);
 const stored=[...rows.values()].find(r=>r.fields.ownerName==='GPS OWNER');
 assert.equal(stored.fields.inspectionPosition.latitude,43.2);assert.equal(stored.fields.inspectionPosition.longitude,76.9);
 console.log('PASS another device restores the draft location and address without another GPS request or confirmation');
 await a.close();await second.close();
 delete stored.fields.inspectionPosition;delete stored.fields.inspectionAddress;stored.version++;
 const legacy=await device('inspector-a',true),z=await legacy.newPage();await z.goto(origin+'/');await ready(z);await z.getByText('GPS OWNER',{exact:false}).first().click();await z.getByRole('textbox',{name:'VIN',exact:true}).waitFor();
 await until(()=>rows.get(stored.id)?.fields.inspectionPosition?.latitude===43.2);
 assert.equal(await z.evaluate(()=>window.__gpsCalls),1);assert.equal(addressResolves,2);
 assert.equal(await z.getByText('Адрес места инспекции',{exact:true}).count(),0);
 console.log('PASS a legacy draft without saved coordinates refreshes silently with an already granted browser permission');

}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
