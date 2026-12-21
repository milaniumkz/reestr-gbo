export type IssuedMedia = {media_ref:string;kind:string;object_key:string;mime:string;size_bytes:number};
const uuid='[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}';
const cert=new RegExp('^certificates/'+uuid+'[.]pdf$');
const photo=new RegExp('^inspections/'+uuid+'/certificate_document(?:_2)?(?:-rotated)?-'+uuid+'[.](?:pdf|jpe?g|jpe|jfif|png|webp|gif|bin)$');
export const issuedMediaPath=/^\/issued-documents\/([a-f0-9]{32})(?:\/([a-f0-9]{32})|\?page=([0-9]{1,4}))?$/;
export function allowedIssuedMedia(row:IssuedMedia):boolean {
  if(!/^[a-f0-9]{32}$/.test(row.media_ref)||!Number.isSafeInteger(row.size_bytes)||row.size_bytes<1||row.size_bytes>26214400) return false;
  const ext=row.object_key.split('.').at(-1);
  const types:Record<string,string>={pdf:'application/pdf',jpg:'image/jpeg',jpeg:'image/jpeg',jpe:'image/jpeg',jfif:'image/jpeg',png:'image/png',webp:'image/webp',gif:'image/gif'};
  const approved=ext==='bin'?Object.values(types).includes(row.mime):types[ext??'']===row.mime;
  return approved&&(row.kind==='issued-pdf'?cert.test(row.object_key):
    ['scan-primary','scan-secondary'].includes(row.kind)&&photo.test(row.object_key)&&
    (row.kind==='scan-secondary')===row.object_key.includes('/certificate_document_2'));
}
export function publicIssuedMedia(row:IssuedMedia){
  return {ref:row.media_ref,label: row.kind==='issued-pdf'?'Выданное свидетельство (PDF)':
    row.kind==='scan-secondary'?'Скан свидетельства второго баллона':'Скан выданного свидетельства',mime:row.mime};
}

import { constants } from 'node:fs';
import { open, realpath } from 'node:fs/promises';
import { isAbsolute, join, relative } from 'node:path';

export async function openIssuedMedia(root:string,row:IssuedMedia){
  if(!allowedIssuedMedia(row)) return null;
  const base=await realpath(root), target=join(base,row.object_key), rel=relative(base,target);
  if(!rel||rel==='..'||rel.startsWith('../')||isAbsolute(rel)||await realpath(target)!==target) return null;
  const file=await open(target,constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK);
  try {
    const stat=await file.stat();
    if(!stat.isFile()||stat.size!==row.size_bytes||stat.size<12){await file.close();return null;}
    const data=Buffer.alloc(12);await file.read(data,0,data.length,0);
    const ok=row.mime==='application/pdf'?data.subarray(0,5).toString()==='%PDF-':
      row.mime==='image/jpeg'?data.subarray(0,3).equals(Buffer.from([255,216,255])):
      row.mime==='image/gif'?['GIF87a','GIF89a'].includes(data.subarray(0,6).toString()):
      row.mime==='image/png'?data.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])):
      row.mime==='image/webp'&&data.subarray(0,4).toString()==='RIFF'&&data.subarray(8,12).toString()==='WEBP';
    if(!ok){await file.close();return null;}
    return file;
  }catch(e){await file.close();throw e;}
}
