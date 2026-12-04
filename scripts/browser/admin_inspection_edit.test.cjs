// Run against a built admin server. All API calls are intercepted; no production writes.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const base = process.env.ADMIN_TEST_URL || 'http://127.0.0.1:3001/admin/';
(async () => {
 const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH || '/usr/bin/chromium',headless:true,args:['--no-sandbox']});
 try {
  for (const role of ['super_admin','operator']) {
   const page = await browser.newPage();
   const row = {id:'test-inspection',status:'approved',certificateNumber:'1.1079',createdAt:'2026-12-04T06:00:00Z',updatedAt:'2026-12-04T06:00:00Z',address:'Астана, дом 1',lat:51.1,lng:71.4,organization:{id:'org',name:'Test IO'},vehicle:{vin:'VIN123',plateNumber:'123ABC01',make:'Toyota',model:'Camry',year:2020,owners:[{kind:'individual',fullName:'Владелец',phone:'+77001234567',address:'Астана'}],cylinders:[{shape:'Тороидальный',serialNumber:'C1',manufacturer:'Atiker',volumeLiters:54,producedAt:'2024-07-15',inspectedAt:'2026-12-04',fuelType:'СНГ',reducerName:'Alaska',controlUnitName:'Atiker'}]},photos:[]};
   let saves=0, uploads=0;
   await page.addInitScript(role => {sessionStorage.setItem('ersi_admin_token','test-token');sessionStorage.setItem('ersi_admin_user',JSON.stringify({id:'test-admin',phone:'test',fullName:'Test',roles:[role]}));}, role);
   await page.route('**/api/v1/**', async route => {
    const req=route.request(), url=new URL(req.url()), path=url.pathname.replace('/api/v1','');
    let result=[];
    if(path==='/inspections/test-inspection/admin-data') {
     assert.equal(req.method(),'PATCH'); const body=req.postDataJSON();
     assert.equal(body.certificateNumber,'11079');assert.equal(body.vehicle.vin,'VIN123');assert.equal(body.owner.fullName,'Владелец');assert.equal(body.usesTwoCylinders,true);assert.equal(body.secondCylinderSerial,'C2');assert.equal(body.secondCylinder.shape,'Цилиндрический');
     saves++;
     if(saves===1) return route.fulfill({status:409,json:{message:'Инспекция изменилась. Обновите карточку перед сохранением'}});
     Object.assign(row,{certificateNumber:body.certificateNumber,usesTwoCylinders:true,secondCylinderSerial:'C2',updatedAt:'2026-12-04T07:00:00Z'});result=row;
    } else if(path==='/inspections/test-inspection/photos') {
     assert.equal(req.method(),'POST');assert.match(req.headers()['content-type'],/multipart\/form-data/);assert.match(req.postData(),/name="type"\r\n\r\ncertificate_document_2/);uploads++;result={ok:true};
    } else if(path==='/inspections/test-inspection') result=row;
    else if(path==='/inspections') result={items:[row],total:1};
    else if(path==='/auth/me') result={id:'test-admin',phone:'test',roles:[role]};
    await route.fulfill({json:result});
   });
   await page.goto(base);
   await page.getByRole('button',{name:'Инспекции',exact:true}).click();
   await page.getByRole('button',{name:'Открыть',exact:true}).first().click();
   const edit=page.getByRole('button',{name:'Редактировать',exact:true});
   if(role!=='super_admin') {assert.equal(await edit.count(),0);await page.close();console.log('PASS operator cannot open admin editor');continue;}
   await edit.click();
   const form=page.getByRole('region',{name:'Редактирование инспекции'});
   await form.locator('[name="certificateNumber"]').fill('11079');
   await form.getByLabel('Два баллона').check();
   await form.locator('[name="secondCylinderSerial"]').fill('C2');
   await form.locator('[name="secondManufacturer"]').fill('Atiker');
   await form.locator('[name="secondVolume"]').fill('60');
   await form.locator('[name="secondShape"]').selectOption('Цилиндрический');
   await form.locator('[name="secondProducedAt"]').fill('2024-01-01');
   await form.getByRole('button',{name:'Сохранить изменения',exact:true}).click();
   await form.getByRole('alert').waitFor();
   assert.equal(await form.locator('[name="certificateNumber"]').inputValue(),'11079');
   assert.equal(await form.locator('[name="vin"]').inputValue(),'VIN123');
   await form.getByRole('button',{name:'Сохранить изменения',exact:true}).click();
   await form.getByText('Изменения сохранены',{exact:true}).waitFor();
   await form.getByLabel('Тип файла',{exact:true}).selectOption('certificate_document_2');
   await form.getByLabel('Новый файл').setInputFiles({name:'certificate.pdf',mimeType:'application/pdf',buffer:Buffer.from('%PDF-test')});
   await form.getByRole('button',{name:'Загрузить файл',exact:true}).click();
   await form.getByText('Файл загружен.',{exact:false}).waitFor();
   assert.equal(saves,2);assert.equal(uploads,1);assert.equal(row.status,'approved');
   await page.close();console.log('PASS admin edits all fields, retains errors, saves and replaces second certificate');
  }
 } finally {await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
