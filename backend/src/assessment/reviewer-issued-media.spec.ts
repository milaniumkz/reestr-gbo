import { mkdtemp,mkdir,writeFile,symlink,rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {allowedIssuedMedia, issuedMediaPath,publicIssuedMedia,openIssuedMedia} from './reviewer-issued-media';
describe('issued certificate media guard',()=>{
  const id='32bfc381-68c9-48b7-ab15-258027dcc098';
  const ref='f'.repeat(32);
  const pdf={media_ref:ref,kind:'issued-pdf',object_key:'certificates/'+id+'.pdf',mime:'application/pdf',size_bytes:80};
  it('allows only known certificate media MIME and shape; public listing has no object key',()=>{
    expect(allowedIssuedMedia(pdf)).toBe(true);
    expect(allowedIssuedMedia({...pdf,kind:'scan-secondary',mime:'image/png',object_key:'inspections/'+id+'/certificate_document_2-rotated-'+id+'.png'})).toBe(true);
    expect(publicIssuedMedia(pdf)).toEqual({ref,label:'Выданное свидетельство (PDF)',mime:'application/pdf'});
    expect(issuedMediaPath.test('/issued-documents/'+ref+'/'+ref)).toBe(true);
    expect(issuedMediaPath.test('/issued-documents/'+ref+'?key=certificates')).toBe(false);
    expect(issuedMediaPath.exec('/issued-documents/'+ref+'?page=2')?.[3]).toBe('2');
    expect(issuedMediaPath.test('/issued-documents/'+ref+'/'+ref+'?page=2')).toBe(false);
  });
  it('opens a bounded real PDF and rejects symlinks and forged MIME',async()=>{
    const root=await mkdtemp(join(tmpdir(),'ersi-issued-test-'));
    try{
      await mkdir(join(root,'certificates'));
      const body=Buffer.from('%PDF-1.4 test document');
      const key=join(root,pdf.object_key);await writeFile(key,body);
      const fd=await openIssuedMedia(root,{...pdf,size_bytes:body.length});
      expect(fd).not.toBeNull();await fd?.close();
      const link='certificates/ffffffff-ffff-4fff-8fff-ffffffffffff.pdf';
      await symlink(key,join(root,link));
      expect(await openIssuedMedia(root,{...pdf,object_key:link,size_bytes:body.length})).toBeNull();
      const bad=Buffer.from('<html>not a PDF</html>');await writeFile(key,bad);
      expect(await openIssuedMedia(root,{...pdf,size_bytes:bad.length})).toBeNull();
    } finally {await rm(root,{recursive:true,force:true});}
  });
  it('does not stream passports, arbitrary paths, mismatched metadata or massive files',()=>{
    for(const override of [
      {object_key:'../certificates/'+id+'.pdf'},
      {object_key:'certificates/'+id+'.pdf?extra=1'},
      {object_key:'inspections/'+id+'/tech_passport-'+id+'.pdf',kind:'scan-primary'},
      {object_key:'inspections/'+id+'/certificate_document_2-'+id+'.pdf',kind:'scan-primary'},
      {mime:'text/html'},
      {size_bytes:26214401},
    ])expect(allowedIssuedMedia({...pdf,...override})).toBe(false);
  });
});
