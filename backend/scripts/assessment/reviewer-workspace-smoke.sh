#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${PG_BIN:?Point PG_BIN to a local PostgreSQL distribution}"
tmp="$(mktemp -d /tmp/ersi-workspace-fixture.XXXXXXXX)"
trap '"$PG_BIN/pg_ctl" -D "$tmp/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$tmp"' EXIT
"$PG_BIN/initdb" -D "$tmp/db" --auth-local=trust --auth-host=reject >"$tmp/init.log"
"$PG_BIN/pg_ctl" -D "$tmp/db" -l "$tmp/pg.log" -o "-h '' -k $tmp" -w start >/dev/null
export PGHOST="$tmp" PGDATABASE=postgres
psql="$PG_BIN/psql"
"$psql" -X -v ON_ERROR_STOP=1 -q <<'SQL'
CREATE TABLE "Organization" (id text PRIMARY KEY, name text, status text, type text, region text, "accreditationValidFrom" date, "accreditationValidUntil" date, "createdAt" timestamp DEFAULT now());
CREATE TABLE "Inspection" (id text PRIMARY KEY, "organizationId" text, status text, notes text, "usesTwoCylinders" bool, "submittedAt" timestamp, "qualityConfirmedAt" timestamp, "qualityReviewStartedAt" timestamp, "qualityDocumentUploadedAt" timestamp, "secondQualityDocumentUploadedAt" timestamp, "approvedAt" timestamp, "createdAt" timestamp DEFAULT now());
CREATE TABLE "Certificate" (id text PRIMARY KEY, "organizationId" text, "inspectionId" text, status text, "validUntil" date, "issuedAt" timestamp DEFAULT now(), "pdfObjectKey" text);
CREATE TABLE "User" (phone text,"isBlocked" bool);
CREATE TABLE "UserRole"(role text);
CREATE TABLE "Banner"(id text,title text,"linkUrl" text,"isActive" bool,"startsAt" timestamp,"endsAt" timestamp,"createdAt" timestamp DEFAULT now());
CREATE TABLE "GboEquipmentItem"(id text,name text,type text,"isActive" bool,"createdAt" timestamp DEFAULT now());
CREATE TABLE "LegalDocument"(id text,title text,body text,"isActive" bool,"createdAt" timestamp DEFAULT now());
CREATE TABLE "CertificateImportJob"(id text,filename text,"createdCount" int,"updatedCount" int,"skippedCount" int,"errorCount" int,"finishedAt" timestamp,"createdAt" timestamp DEFAULT now());
CREATE TABLE "PublicCertificateCheck"(id text,"plateNumber" text,found bool,"createdAt" timestamp DEFAULT now());
CREATE TABLE "Notification"(id text,title text,"readAt" timestamp,"createdAt" timestamp DEFAULT now());
CREATE TABLE "AuditLog"(id text,entity text,"ipAddress" text,"createdAt" timestamp DEFAULT now());
CREATE TABLE "InspectionDraft"(fields jsonb);
INSERT INTO "Organization"(id,name,status,type,region) VALUES ('PRIVATE_ORG_A','PRIVATE_PERSON_NAME','active','inspection_org','Павлодарская область'),('PRIVATE_ORG_B','PRIVATE_CONTROL_NAME','active','government','PRIVATE_ADDRESS');
INSERT INTO "Inspection"(id,"organizationId",status,notes,"usesTwoCylinders","submittedAt","qualityConfirmedAt","approvedAt") VALUES
('PRIVATE_INS_A','PRIVATE_ORG_A','approved','PRIVATE_VIN_NOTES',true,now(),now(),now()),
('PRIVATE_INS_B','PRIVATE_ORG_B','submitted','PRIVATE_NOTES',false,now(),NULL,NULL);
INSERT INTO "Certificate"(id,"organizationId","inspectionId",status,"validUntil","pdfObjectKey") VALUES ('PRIVATE_CERT_A','PRIVATE_ORG_A','PRIVATE_INS_A','active',CURRENT_DATE+60,'PRIVATE_FILE');
INSERT INTO "User" VALUES('PRIVATE_PHONE',true);
INSERT INTO "UserRole" VALUES ('inspection_org'),('government'),('super_admin');
INSERT INTO "Banner"(id,title,"linkUrl","isActive") VALUES('PRIVATE_B','Публичный баннер «ЕРСИ»','https://private.example',true),('PRIVATE_B2','PRIVATE_UNPUBLISHED_TITLE','https://private.example',false);
INSERT INTO "GboEquipmentItem"(id,name,type,"isActive") VALUES('PRIVATE_G','Lovato RGJ-3.2L','reducer',true),('PRIVATE_G2','BRC Sequent 32','control_unit',false),('PRIVATE_G3','qa@private.example','reducer',true);
INSERT INTO "LegalDocument"(id,title,body,"isActive") VALUES('PRIVATE_L','Технический регламент «Безопасность»','PRIVATE_BODY',true),('PRIVATE_L2','PRIVATE_DRAFT_TITLE','PRIVATE_BODY',false);
INSERT INTO "CertificateImportJob"(id,filename,"createdCount","updatedCount","skippedCount","errorCount","finishedAt") VALUES('PRIVATE_M','PRIVATE_FILE',2,1,0,0,now());
INSERT INTO "PublicCertificateCheck"(id,"plateNumber",found) VALUES('PRIVATE_P','PRIVATE_PLATE',true);
INSERT INTO "Notification"(id,title) VALUES('PRIVATE_N','PRIVATE_NOTICE');
INSERT INTO "AuditLog"(id,entity,"ipAddress") VALUES('PRIVATE_A','PRIVATE_ENTITY','203.0.113.1');
INSERT INTO "InspectionDraft" VALUES('{"user":"PRIVATE_PERSON_NAME"}');
SQL
"$psql" -Xq -f reviewer-read-only.sql
"$psql" -Xq -f reviewer-workspace-v2.sql
"$psql" -Xq -v ON_ERROR_STOP=1 -c 'ALTER ROLE ersi_reviewer_reader LOGIN'
read_db(){ PGUSER=ersi_reviewer_reader "$psql" -XAtq -v ON_ERROR_STOP=1 -c "$1"; }
test "$(read_db 'SHOW jit')" = off
printf '%s\n' 'Verifying the anonymized data projection'
all="$(read_db 'SELECT row_to_json(t)::text FROM ersi_review.workspace_v2 AS t')"
! printf '%s\n' "$all" | grep -Ei 'PRIVATE_|203[.]0[.]113[.]1|private[.]example'
for dataset in dashboard organizations authorities inspections certificates users checks equipment laws banners imports notifications audit blocks; do
  test "$(read_db "SELECT count(*) FROM ersi_review.workspace_v2 WHERE dataset='$dataset'")" -gt 0
