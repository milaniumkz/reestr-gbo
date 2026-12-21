import { PrismaClient } from '@prisma/client';

type PresentationRow = { title: string; label: string; value: string };
export type ReviewerScreen = { title: string; rows: readonly (readonly [string, string])[] };

export function isolatedReviewerProjection(url: string) {
  const target = new URL(url);
  if (!['postgresql:', 'postgres:'].includes(target.protocol) || target.hostname !== '127.0.0.1' ||
      target.username !== 'ersi_assessment_reader' || !target.password ||
      !target.port || target.pathname !== '/ersi_assessment_demo' || target.search || target.hash) {
    throw new Error('Expected dedicated loopback assessment database');
  }
  target.searchParams.set('connection_limit', '2');
  target.searchParams.set('connect_timeout', '2');
  const db = new PrismaClient({ datasourceUrl: target.toString() });
  return {
    async ready() {
      const [state] = await db.$queryRaw<{ role: string; read_only: string; has_view: boolean }[]>`
        SELECT current_user::text AS role, current_setting('transaction_read_only') AS read_only,
          has_table_privilege(current_user, 'assessor.preview_v1', 'SELECT') AS has_view`;
      if (state?.role !== 'ersi_assessment_reader' || state.read_only !== 'on' || !state.has_view)
        throw new Error('Read-only assessment configuration required');
    },
    async load(view: string, resource: string): Promise<ReviewerScreen | undefined> {
      const rows = await db.$queryRaw<PresentationRow[]>`
        SELECT title, label, value FROM assessor.preview_v1
          WHERE mode = ${view} AND resource = ${resource} ORDER BY seq LIMIT 100`;
      if (!rows.length) return undefined;
      return { title: rows[0].title, rows: rows.map(({label,value}) => [label,value]) };
    },
    close: () => db.$disconnect(),
  };
}
