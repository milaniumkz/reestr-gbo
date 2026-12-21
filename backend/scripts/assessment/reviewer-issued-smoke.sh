#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${PG_BIN:?Point PG_BIN to a local PostgreSQL distribution}"
tmp="$(mktemp -d /tmp/ersi-issued-fixture.XXXXXXXX)"
trap '"$PG_BIN/pg_ctl" -D "$tmp/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$tmp"' EXIT
"$PG_BIN/initdb" -D "$tmp/db" --auth-local=trust --auth-host=reject >"$tmp/init.log"
"$PG_BIN/pg_ctl" -D "$tmp/db" -l "$tmp/pg.log" -o "-h '' -k $tmp" -w start >/dev/null
export PGHOST="$tmp" PGDATABASE=postgres
psql="$PG_BIN/psql"
"$psql" -X -v ON_ERROR_STOP=1 -q <<'SQL'
CREATE ROLE ersi_reviewer_reader LOGIN;
ALTER ROLE ersi_reviewer_reader SET default_transaction_read_only=on;
ALTER ROLE ersi_reviewer_reader SET jit=off;
CREATE SCHEMA ersi_review;
GRANT USAGE ON SCHEMA ersi_review TO ersi_reviewer_reader;
CREATE TABLE ersi_review.workspace_secret_v2 (value text);
INSERT INTO ersi_review.workspace_secret_v2 VALUES ('fixed local fixture salt for anonymized test refs');
CREATE TABLE "Inspection" (id text PRIMARY KEY, "organizationId" text, status text, "usesTwoCylinders" bool, "secondCylinderSerial" text);
CREATE TABLE "Certificate" (id text PRIMARY KEY,"inspectionId" text,"organizationId" text,status text,"issuedAt" timestamp,"pdfObjectKey" text);
CREATE TABLE "InspectionPhoto" (id text PRIMARY KEY,"inspectionId" text,type text,"objectKey" text,"createdAt" timestamp,"cylinderSerial" text,checksum text);
CREATE TABLE "StorageObject" ("objectKey" text PRIMARY KEY,"contentType" text,"sizeBytes" int,bucket text);
INSERT INTO "Inspection" VALUES
('02000000-0000-4000-8000-000000000001','o','approved',true,'second-ready'),
('02000000-0000-4000-8000-000000000002','o','draft',false,NULL),
('02000000-0000-4000-8000-000000000003','o','approved',false,NULL);
INSERT INTO "Certificate" VALUES
('04000000-0000-4000-8000-000000000001','02000000-0000-4000-8000-000000000001','o','active',now(),'certificates/04000000-0000-4000-8000-000000000001.pdf'),
('04000000-0000-4000-8000-000000000002','02000000-0000-4000-8000-000000000002','o','active',now(),'certificates/04000000-0000-4000-8000-000000000002.pdf'),
('04000000-0000-4000-8000-000000000003','02000000-0000-4000-8000-000000000003','o','revoked',now(),'certificates/04000000-0000-4000-8000-000000000003.pdf');
INSERT INTO "InspectionPhoto" VALUES
('current','02000000-0000-4000-8000-000000000001','certificate_document','inspections/02000000-0000-4000-8000-000000000001/certificate_document-06000000-0000-4000-8000-000000000001.png',now(),NULL,'same-duplicate'),
('old','02000000-0000-4000-8000-000000000001','certificate_document','inspections/02000000-0000-4000-8000-000000000001/certificate_document-06000000-0000-4000-8000-000000000002.png',now()-interval '1 day',NULL,'different-scan'),
('duplicate','02000000-0000-4000-8000-000000000001','certificate_document','inspections/02000000-0000-4000-8000-000000000001/certificate_document-06000000-0000-4000-8000-000000000006.png',now()-interval '3 hours',NULL,'same-duplicate'),
('passport','02000000-0000-4000-8000-000000000001','tech_passport','inspections/02000000-0000-4000-8000-000000000001/tech_passport-06000000-0000-4000-8000-000000000003.png',now(),NULL,'other-type'),
('newsecond','02000000-0000-4000-8000-000000000001','certificate_document_2','inspections/02000000-0000-4000-8000-000000000001/certificate_document_2-06000000-0000-4000-8000-000000000004.png',now(),'second-ready','second-good'),
('invalidsecond','02000000-0000-4000-8000-000000000001','certificate_document_2','inspections/02000000-0000-4000-8000-000000000001/certificate_document_2-06000000-0000-4000-8000-000000000005.png',now()+interval '1 second','second-old','second-invalid');
INSERT INTO "StorageObject" SELECT "pdfObjectKey",'application/pdf',123,'fixture' FROM "Certificate";
INSERT INTO "StorageObject" SELECT "objectKey",'image/png',456,'fixture' FROM "InspectionPhoto";
SQL
"$psql" -Xq -f reviewer-issued-media.sql
as_reader(){ PGUSER=ersi_reviewer_reader "$psql" -XqAt -v ON_ERROR_STOP=1 -c "$1"; }
v="$(as_reader 'SELECT kind,object_key FROM ersi_review.issued_media_v3 ORDER BY kind')"
test "$(printf '%s\n' "$v" | wc -l | tr -d ' ')" = 4
printf '%s\n' "$v" | grep -q 'issued-pdf'
printf '%s\n' "$v" | grep -q 'scan-primary'
printf '%s\n' "$v" | grep -q 'scan-secondary'
! printf '%s\n' "$v" | grep -E 'tech_passport|06000000-0000-4000-8000-00000000000[356]|04000000-0000-4000-8000-00000000000[23]'
for op in 'SELECT * FROM public."StorageObject"' 'SELECT * FROM ersi_review.workspace_secret_v2' 'DELETE FROM ersi_review.issued_media_v3 WHERE false'; do
 if as_reader "SET transaction_read_only=off; $op" >"$tmp/deny" 2>&1; then echo 'Unexpected privilege'; exit 1; fi
 grep -Eq 'permission denied|cannot delete from view' "$tmp/deny"
done
echo 'Issued PDF and three distinct applicable scans returned; draft, revoked, passport and exact duplicate denied. Reader has no storage table or write privileges.'
