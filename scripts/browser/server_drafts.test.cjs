// Synthetic API state shared across isolated browser contexts (devices).
const {chromium}=require('playwright'),assert=require('node:assert/strict'),{createHash}=require('node:crypto');
let origin;
const org='22222222-2222-4222-8222-222222222222',first='11111111-1111-4111-8111-111111111111';
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});const rows=new Map(),blobs=new Map(),leases=new Map();let submissions=0,exitReleases=0,refreshFailure=null,privateDuringReconnect=0,unverifiedRefreshAuth=0;
// Unload keepalive must use a real socket: browser request interception can
// cancel a paused request when the document is destroyed.
const http=require('node:http'),fs=require('node:fs'),pathTools=require('node:path');
const server=http.createServer(async(req,res)=>{
 try {
  const path=new URL(req.url,'http://fixture').pathname,release=path.match(/^\/api\/v1\/inspection-drafts\/([^/]+)\/release$/);
  if(release){let data='';for await(const part of req)data+=part;const body=JSON.parse(data||'{}'),id=release[1],held=leases.get(id),owner=(req.headers.authorization||'').replace('Bearer a-',''),token=req.headers['x-draft-editor'];
   if(body.leaseExpiresAt){assert.equal(body.leaseExpiresAt,held?.expiry);exitReleases++;}
   if(held?.owner===owner&&held?.token===token&&(!body.leaseExpiresAt||body.leaseExpiresAt===held.expiry))leases.delete(id);
   res.setHeader('Content-Type','application/json');res.end('{"ok":true}');return;
  }
  const file=pathTools.join(process.cwd(),'build/web',path==='/'?'index.html':path);
  if(!fs.existsSync(file)||!fs.statSync(file).isFile()){res.statusCode=404;res.setHeader('Content-Type','text/html');res.end('<html><body></body></html>');return;}
  const ext=pathTools.extname(file);res.setHeader('Content-Type',({'.js':'application/javascript','.wasm':'application/wasm','.html':'text/html','.json':'application/json','.png':'image/png','.woff2':'font/woff2'})[ext]||'application/octet-stream');fs.createReadStream(file).pipe(res);
 }catch(e){console.error(e);res.statusCode=500;res.end();process.exitCode=1;}
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));origin='http://127.0.0.1:'+server.address().port;

