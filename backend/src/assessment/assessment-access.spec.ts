import { AssessmentSession, canReadAssessment } from './assessment-access';

const now = new Date('2030-01-01T00:00:00.000Z');
const session: AssessmentSession = {
  kind: 'assessment',
  expiresAt: new Date(now.getTime() + 60_000),
  revokedAt: null,
  views: ['admin', 'inspector', 'control'],
};
describe('assessment view policy', () => {
  it.each([
    ['admin', 'organization-summary'],
    ['inspector', 'inspection-summary'],
    ['control', 'registry-summary'],
  ])('allows a safe read in %s', (view, resource) => {
    expect(canReadAssessment(session, 'GET', view, resource, now)).toBe(true);
  });
  it.each(['POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS', 'HEAD'])(
    'does not authorize %s in any data view',
    (method) => expect(canReadAssessment(session, method, 'admin', 'dashboard', now)).toBe(false),
  );
  it.each([
    ['admin', 'password-reset'],
    ['admin', 'payments'],
    ['admin', 'audit-raw'],
    ['inspector', 'attachments'],
    ['control', 'export'],
    ['control', 'inspection-summary'],
    ['super_admin', 'dashboard'],
  ])('rejects %s/%s even as a read', (view, resource) => {
    expect(canReadAssessment(session, 'GET', view, resource, now)).toBe(false);
  });
  it('rejects missing, revoked and expired sessions, and unassigned views', () => {
    for (const candidate of [
      null,
      {...session, expiresAt: now},
      {...session, revokedAt: now},
      {...session, views: ['control'] as const},
    ]) expect(canReadAssessment(candidate, 'GET', 'admin', 'dashboard', now)).toBe(false);
  });
});
