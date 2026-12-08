// Synthetic API state shared across isolated browser contexts (devices).
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
const origin=process.env.INSPECTION_TEST_ORIGIN||'http://127.0.0.1:8797';
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map();let submissions=0,releases=0;
async function device(owner){const c=await browser.newContext();await c.addInitScript(owner=>{for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route('**/api/v1/**',async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status')value={required:true,verified:true};
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:owner,role:'inspector',user:{id:owner}}]}]};
 if(path==='/inspection-drafts')value={items:[...rows.values()].filter(x=>x.userId===owner).map(x=>({...x}))};
 const leaseAction=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
 if(leaseAction){if(leaseAction[2]==='release'){releases++;value={ok:true};}else value=rows.get(leaseAction[1]);}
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
 const types=['primary_cylinder','primary_vehicle','primary_tech','applicant_application','gas_work_record','cylinder_work_record','gas_inspection_report','cylinder_inspection_report'];
 const fields={localDraftId:first,screen:23,organizationId:org,ownerName:'SAVED OWNER',ownerAddress:'SAVED ADDRESS',inspectionCertificateNumber:'777',vehiclePlate:'777AAA01',vehicleVin:'',vehicleMakeModel:'SAVED MODEL',vehicleYear:'2020',cylinderNumber:'TEST-1',cylinderShape:'Цилиндрический',cylinderVolume:'80',cylinderMaker:'SAVED FACTORY',cylinderFuel:'СНГ',cylinderProductionDate:'2020-01-01',reducerName:'SAVED REDUCER',controlUnitName:'SAVED ECU',cylinderPhotoName:'tag.jpg',vehiclePhotoName:'vehicle.jpg',techPassportPhotoName:'passport.jpg',packageDocumentNames:Object.fromEntries(types.slice(3).map(t=>[t,t+'.jpg']))};
 await p.evaluate(async arg=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify(arg.fields),arg.types.map(type=>({type,bytes:new Uint8Array(arg.bytes),version:1}))),{fields,types,bytes:Array.from(original)});
 await p.goto(origin+'/');await ready(p);
 await until(()=>Object.keys(rows.get(first)?.files||{}).length===types.length);
 await p.getByText('ЗАВЕРШИТЬ ЗАПОЛНЕНИЕ',{exact:true}).scrollIntoViewIfNeeded();await p.getByText('ЗАВЕРШИТЬ ЗАПОЛНЕНИЕ',{exact:true}).click();await p.getByText('Отправить в отдел качества',{exact:true}).click();
 await p.getByRole('textbox',{name:'VIN',exact:true}).waitFor();
 await until(()=>rows.get(first)?.fields.screen===16&&rows.get(first)?.fields.correctionReturnStep===23);
 console.log('PASS error opens the affected field and saves its return checkpoint');
 // Hand over only after the first editor drains its final save and releases.
 // Concurrent editor conflicts are tested separately in server_drafts.
 await p.getByText('ПРОФИЛЬ',{exact:true}).last().click();await until(()=>releases===1);
 const correctionDevice=await device('inspector-a'),fix=await correctionDevice.newPage();await fix.goto(origin+'/');await ready(fix);await fix.getByText('777AAA01',{exact:false}).first().click();await fix.getByRole('textbox',{name:'VIN',exact:true}).waitFor();console.log('PASS another device resumes the error field with its saved return destination');
 await fix.getByRole('textbox',{name:'VIN',exact:true}).click();
 // Flutter activates its semantics editing handlers on a subsequent frame.
 await fix.waitForFunction(() => document.activeElement?.getAttribute('aria-label')?.split('\n')[0] === 'VIN');
 await fix.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
 await fix.keyboard.type('VIN12345678901234',{delay:20});
 await fix.keyboard.press('Tab');
 // Use the real focused editing path; changing an unfocused accessibility
 // input value does not reliably activate Flutter text editing. Confirm its save.
 await until(()=>rows.get(first)?.fields.screen===16&&rows.get(first)?.fields.vehicleVin==='VIN12345678901234');
 await fix.getByRole('button',{name:'ПРОДОЛЖИТЬ',exact:true}).click();
 await fix.getByText('ЗАВЕРШИТЬ ЗАПОЛНЕНИЕ',{exact:true}).waitFor();
 await until(()=>rows.get(first)?.fields.screen===23&&rows.get(first)?.fields.vehicleVin==='VIN12345678901234');
 for(const[k,v]of Object.entries(fields))if(!['screen','vehicleVin'].includes(k))assert.deepEqual(rows.get(first).fields[k],v,k);
 for(const type of types)assert.deepEqual(blobs.get(first+'/'+type),original,type);
 assert.equal(submissions,0);console.log('PASS one correction returns to review with every other field and original photo unchanged');
 await fix.getByText('ЗАВЕРШИТЬ ЗАПОЛНЕНИЕ',{exact:true}).click();await fix.getByText('Сохранить в черновики',{exact:true}).click();await fix.getByText('МОИ ИНСПЕКЦИИ',{exact:true}).first().waitFor();await until(()=>releases>=2);
 const second=await device('inspector-a'),q=await second.newPage();await q.goto(origin+'/');await ready(q);await q.getByText('777AAA01',{exact:false}).first().click();await q.getByText('ЗАВЕРШИТЬ ЗАПОЛНЕНИЕ',{exact:true}).waitFor();
 console.log('PASS another device resumes the corrected inspection at review without re-entry');
}catch(e){for(const c of browser.contexts())for(const page of c.pages())console.error('BODY',await page.locator('body').innerText());console.error('LATEST_CHECKPOINT',JSON.stringify(rows.get(first)?.fields));throw e;}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
