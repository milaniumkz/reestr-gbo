CREATE TABLE "InspectionDraftLease" (
    "draftId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "sessionId" TEXT NOT NULL,
    "tokenHash" TEXT NOT NULL,
    "expiresAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "InspectionDraftLease_pkey" PRIMARY KEY ("draftId")
);
CREATE INDEX "InspectionDraftLease_expiresAt_idx" ON "InspectionDraftLease"("expiresAt");
CREATE INDEX "InspectionDraft_organizationId_updatedAt_idx" ON "InspectionDraft"("organizationId", "updatedAt");
ALTER TABLE "InspectionDraftLease" ADD CONSTRAINT "InspectionDraftLease_draftId_fkey" FOREIGN KEY ("draftId") REFERENCES "InspectionDraft"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "InspectionDraftLease" ADD CONSTRAINT "InspectionDraftLease_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "InspectionDraftLease" ADD CONSTRAINT "InspectionDraftLease_sessionId_fkey" FOREIGN KEY ("sessionId") REFERENCES "Session"("id") ON DELETE CASCADE ON UPDATE CASCADE;