async function device(owner){const c=await browser.newContext();await c.addInitScript(owner=>{for(const[k,v]of Object.entries({accessToken:'a-'+owner,refreshToken:'r-'+owner,lastRoleCode:'inspection_org',lastOrganizationBin:'123456789012',diagnosticLocationAsked:true}))localStorage.setItem('flutter.'+k,JSON.stringify(v));localStorage.setItem('ersi-install-dismissed-at',String(Date.now()));},owner);
 await c.route(url=>url.pathname.startsWith('/api/v1/')&&!/^\/api\/v1\/inspection-drafts\/[^/]+\/release$/.test(url.pathname),async route=>{const r=route.request(),path=new URL(r.url()).pathname.replace('/api/v1',''),method=r.method();let value={items:[]},status=200;
 if(owner === 'inspector-a' && refreshFailure !== null) {
  if (path === '/auth/refresh') {
   if(r.headers().authorization)unverifiedRefreshAuth++;
   if(refreshFailure === 'abort') return route.abort('internetdisconnected');
   return route.fulfill({status:refreshFailure,contentType:'application/json',body:'{}'});
  }
  if(path.startsWith('/inspection-drafts') || path==='/organizations') privateDuringReconnect++;
 }
 if(path==='/auth/refresh')value={accessToken:'a-'+owner,refreshToken:'r-'+owner,user:{sub:owner,phone:'+77000000000',roles:['inspection_org']}};
 if(path==='/auth/identity/status')value={required:true,verified:true};
 if(path==='/organizations')value={items:[{id:org,bin:'123456789012',type:'inspection_org',name:'Test IO',status:'active',members:[{id:'m',userId:owner,role:'inspector',user:{id:owner}}]}]};
 if(path==='/inspection-drafts')value={items:[...rows.values()].filter(x=>owner!=='outsider').map(x=>({...x,authorName:x.userId,locked:leases.has(x.id)&&leases.get(x.id).owner!==owner,editorName:leases.get(x.id)?.owner}))};
 const leaseAction=path.match(/^\/inspection-drafts\/([^/]+)\/(claim|heartbeat|release)$/);
 if(leaseAction){const id=leaseAction[1],action=leaseAction[2],token=r.headers()['x-draft-editor'],held=leases.get(id);
  if(owner==='outsider'||!rows.has(id)){status=404;value={message:'Not found'};}
  else if(action==='release'){const expected=r.postDataJSON()?.leaseExpiresAt;if(expected){assert.equal(expected,held?.expiry);exitReleases++;}if(held?.owner===owner&&held?.token===token&&(!expected||expected===held.expiry))leases.delete(id);value={ok:true};}
  else if(held&&(held.owner!==owner||held.token!==token)&&!(action==='claim'&&r.postDataJSON()?.takeoverOwn===true&&held.owner===owner)){status=409;value={code:'DRAFT_IN_USE',message:'Черновик сейчас редактирует '+held.owner};}
  else {leases.set(id,{owner,token,expiry:new Date(Date.now()+300000).toISOString()});value=rows.get(id);}
 }
 const m=path.match(/^\/inspection-drafts\/([^/]+)(?:\/files\/([^/]+))?$/);
 if(m){const id=m[1],type=m[2],old=rows.get(id);
  if(method==='PUT'){const body=r.postDataJSON();if(owner==='outsider'||(old?.version||0)!==body.version){status=409;value={message:'Changed on another device'};}else{value={id,userId:old?.userId||owner,organizationId:org,version:(old?.version||0)+1,fields:body.fields,files:old?.files||{},updatedAt:new Date().toISOString()};rows.set(id,value);}}
  else if(!old||owner==='outsider'){status=404;value={message:'Not found'};}
  else if(type&&method==='GET'){return route.fulfill({status:200,contentType:'application/octet-stream',body:blobs.get(id+'/'+type)});}
  else if(type&&method==='POST'){
   const raw=r.postDataBuffer(),boundary=r.headers()['content-type'].match(/boundary=(.*)/)[1];
   const start=raw.indexOf(Buffer.from('filename=')),bodyStart=raw.indexOf(Buffer.from('\r\n\r\n'),start)+4,end=raw.lastIndexOf(Buffer.from('\r\n--'+boundary));const bytes=raw.subarray(bodyStart,end);
   const version=Number(raw.toString('latin1').match(/name="version"\r\n\r\n(\d+)/)[1]);if(version!==old.version){status=409;value={message:'Changed'};}else{blobs.set(id+'/'+type,Buffer.from(bytes));value={...old,version:old.version+1,files:{...old.files,[type]:{name:'original.jpg',checksum:createHash('sha256').update(bytes).digest('hex')}},updatedAt:new Date().toISOString()};rows.set(id,value);}
  }else value=old;
 }
 if(method==='POST'&&path.startsWith('/inspections')&&!path.includes('photo-moderation'))submissions++;
 if(value?.id&&leases.get(value.id)?.owner===owner)value={...value,leaseExpiresAt:leases.get(value.id).expiry};
 return route.fulfill({status,contentType:'application/json',body:JSON.stringify(value)});
 });return c;}
