'use strict';
const { lstatSync } = require('node:fs');
const { reviewerPreview } = require('../dist/src/assessment/reviewer-preview.js');
const { PrismaClient } = require('@prisma/client');
function enabled() {
  const stat = lstatSync(process.env.REVIEWER_ENABLED_FILE);
  return stat.isFile() && stat.uid === 0 && (stat.mode & 0o022) === 0;
}
function route(section) {
  if (section==='drafts') return {dataset:'inspections',statuses:['draft']};
  if (section==='quality') return {dataset:'inspections',statuses:['submitted','quality-approved','approved','rejected']};
  if (section==='registry') return {dataset:'certificates',statuses:[]};
  return {dataset:section,statuses:[]};
}
async function main() {
  const target = new URL(process.env.REVIEWER_DATABASE_URL || '');
  if (target.protocol !== 'postgresql:' || target.username !== 'ersi_reviewer_reader' ||
      target.hostname !== '127.0.0.1' || !target.port || !target.password || target.search || target.hash)
    throw new Error('Expected dedicated local read-only role');
  if (process.getuid?.() === 0 || !enabled()) throw new Error('Reviewer must be enabled and unprivileged');
  target.searchParams.set('connection_limit','1');
  target.searchParams.set('connect_timeout','2');
  target.searchParams.set('pool_timeout','2');
  const client = new PrismaClient({datasourceUrl:target.toString()});
  const [state] = await client.$queryRaw`
    SELECT current_user AS role, current_setting('transaction_read_only') AS readonly,
      has_table_privilege(current_user,'ersi_review.overview_v1','SELECT') AS permitted,
      has_table_privilege(current_user,'ersi_review.overview_v1','INSERT,UPDATE,DELETE,TRUNCATE') AS writable,
      EXISTS (SELECT FROM pg_roles WHERE rolname=current_user AND
        (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls)) AS elevated,
      EXISTS (SELECT FROM pg_auth_members WHERE member=(SELECT oid FROM pg_roles WHERE rolname=current_user)) AS member`;
  if (state?.role !== 'ersi_reviewer_reader' || state.readonly !== 'on' || !state.permitted ||
      state.writable || state.elevated || state.member) throw new Error('Reviewer permissions invalid');
  const [v2] = await client.$queryRaw`
    SELECT has_table_privilege(current_user,'ersi_review.workspace_v2','SELECT') AS readable,
      has_table_privilege(current_user,'ersi_review.workspace_v2','INSERT,UPDATE,DELETE,TRUNCATE') AS writable,
      has_table_privilege(current_user,'ersi_review.workspace_secret_v2','SELECT') AS secret
  `;
  if (!v2?.readable || v2.writable || v2.secret) throw new Error('Reviewer workspace permissions invalid');
  const bucket=process.env.REVIEWER_ISSUED_BUCKET ?? '';
  if(!/^[A-Za-z0-9][A-Za-z0-9._-]{1,62}$/.test(bucket)) throw new Error('Issued storage is not configured');
  const [media]=await client.$queryRaw`
    SELECT has_table_privilege(current_user,'ersi_review.issued_media_v3','SELECT') AS allowed,
       has_table_privilege(current_user,'ersi_review.issued_media_v3','INSERT,UPDATE,DELETE') AS writable,
       has_table_privilege(current_user,'public."StorageObject"','SELECT') AS storage`;
  if(!media?.allowed||media.writable||media.storage) throw new Error('Issued media permissions invalid');
  const app = reviewerPreview({
    username:process.env.REVIEWER_USERNAME,
    passwordHash:process.env.REVIEWER_PASSWORD_HASH,
    accountEnds:null,
    origin:process.env.REVIEWER_ORIGIN,
    external:{enabled},
    audit:record=>console.info(JSON.stringify(record)),
    issuedStorageRoot: '/opt/reestr/storage/'+bucket,
    async issuedDocuments(certRef,mediaRef,page) {
      return client.$queryRaw`
        SELECT media_ref,kind,object_key,mime,size_bytes FROM ersi_review.issued_media_v3
        WHERE cert_ref=${certRef} AND (${mediaRef}='' OR media_ref=${mediaRef})
          AND bucket=${process.env.REVIEWER_ISSUED_BUCKET}
        ORDER BY kind,media_ref LIMIT 13 OFFSET ${page*12}`;
    },
    async workspace(q) {
      const {dataset,statuses}=route(q.section);
      if(statuses.length&&q.status&&!statuses.includes(q.status))return {rows:[],more:false};
      const rows=await client.$queryRaw`
        SELECT ref,org,code,org_code AS "orgCode",status,label,summary,
          CASE WHEN ${q.item}='' THEN NULL ELSE details END AS details,
          CASE WHEN ${q.item}='' THEN '' ELSE link END AS link
        FROM ersi_review.workspace_v2
        WHERE dataset=${dataset}
          AND (${statuses.length}::int=0 OR status=ANY(string_to_array(${statuses.join(',')},',')))
          AND (${q.status}='' OR status=${q.status})
          AND (${q.org}='' OR org=${q.org})
          AND (${q.item}='' OR ref=${q.item})
          AND (${q.code}='' OR code LIKE ('%'||${q.code}||'%'))
        ORDER BY sort DESC,ref LIMIT 26 OFFSET ${q.page*25}`;
      return {rows:rows.slice(0,25),more:rows.length>25&&q.page<9999};
    },
    async load(view, resource, page) {
      const rows = await client.$queryRaw`
        SELECT title, label, value FROM ersi_review.overview_v1
        WHERE mode=${view} AND resource=${resource}
        ORDER BY seq LIMIT 100 OFFSET ${page*100}`;
      return {title:rows[0]?.title || 'Нет записей',rows:rows.map(row=>[row.label,row.value])};
    },
  });
  const stop=()=>{app.revoke();app.server.close(()=>{client.$disconnect().finally(()=>process.exit(0));});};
  process.on('SIGINT',stop);process.on('SIGTERM',stop);
  app.server.listen(Number(process.env.REVIEWER_PORT || 18327),'127.0.0.1');
  app.server.on('error',()=>process.exit(1));
}
main().catch(()=>{ console.error('Reviewer refused startup'); process.exit(1); });
