'use strict';
const { lstatSync } = require('node:fs');
const { reviewerPreview } = require('../dist/src/assessment/reviewer-preview.js');
const { PrismaClient } = require('@prisma/client');
function enabled() {
  const stat = lstatSync(process.env.REVIEWER_ENABLED_FILE);
  return stat.isFile() && stat.uid === 0 && (stat.mode & 0o022) === 0;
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
  const app = reviewerPreview({
    username:process.env.REVIEWER_USERNAME,
    passwordHash:process.env.REVIEWER_PASSWORD_HASH,
    accountEnds:null,
    origin:process.env.REVIEWER_ORIGIN,
    external:{enabled},
    audit:record=>console.info(JSON.stringify(record)),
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
