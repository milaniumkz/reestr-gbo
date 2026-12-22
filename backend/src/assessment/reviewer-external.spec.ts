import { request } from 'node:http';
import { AddressInfo } from 'node:net';
import bcrypt from 'bcryptjs';
import { reviewerPreview } from './reviewer-preview';

describe('external reviewer boundary behind HTTPS', () => {
  it('uses its own session for three views, forbids all product changes, and closes on durable disable', async () => {
    let enabled=true;
    let now=new Date('2026-12-21T00:00:00Z');
    const hostname='review.example.test', origin='https://'+hostname;
    const loginData={username:'synthetic-reviewer',password:'fixture-passphrase-only'};
    const load=jest.fn(async()=>({title:'Synthetic',rows:[['Fixture','Read only']] as const}));
    const workspace=jest.fn(async()=>({rows:[],more:false}));
    const mediaRef='e'.repeat(32), docRef='f'.repeat(32);
    const key='certificates/32bfc381-68c9-48b7-ab15-258027dcc098.pdf';
    const issuedDocuments=jest.fn(async(_cert:string,_media:string,page:number)=>Array.from({length:page===2?13:1},()=>({
      media_ref:mediaRef,kind:'issued-pdf',object_key:key,mime:'application/pdf',size_bytes:80,
    })));
    const app=reviewerPreview({workspace,issuedDocuments,origin,...loginData,passwordHash:await bcrypt.hash(loginData.password,12),
      accountEnds:null,external:{enabled:()=>enabled},now:()=>now,load});
    await new Promise<void>(done=>app.server.listen(0,'127.0.0.1',done));
    let cookie='';
    function call(method:string,path:string, payload?: unknown, caller=origin,
      host=hostname, extra:Record<string,string>={}):Promise<{status:number,cookie:string,body:string}> {
      return new Promise((resolve,reject)=>{
        const req=request({host:'127.0.0.1',port:(app.server.address() as AddressInfo).port,
          path,method,headers:{host,origin:caller,cookie,...extra,'content-type':'application/json'}},res=>{
            let body='';
            res.setEncoding('utf8');res.on('data',chunk=>body+=chunk);
            res.once('end',()=>resolve({status:res.statusCode!,cookie:res.headers['set-cookie']?.[0] || '',body}));
          });
        req.on('error',reject);
        req.end(payload===undefined ? undefined : JSON.stringify(payload));
      });
    }
    try {
      const nav={'sec-fetch-site':'cross-site','sec-fetch-mode':'navigate','sec-fetch-dest':'document'};
      const entry=await call('GET','/',undefined,'https://web.whatsapp.com',hostname,nav);
      expect(entry.status).toBe(200);
      expect(entry.cookie).toBe('');
      expect(entry.body).toContain('Кабинет проверяющего');
      expect((await call('GET','/workspace/admin/organizations',undefined,origin,hostname,nav)).status).toBe(403);
      expect((await call('POST','/session',loginData,origin,hostname,nav)).status).toBe(403);
      expect((await call('GET','/',undefined,origin,hostname,{...nav,'sec-fetch-dest':'iframe'})).status).toBe(403);
      expect((await call('POST','/session',loginData,'https://other.example.test')).status).toBe(403);
      expect((await call('POST','/session',loginData,origin,'wrong.example.test')).status).toBe(421);
      expect((await call('GET','/review/admin/dashboard')).status).toBe(401);
      expect((await call('GET','/workspace/admin/organizations')).status).toBe(401);
      expect((await call('GET','/issued-documents/'+docRef+'/'+mediaRef)).status).toBe(401);
      expect(issuedDocuments).not.toHaveBeenCalled();
      const login=await call('POST','/session',loginData);
      expect(login.status).toBe(200);
      expect(login.cookie).toMatch(/^__Host-ersi_review=.*; HttpOnly; SameSite=Strict; Path=\/; Secure; Max-Age=1800/);
      cookie=login.cookie.split(';')[0];
      for (const [mode,res] of [['admin','organization-summary'],['inspector','inspection-summary'],['control','registry-summary']]) {
        const path='/review/'+mode+'/'+res;
        expect((await call('GET',path+'?page=2')).status).toBe(200);
        expect(load).toHaveBeenLastCalledWith(mode,res,2);
        for(const method of ['POST','PUT','PATCH','DELETE','HEAD']) expect((await call(method,path)).status).toBe(403);
      }
      expect((await call('POST','/api/v1/inspections')).status).toBe(404);
      expect(load).toHaveBeenCalledTimes(3);
      expect((await call('GET','/workspace/admin/organizations')).status).toBe(200);
      expect((await call('GET','/workspace/inspector/inspections?status=submitted')).status).toBe(200);
      expect((await call('GET','/workspace/control/registry')).status).toBe(200);
      expect((await call('GET','/workspace/control/users')).status).toBe(404);
      expect(workspace).toHaveBeenCalledTimes(3);
      for(const method of ['POST','PUT','PATCH','DELETE','HEAD'])
        expect((await call(method,'/workspace/admin/organizations')).status).toBe(403);
      expect(workspace).toHaveBeenCalledTimes(3);
      expect((await call('GET','/issued-documents/'+docRef)).status).toBe(200);
      const mediaPage=await call('GET','/issued-documents/'+docRef+'?page=2');
      expect(mediaPage.status).toBe(200);
      expect(JSON.parse(mediaPage.body)).toMatchObject({more:true});
      expect(JSON.parse(mediaPage.body).documents).toHaveLength(12);
      expect(mediaPage.body).not.toContain(key);
      expect(issuedDocuments).toHaveBeenLastCalledWith(docRef,'',2);
      expect((await call('GET','/issued-documents/'+docRef+'/'+mediaRef)).status).toBe(404); // No real storage attached to this auth fixture.
      expect((await call('GET','/issued-documents/'+docRef+'/'+'d'.repeat(32))).status).toBe(404);
      expect((await call('POST','/issued-documents/'+docRef+'/'+mediaRef)).status).toBe(403);
      expect((await call('GET','/session-status')).status).toBe(200);
      now=new Date(now.getTime()+31*60_000);
      expect((await call('GET','/review/admin/dashboard')).status).toBe(401);
      const next=await call('POST','/session',loginData);
      expect(next.status).toBe(200);
      cookie=next.cookie.split(';')[0];
      enabled=false;
      expect((await call('GET','/session-status')).status).toBe(401);
      expect((await call('GET','/review/admin/dashboard')).status).toBe(401);
      expect((await call('POST','/session',loginData)).status).toBe(401);
    } finally {
      await new Promise<void>((done,fail)=>app.server.close(e=>e?fail(e):done()));
    }
  });
});