done
test "$(read_db "SELECT count(*) FROM ersi_review.workspace_v2 i JOIN ersi_review.workspace_v2 c ON c.ref=i.link AND c.org=i.org WHERE i.dataset='inspections' AND c.dataset='certificates' AND i.status='approved'")" = 1
test "$(read_db "SELECT count(*) FROM ersi_review.workspace_v2 WHERE dataset='inspections' AND details::text LIKE '%Подтверждена%'")" = 1
test "$(read_db "SELECT count(*) FROM ersi_review.workspace_v2 WHERE ref !~ '^[0-9a-f]{32}$'")" = 0
test "$(read_db "SELECT count(*) FROM ersi_review.workspace_v2 WHERE dataset='equipment' AND ((label='Lovato RGJ-3.2L' AND status='enabled') OR (label='BRC Sequent 32' AND status='disabled')) AND details::text LIKE '%'||label||'%'")" = 2
test "$(read_db "SELECT count(*) FROM ersi_review.workspace_v2 WHERE (dataset='banners' AND label='Публичный баннер «ЕРСИ»') OR (dataset='laws' AND label='Технический регламент «Безопасность»')")" = 2
for sql in 'SELECT * FROM ersi_review.workspace_secret_v2' 'SELECT * FROM public."User"' 'DELETE FROM ersi_review.workspace_v2 WHERE false' 'DELETE FROM public."Inspection" WHERE false'; do
  if read_db "SET transaction_read_only=off; $sql" >"$tmp/deny" 2>&1; then echo 'Unexpected data access'; exit 1; fi
  grep -Eq 'permission denied|cannot delete from view' "$tmp/deny"
done
test "$("$psql" -XAtqc 'SELECT count(*) FROM public."Inspection"')" = 2
printf '%s\n' '14 production-shaped sections, opaque references, inspection-to-certificate drilldown; four direct database privilege denials; seeded sensitive values absent.'
