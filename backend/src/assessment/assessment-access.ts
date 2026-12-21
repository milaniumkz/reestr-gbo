/**
 * An assessor is not a production RBAC user. This policy must run after
 * verifying the separate assessment session, before any view-data query.
 */
export const assessmentViews = ['admin', 'inspector', 'control'] as const;
export type AssessmentView = typeof assessmentViews[number];
const allowed = {
  admin: ['dashboard', 'organization-summary'],
  inspector: ['dashboard', 'inspection-summary'],
  control: ['dashboard', 'registry-summary'],
} as const;
export type AssessmentResource = typeof allowed[AssessmentView][number];

export type AssessmentSession = {
  kind: 'assessment';
  expiresAt: Date;
  revokedAt: Date | null;
  views: readonly AssessmentView[];
};

export function canReadAssessment(
  session: AssessmentSession | null,
  method: string,
  view: string,
  resource: string,
  now: Date,
): boolean {
  if (!session || session.kind !== 'assessment' || session.revokedAt ||
    !Number.isFinite(session.expiresAt.getTime()) ||
    !Number.isFinite(now.getTime()) || session.expiresAt <= now ||
    method !== 'GET' || !assessmentViews.some((v) => v === view)) return false;
  const name = view as AssessmentView;
  return session.views.includes(name) &&
    allowed[name].some((entry) => entry === resource);
}