async function ready(page){await page.locator('flt-semantics-placeholder').waitFor({state:'attached',timeout:60000});await page.locator('flt-semantics-placeholder').evaluate(e=>e.click());await page.waitForTimeout(700);}
async function until(fn){for(let n=0;n<150;n++){if(await fn())return;await new Promise(r=>setTimeout(r,100));}throw Error('Timed out waiting for draft synchronization');}
try{
 const a=await device('inspector-a');let p=await a.newPage();p.on('pageerror',e=>console.error('PAGEERROR',e.message));await p.goto(origin+'/not-found.html');
 const original=Buffer.from(await p.evaluate(()=>{const c=document.createElement('canvas');c.width=1200;c.height=800;const x=c.getContext('2d');x.fillStyle='#eeeece';x.fillRect(0,0,1200,800);x.fillStyle='#303030';for(let y=30;y<750;y+=35)x.fillRect(30,y,900,5);return c.toDataURL('image/jpeg',.95).split(',')[1]}),'base64');
 await require('./seed_active_recovery.cjs')(p);
 await p.evaluate(async arg=>window.ersiInspectionRecovery.save('inspector-a',JSON.stringify({localDraftId:arg.id,screen:20,organizationId:arg.org,ownerName:'FIRST DRAFT',inspectionCertificateNumber:'777',techPassportPhotoName:'original.jpg'}),[{type:'primary_tech',bytes:new Uint8Array(arg.bytes),version:1}]),{id:first,org,bytes:Array.from(original)});
 rows.set(first,{id:first,userId:'inspector-a',organizationId:org,version:2,fields:{localDraftId:first,organizationId:org,screen:15,ownerName:'',inspectionCertificateNumber:'777',vehicleVin:'SERVER-ONLY-VIN'},files:{},updatedAt:new Date(Date.now()-10000).toISOString()});
 await p.goto(origin+'/');await ready(p);
 await until(()=>rows.get(first)?.files.primary_tech!=null);assert.deepEqual(blobs.get(first+'/primary_tech'),original);assert.equal(rows.get(first).fields.vehicleVin,'SERVER-ONLY-VIN');assert.equal(rows.get(first).fields.ownerName,'FIRST DRAFT');console.log('PASS a partial server checkpoint merges unsent local fields, server-only VIN and exact original photo in the same UUID');
 const saved=await p.evaluate(()=>new Promise(resolve=>{
  const id='release-save-test';const listener=e=>{const result=JSON.parse(e.detail);if(result.id===id){window.removeEventListener('ersi-update-response',listener);resolve(result)}};
  window.addEventListener('ersi-update-response',listener);
  window.dispatchEvent(new CustomEvent('ersi-update-request',{detail:JSON.stringify({id,action:'save',payload:{}})}));
 }));
 assert.equal(saved.ok,true);assert.deepEqual(blobs.get(first+'/primary_tech'),original);assert.equal(submissions,0);
 console.log('PASS release update handshake waits for the private draft and original bytes to be saved');
 // Keep the origin reachable (the shell already loaded) but break the API at
 // cold start, then prove that no previously cached credentials were trusted.
 let coldPage=p;
 for(const mode of ['abort',408,429,503]){
  const p2=await a.newPage();
  await coldPage.close();
  refreshFailure=mode;
  await p2.goto(origin+'/');
  await ready(p2);
  await p2.getByText('Ожидаем соединение',{exact:false}).waitFor({timeout:15000});
  assert.equal(privateDuringReconnect,0);
  assert.equal(unverifiedRefreshAuth,0);
  assert.equal(await p2.getByText('ЧЕРНОВИКИ ОРГАНИЗАЦИИ',{exact:true}).count(),0);
  refreshFailure=null;
  if(mode !== 503) await p2.getByText('Повторить проверку',{exact:false}).click();
  await until(async()=>await p2.evaluate(({id})=>JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1')||'null')?.draftId===id,{id:first}));
  const stable=await p2.evaluate(async({id})=>{
   const r=await window.ersiInspectionRecovery.read('inspector-a',id);
   return {step:JSON.parse(r.fields).screen,bytes:Array.from(r.files.find(f=>f.type==='primary_tech').bytes)};
  },{id:first});
  assert.equal(stable.step,20);
  assert.deepEqual(Buffer.from(stable.bytes),original);
  assert.equal(submissions,0);
  coldPage=p2;
  console.log('PASS cold editor with transient refresh '+mode+': same draft, exact photo and step, no private attempt until verified');
 }
 // The remaining checks use the same active page and durable editor.
 p=coldPage;
 await p.getByText('ПРОФИЛЬ',{exact:true}).last().click();await p.getByText('ГЛАВНАЯ',{exact:true}).last().click();await p.getByText('ЧЕРНОВИКИ ОРГАНИЗАЦИИ',{exact:true}).waitFor();
 await p.getByRole('button',{name:'НОВАЯ ИНСПЕКЦИЯ',exact:true}).click();
 await p.getByRole('textbox',{name:'ФИО / НАИМЕНОВАНИЕ',exact:true}).click();await p.keyboard.type('SECOND DRAFT');await p.keyboard.press('Tab');
 await until(()=>[...rows.values()].some(x=>x.fields.ownerName==='SECOND DRAFT'));assert.equal(rows.get(first).fields.screen,20);assert.deepEqual(blobs.get(first+'/primary_tech'),original);console.log('PASS profile/home navigation and a new inspection preserve the previous draft and exact step');
 const second=await device('inspector-a'),q=await second.newPage();await q.goto(origin+'/');await ready(q);await q.getByText('FIRST DRAFT',{exact:false}).first().click();
 await until(async()=>{const r=await q.evaluate(async()=>await window.ersiInspectionRecovery.read('inspector-a', '11111111-1111-4111-8111-111111111111'));return r&&JSON.parse(r.fields).screen===20&&r.files.some(f=>f.type==='primary_tech')});
 const restored=await q.evaluate(async()=>Array.from((await window.ersiInspectionRecovery.read('inspector-a','11111111-1111-4111-8111-111111111111')).files.find(f=>f.type==='primary_tech').bytes));assert.deepEqual(Buffer.from(restored),original);console.log('PASS separate device restores the selected server draft, original image and saved photo step');
 await q.getByText('ПРОФИЛЬ',{exact:true}).last().click();await q.getByText('ГЛАВНАЯ',{exact:true}).last().click();
 await q.getByText('FIRST DRAFT',{exact:false}).first().click();
 await until(async()=>q.evaluate(()=>JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1')||'null')?.draftId==='11111111-1111-4111-8111-111111111111'));
 await q.waitForTimeout(500);assert.equal(leases.get(first)?.owner,'inspector-a');
 console.log('PASS immediate exit and reopen waits for the old final save/release before reacquiring the editor');
 const other=await device('outsider'),z=await other.newPage();await z.goto(origin+'/');await ready(z);await z.getByText('МОИ ИНСПЕКЦИИ',{exact:true}).first().waitFor();assert.equal(await z.getByText('FIRST DRAFT',{exact:false}).count(),0);assert.equal(await z.getByText('SECOND DRAFT',{exact:false}).count(),0);assert.equal(submissions,0);console.log('PASS another organization cannot see drafts; saving never creates/submits a business inspection');
 const peer=await device('inspector-b'),peerPage=await peer.newPage();await peerPage.goto(origin+'/');await ready(peerPage);
 await peerPage.getByText('FIRST DRAFT',{exact:false}).first().click();
 await peerPage.getByText('Черновик сейчас редактирует inspector-a',{exact:false}).waitFor();
 await peerPage.getByText('НЕ УДАЛОСЬ ВЫПОЛНИТЬ ДЕЙСТВИЕ',{exact:true}).waitFor();
 assert.equal(rows.get(first).userId,'inspector-a');
 await q.getByText('ПРОФИЛЬ',{exact:true}).last().click();
 await until(()=>!leases.has(first));
 await peerPage.getByText('FIRST DRAFT',{exact:false}).first().click();
 await until(async()=>{const r=await peerPage.evaluate(async()=>window.ersiInspectionRecovery.read('inspector-b','11111111-1111-4111-8111-111111111111'));return r&&r.files.some(f=>f.type==='primary_tech')});
 const peerOriginal=await peerPage.evaluate(async()=>Array.from((await window.ersiInspectionRecovery.read('inspector-b','11111111-1111-4111-8111-111111111111')).files.find(f=>f.type==='primary_tech').bytes));
 assert.deepEqual(Buffer.from(peerOriginal),original);
 const releasesBeforeBfCache=exitReleases;
 await peerPage.evaluate(()=>window.dispatchEvent(new PageTransitionEvent('pagehide',{persisted:true})));
 await until(()=>!leases.has(first));assert.equal(exitReleases,releasesBeforeBfCache+1);
 await peerPage.evaluate(()=>window.dispatchEvent(new PageTransitionEvent('pageshow',{persisted:true})));
 await until(()=>leases.get(first)?.owner==='inspector-b');
 await until(async()=>peerPage.evaluate(()=>JSON.parse(sessionStorage.getItem('ersi.active-inspection.v1')||'null')?.draftId==='11111111-1111-4111-8111-111111111111'));
 await peerPage.waitForTimeout(500);
 await peerPage.goto(origin+'/not-found.html');
 await until(()=>!leases.has(first));assert.equal(exitReleases,releasesBeforeBfCache+2);
 console.log('PASS leaving the actual page releases its exact lease with keepalive; BFCache and later claims remain protected');
 assert.equal(rows.get(first).userId,'inspector-a');assert.equal(rows.get(first).fields.ownerName,'FIRST DRAFT');assert.equal(submissions,0);
 console.log('PASS same-organization colleague claims the same UUID after release, restores exact original photo, and saves without duplicate records');
 const abandonedToken='33333333-3333-4333-8333-333333333333';
 leases.set(first,{owner:'inspector-b',token:abandonedToken,expiry:new Date(Date.now()+300000).toISOString()});
 const restarted=await device('inspector-b'),rp=await restarted.newPage();await rp.goto(origin+'/');await ready(rp);
 await rp.getByText('FIRST DRAFT',{exact:false}).first().click();
 await until(()=>leases.get(first)?.owner==='inspector-b'&&leases.get(first)?.token!==abandonedToken);
 await until(async()=>{const r=await rp.evaluate(({id})=>window.ersiInspectionRecovery.read('inspector-b',id),{id:first});return r?.files.some(f=>f.type==='primary_tech')});
 assert.equal(rows.get(first).userId,'inspector-a');assert.deepEqual(blobs.get(first+'/primary_tech'),original);
 await rp.getByText('ГЛАВНАЯ',{exact:true}).last().click();await until(()=>!leases.has(first));
 await rp.getByText('FIRST DRAFT',{exact:false}).first().click();await until(()=>leases.get(first)?.owner==='inspector-b');
 console.log('PASS a restarted inspector recovers its own abandoned editor, exits to home, and immediately reopens the same original draft');

}finally{await browser.close();await new Promise(r=>server.close(r))}})().catch(e=>{console.error(e);process.exitCode=1});
